import Darwin
import Foundation

/// Steam's in-game overlay and how Alloy tells whether Steam is already open.
public enum SteamOverlay {
    /// The WINEDLLOVERRIDES entry that keeps the overlay out of a process and everything it starts.
    public static let disabled = "gameoverlayrenderer,gameoverlayrenderer64="
}

/// Finds Wine processes by their command line, for programs Alloy didn't start itself (Steam opened by another app,
/// or Steam restarting itself after an update).
public enum WineProcesses {
    /// True when a process is running `steam.exe` from inside this environment.
    public static func steamIsRunning(in prefix: URL) -> Bool {
        let wanted = prefix.standardizedFileURL.path
        return processes().contains { process in
            guard let program = process.arguments.first?.lowercased(),
                  program.hasSuffix("/steam.exe") || program.hasSuffix("\\steam.exe"),
                  let home = process.environment["WINEPREFIX"] else { return false }
            return URL(fileURLWithPath: home).standardizedFileURL.path == wanted
        }
    }

    /// Arguments and environment of every process this user can see.
    static func processes() -> [(arguments: [String], environment: [String: String])] {
        var count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(count, 0))).filter { $0 > 0 }.compactMap { pid in
            let all = commandLine(of: pid)
            guard !all.arguments.isEmpty else { return nil }
            return all
        }
    }

    /// Reads `KERN_PROCARGS2`: argc, the executable path, then the arguments and the environment, NUL-separated.
    static func commandLine(of pid: pid_t) -> (arguments: [String], environment: [String: String]) {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return ([], [:]) }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return ([], [:]) }
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }   // executable path
        while index < size, buffer[index] == 0 { index += 1 }   // padding
        func next() -> String? {
            guard index < size, buffer[index] != 0 else { return nil }
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            defer { index += 1 }
            return String(decoding: buffer[start..<index], as: UTF8.self)
        }
        var args: [String] = []
        while args.count < Int(argc), let arg = next() { args.append(arg) }
        var env: [String: String] = [:]
        while let pair = next() {
            guard let eq = pair.firstIndex(of: "=") else { continue }
            env[String(pair[..<eq])] = String(pair[pair.index(after: eq)...])
        }
        return (args, env)
    }
}
