import Darwin
import Foundation

@_silgen_name("bootstrap_look_up")
private func bootstrap_look_up(_ bootstrap: mach_port_t, _ name: UnsafePointer<CChar>,
                               _ port: UnsafeMutablePointer<mach_port_t>) -> kern_return_t

/// Whether an environment's wineserver is running, and with MSync.
///
/// Every Windows program in an environment shares one wineserver, and Wine refuses to start a program whose MSync
/// setting differs from the server's ("Server is running with WINEMSYNC but this process is not", or the reverse
/// failing in msync_init). That happens when a game with MSync turned off starts while Steam, another game, or a
/// server still winding down after a game ran with it on. Alloy asks the server before each start and follows it.
public enum WineServer {
    public enum State: Equatable, Sendable {
        case stopped
        case running(msync: Bool)
    }

    /// Wine's server folder for a prefix: `/tmp/.wine-<uid>/server-<device>-<inode>` of the prefix folder.
    static func identity(of prefix: URL) -> (folder: String, inode: String)? {
        var st = stat()
        guard stat(prefix.path, &st) == 0 else { return nil }
        let device = String(UInt64(UInt32(bitPattern: st.st_dev)), radix: 16)
        let inode = String(UInt64(st.st_ino), radix: 16)
        return ("/tmp/.wine-\(getuid())/server-\(device)-\(inode)", inode)
    }

    /// The running wineserver holds a write lock on `lock` in its folder for as long as it runs; MSync registers the
    /// Mach service `wine-<inode>-msync`, which disappears with the server.
    public static func state(of prefix: WinePrefix) -> State {
        guard let id = identity(of: prefix.path) else { return .stopped }
        let fd = open(id.folder + "/lock", O_RDONLY)
        guard fd >= 0 else { return .stopped }
        defer { close(fd) }
        var lock = flock()
        lock.l_type = Int16(F_WRLCK)
        lock.l_whence = Int16(SEEK_SET)
        guard fcntl(fd, F_GETLK, &lock) == 0, lock.l_type != Int16(F_UNLCK) else { return .stopped }
        var port: mach_port_t = 0
        let found = bootstrap_look_up(bootstrap_port, "wine-\(id.inode)-msync", &port) == KERN_SUCCESS
        if found { mach_port_deallocate(mach_task_self_, port) }
        // The Mach lookup can miss a server that does run MSync (seen on macOS 14.0 with Steam open: Alloy turned MSync
        // off and Wine refused the game). The lock's holder is the server, and it runs MSync exactly when it was
        // started with WINEMSYNC set, so its environment settles it.
        return .running(msync: found || (lock.l_pid > 0 && environmentHasMSync(pid: lock.l_pid)))
    }

    /// Waits until the environment's wineserver has stopped (it stops about three seconds after its last program), at
    /// most `timeout` seconds. True when it has.
    @discardableResult
    public static func waitUntilStopped(_ prefix: WinePrefix, timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if state(of: prefix) == .stopped { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return state(of: prefix) == .stopped
    }

    /// Whether a process of this user was started with WINEMSYNC set (and not to 0), read from its arguments and
    /// environment (KERN_PROCARGS2: argc, the executable path, the arguments, then the environment).
    static func environmentHasMSync(pid: pid_t) -> Bool {
        guard let variables = environment(of: pid) else { return false }
        return variables.contains { $0.hasPrefix("WINEMSYNC=") && $0 != "WINEMSYNC=" && $0 != "WINEMSYNC=0" }
    }

    static func environment(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        return environment(fromProcArgs: Array(buffer[0..<size]))
    }

    /// The environment strings of a KERN_PROCARGS2 buffer.
    static func environment(fromProcArgs data: [UInt8]) -> [String]? {
        guard data.count > 4 else { return nil }
        let argc = Int(data[0..<4].withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var strings: [String] = []
        var i = 4
        // The executable path, then the padding NULs after it.
        while i < data.count, data[i] != 0 { i += 1 }
        while i < data.count, data[i] == 0 { i += 1 }
        while i < data.count {
            var end = i
            while end < data.count, data[end] != 0 { end += 1 }
            if end > i { strings.append(String(decoding: data[i..<end], as: UTF8.self)) } else { break }
            i = end + 1
        }
        guard strings.count >= argc else { return nil }
        return Array(strings.dropFirst(argc))
    }
}
