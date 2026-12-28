import Foundation

/// Process facts read through sysctl (no subprocesses).
public struct ProcessFacts {
    public var pid: Int32
    public var ppid: Int32
    public var name: String
    /// Controlling terminal device name, e.g. "ttys012".
    public var tty: String?
}

public enum ProcessTree {
    public static func facts(_ pid: Int32) -> ProcessFacts? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let name = withUnsafeBytes(of: info.kp_proc.p_comm) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        let dev = info.kp_eproc.e_tdev
        var tty: String?
        if dev != UInt32.max && dev != 0, let cname = devname(dev_t(dev), S_IFCHR) {
            tty = String(cString: cname)
        }
        return ProcessFacts(pid: pid, ppid: info.kp_eproc.e_ppid, name: name, tty: tty)
    }

    /// When a process started (seconds since 1970).
    public static func startTime(_ pid: Int32) -> Double? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let tv = info.kp_proc.p_starttime
        return Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000
    }

    /// Ancestors from the parent upwards (stops at launchd).
    public static func ancestors(of pid: Int32, limit: Int = 20) -> [ProcessFacts] {
        var result: [ProcessFacts] = []
        var current = pid
        while result.count < limit, let f = facts(current), f.ppid > 1 {
            guard let parent = facts(f.ppid) else { break }
            result.append(parent)
            current = f.ppid
        }
        return result
    }

    /// Full executable path of a process.
    public static func executablePath(_ pid: Int32) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        let pathBytes = buffer[4...].prefix(while: { $0 != 0 })
        return String(decoding: pathBytes, as: UTF8.self)
    }

    /// "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper.app/..." → outermost .app
    public static func appBundlePath(_ executable: String) -> String? {
        guard let range = executable.range(of: ".app/") else { return nil }
        return String(executable[..<range.lowerBound]) + ".app"
    }

    /// The app hosting a process (its terminal): the first ancestor (or itself) running from a `.app` bundle.
    public static func hostAppPath(of pid: Int32) -> String? { hostApp(of: pid)?.path }

    /// Same, with the pid of that process (the terminal app, or its helper hosting the terminal, as in VS Code).
    public static func hostApp(of pid: Int32) -> (pid: Int32, path: String)? {
        let chain = [facts(pid)].compactMap { $0 } + ancestors(of: pid)
        return chain.lazy.compactMap { f in executablePath(f.pid).flatMap(appBundlePath).map { (f.pid, $0) } }.first
    }
}
