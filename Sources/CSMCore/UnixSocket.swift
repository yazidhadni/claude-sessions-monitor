import Foundation

/// Tiny Unix-domain stream socket helpers. Protocol everywhere: one JSON object per line.
public enum UnixSocket {
    static func makeAddress(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < capacity else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return addr
    }

    /// Bind + listen. Replaces a stale socket file. Owner-only permissions.
    public static func listen(path: String) -> Int32? {
        guard var addr = makeAddress(path) else { return nil }
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, Darwin.listen(fd, 16) == 0 else {
            close(fd)
            return nil
        }
        chmod(path, 0o600)
        setCloseOnExec(fd)
        return fd
    }

    /// Connect with send/receive timeouts. Returns nil when nobody is listening.
    public static func connect(path: String, timeoutMs: Int) -> Int32? {
        guard var addr = makeAddress(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: timeoutMs / 1000, tv_usec: Int32((timeoutMs % 1000) * 1000))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard ok == 0 else {
            close(fd)
            return nil
        }
        setCloseOnExec(fd)
        return fd
    }

    /// Accept a client, rejecting any peer that is not the current user.
    public static func acceptSameUser(_ listenFd: Int32) -> Int32? {
        let fd = accept(listenFd, nil, nil)
        guard fd >= 0 else { return nil }
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else {
            close(fd)
            return nil
        }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setCloseOnExec(fd)
        return fd
    }

    public static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            guard var p = raw.baseAddress else { return true }
            var left = raw.count
            while left > 0 {
                let n = write(fd, p, left)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                left -= n
                p = p.advanced(by: n)
            }
            return true
        }
    }

    /// Blocking read of one newline-terminated line (bounded by the socket timeout).
    public static func readLine(_ fd: Int32, maxBytes: Int = 1 << 20) -> String? {
        var buffer = Data()
        var byte: UInt8 = 0
        while buffer.count < maxBytes {
            let n = read(fd, &byte, 1)
            if n == 1 {
                if byte == 0x0A { return String(decoding: buffer, as: UTF8.self) }
                buffer.append(byte)
            } else if n < 0 && errno == EINTR {
                continue
            } else {
                break
            }
        }
        return buffer.isEmpty ? nil : String(decoding: buffer, as: UTF8.self)
    }

    /// Send one JSON line and return the one-line reply.
    public static func request<Req: Encodable, Resp: Decodable>(path: String, _ req: Req, timeoutMs: Int = 500) -> Resp? {
        guard let fd = connect(path: path, timeoutMs: timeoutMs) else { return nil }
        defer { close(fd) }
        guard var data = try? JSONEncoder().encode(req) else { return nil }
        data.append(0x0A)
        guard writeAll(fd, data), let line = readLine(fd) else { return nil }
        return try? JSONDecoder().decode(Resp.self, from: Data(line.utf8))
    }

    /// Fire-and-forget one JSON line.
    @discardableResult
    public static func send<Msg: Encodable>(path: String, _ msg: Msg, timeoutMs: Int = 150) -> Bool {
        guard let fd = connect(path: path, timeoutMs: timeoutMs) else { return false }
        defer { close(fd) }
        guard var data = try? JSONEncoder().encode(msg) else { return false }
        data.append(0x0A)
        return writeAll(fd, data)
    }

    static func setCloseOnExec(_ fd: Int32) {
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }
}
