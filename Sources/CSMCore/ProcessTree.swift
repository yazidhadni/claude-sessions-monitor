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
}
