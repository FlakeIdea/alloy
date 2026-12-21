import Darwin
import Foundation

/// Steam's in-game overlay and how Alloy tells whether Steam is already open.
public enum SteamOverlay {
    /// The WINEDLLOVERRIDES entry that keeps the overlay out of a process and everything it starts.
    public static let disabled = "gameoverlayrenderer,gameoverlayrenderer64="
    /// Steam's own switch (read by GameOverlayRenderer64.dll): with "1" the overlay doesn't hook Direct3D 12. On
    /// Alloy's engine a DirectX 12 game with the overlay hooked drew a few seconds, then stayed black (Hogwarts
    /// Legacy, 17 Dec: the overlay's last log line is its switch to HDR drawing). DirectX 9-11 games keep the overlay.
    public static let noDirectX12Variable = "SteamOverlayDisableDX12"

    /// Steam's overlay is in one of the two threads of a stuck lock (`FreezeCapture.stuckThreads`): its hook sat in the
    /// game's call. Invokyr (players' reports, on Alloy's engine and on D3DMetal) froze at start: FMOD waited on a
    /// lock held by the thread starting the sound, and that thread was in mmdevapi's stream_init, called through
    /// gameoverlayrenderer64. Only said while Steam's overlay is on in Settings, the one way it gets into a game Alloy
    /// starts.
    public static func stuckFinding(threads: String?) -> DiagnosticFinding? {
        guard let threads, threads.range(of: "gameoverlayrenderer", options: .caseInsensitive) != nil else { return nil }
        let sound = threads.contains("mmdevapi") || threads.localizedCaseInsensitiveContains("fmod")
        var f = DiagnosticFinding(kind: .freeze, severity: .error,
            title: "The game got stuck inside Steam's overlay",
            detail: "A thread of the game stopped and waited for good, and Steam's overlay was in the middle of it\(sound ? ", while the game was starting its sound" : ""). Steam's overlay is on in Alloy's Settings, so Steam adds it to games Alloy starts in Steam's environment.",
            suggestion: "Click Turn Off Steam Overlay and start the game again. The overlay (Shift-Tab) can be turned back on in Settings; it is off for every game while it's off.",
            subject: "steam-overlay-stuck", evidence: nil)
        f.fixes = [.turnOffSteamOverlay]
        return f
    }
}

/// How a session that started `steam.exe` ended.
public enum SteamExit {
    /// The exit code steam.exe uses when it restarts itself.
    public static let restartCode: Int32 = 42

    public static func normalised(_ state: LaunchState, launcherIsSteam: Bool) -> LaunchState {
        if launcherIsSteam, state == .exited(code: restartCode) { return .exited(code: 0) }
        return state
    }
}

/// A process of this user, as the system reports it: the program it runs, its arguments and its environment.
public struct ProcessCommandLine: Equatable, Sendable {
    public var pid: pid_t
    /// The file the system started (for a Windows program, the small app bundle Wine starts it from).
    public var executable: String
    public var arguments: [String]
    public var environment: [String: String]

    /// The program's file name, lowercased: `steam.exe`, `explorer.exe`, `wineserver`…
    public var programName: String {
        let path = arguments.first ?? executable
        let name = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path
        return name.lowercased()
    }
}

/// Finds Wine processes by their command line, for programs Alloy didn't start itself (Steam opened by another app,
/// or Steam restarting itself after an update), and for the runaway guard (`WineRunawayGuard`).
public enum WineProcesses {
    /// True when a process is running `steam.exe` from inside this environment.
    public static func steamIsRunning(in prefix: URL) -> Bool {
        steamIsRunning(in: prefix, among: processes())
    }

    static func steamIsRunning(in prefix: URL, among processes: [ProcessCommandLine]) -> Bool {
        let wanted = prefix.standardizedFileURL.path
        return processes.contains { process in
            guard process.programName == "steam.exe", let home = process.environment["WINEPREFIX"] else { return false }
            return URL(fileURLWithPath: home).standardizedFileURL.path == wanted
        }
    }

    /// Steam's helper programs, which can keep running after `steam.exe` itself has gone.
    static let steamHelpers: Set<String> = ["steamwebhelper.exe", "steamservice.exe", "steamerrorreporter.exe",
                                             "steamerrorreporter64.exe", "gameoverlayui.exe", "gameoverlayui64.exe"]
    /// Programs Steam itself runs around a game's start.
    static let steamFirstRunTools: Set<String> = ["gldriverquery.exe", "gldriverquery64.exe", "vulkandriverquery.exe",
                                                  "vulkandriverquery64.exe", "steamsysinfo.exe", "steam_monitor.exe",
                                                  "x64launcher.exe", "x86launcher.exe", "html5app_steam.exe",
                                                  "ndp48-x86-x64-allos-enu.exe", "dotnetfx35.exe", "oalinst.exe", "physx.exe"]
    /// Wine's own programs, running in every environment that has anything open.
    static let wineSystem: Set<String> = ["wineserver", "services.exe", "winedevice.exe", "explorer.exe", "plugplay.exe",
                                          "svchost.exe", "rpcss.exe", "conhost.exe", "start.exe", "winemenubuilder.exe",
                                          "tabtip.exe", "rundll32.exe", "wineboot.exe"]

    /// Steam half closed in this environment: `steam.exe` has gone but some of its helpers still run, and nothing else
    /// does besides Wine's own programs (no game, no installer). Steam then won't open again until they are stopped.
    public static func onlySteamLeftovers(in prefix: URL) -> Bool {
        onlySteamLeftovers(in: prefix, among: processes())
    }

    static func onlySteamLeftovers(in prefix: URL, among processes: [ProcessCommandLine]) -> Bool {
        let wanted = prefix.standardizedFileURL.path
        let mine = processes.filter { process in
            process.environment["WINEPREFIX"].map { URL(fileURLWithPath: $0).standardizedFileURL.path == wanted } == true
        }.map(\.programName)
        return mine.contains(where: steamHelpers.contains)
            && mine.allSatisfy { steamHelpers.contains($0) || wineSystem.contains($0) || $0.hasPrefix("wine") }
    }

    /// Steam added as a game has quit (`steam.exe` gone, its run still open because a helper holds its output), and
    /// for `SteamLeftovers.looksBeforeStop` looks in a row only Steam's helpers and Wine's own programs are left in its
    /// environment: Alloy then stops that environment, as it does before starting Steam again. CrossOver's
    /// steam.exe added as a game left steamwebhelper.exe running after Steam's own Exit (players' reports).
    public struct SteamLeftovers: Sendable {
        public static let looksBeforeStop = 4
        public static let lookInterval: TimeInterval = 3
        public static let stoppedNote = "Steam had quit, but its helpers (such as steamwebhelper.exe) stayed open in this environment, so Alloy stopped them. Only programs in this environment were stopped."
        private var inARow = 0

        public init() {}

        /// One look: whether only Steam's leftovers are open. True once that has held `looksBeforeStop` looks in a row
        /// (a Steam restarting itself, or a game, ends the count).
        public mutating func shouldStop(afterLook onlyLeftovers: Bool) -> Bool {
            inARow = onlyLeftovers ? inARow + 1 : 0
            return inARow >= Self.looksBeforeStop
        }
    }

    /// The game Steam started in this environment after `steam.exe steam://rungameid/…` handed the request on and
    /// exited: the process running `expected` (the program Steam's files name for the game), else the first Windows
    /// program there that is neither Steam's nor Wine's own. Nil while the game hasn't appeared (or has closed).
    public static func handedOffGame(in prefix: URL, expected: String?) -> pid_t? {
        handedOffGame(in: prefix, expected: expected, among: processes())
    }

    static func handedOffGame(in prefix: URL, expected: String?, among processes: [ProcessCommandLine]) -> pid_t? {
        let wanted = prefix.standardizedFileURL.path
        let mine = processes.filter { process in
            process.environment["WINEPREFIX"].map { URL(fileURLWithPath: $0).standardizedFileURL.path == wanted } == true
        }
        if let expected = expected?.lowercased(), let match = mine.first(where: { $0.programName == expected }) {
            return match.pid
        }
        return mine.first { process in
            let name = process.programName
            return name.hasSuffix(".exe") && name != "steam.exe" && !steamHelpers.contains(name)
                && !wineSystem.contains(name) && !name.hasPrefix("wine")
                // What Steam runs before a game's first start (Visual C++ and DirectX installers, its driver checks)
                // isn't the game: followed instead, its end was taken for the game closing while the game went on.
                && !steamFirstRunTools.contains(name) && !DirectXUsage.isNotTheGame(String(name.dropLast(4)))
        }?.pid
    }

    /// Every process started, directly or not, by `root` and still running, nearest first.
    public static func descendants(of root: pid_t) -> [pid_t] {
        var count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var children: [pid_t: [pid_t]] = [:]
        for pid in pids.prefix(Int(max(count, 0))) where pid > 1 {
            var info = proc_bsdshortinfo()
            guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdshortinfo>.size)) > 0 else { continue }
            children[pid_t(info.pbsi_ppid), default: []].append(pid)
        }
        var out: [pid_t] = [], queue = [root], seen: Set<pid_t> = [root]
        while !queue.isEmpty {
            let next = queue.removeFirst()
            for child in children[next] ?? [] where seen.insert(child).inserted {
                out.append(child)
                queue.append(child)
            }
        }
        return out
    }

    /// A Windows program's path as a path on the Mac: `Z:` is the Mac's own disk, other letters are the environment's
    /// `drive_c` (only C: is looked for). Wine also shows paths that mix both kinds of slash.
    static func macPath(ofWindowsPath windows: String, prefix: URL) -> String? {
        let path = windows.replacingOccurrences(of: "\\", with: "/")
        if path.hasPrefix("/") { return path }
        guard path.count > 2, path[path.index(after: path.startIndex)] == ":" else { return nil }
        let rest = String(path.dropFirst(2))
        switch path.prefix(1).lowercased() {
        case "z": return rest
        case "c": return prefix.appendingPathComponent("drive_c").path + rest
        default: return nil
        }
    }

    /// The Windows programs running in `prefix` from inside `folder` (a game's folder), without Wine's own programs.
    /// Wine starts every program detached from the one that asked for it, so what a game's starter started can't be
    /// found under the starter; it is found by where its file is.
    public static func programs(in prefix: URL, under folder: URL, among processes: [ProcessCommandLine]) -> [pid_t] {
        let wanted = prefix.standardizedFileURL.path
        let base = folder.standardizedFileURL.path.lowercased() + "/"
        return processes.filter { process in
            guard let home = process.environment["WINEPREFIX"], URL(fileURLWithPath: home).standardizedFileURL.path == wanted,
                  !wineSystem.contains(process.programName), process.programName != "wineserver",
                  let program = process.arguments.first,
                  let path = macPath(ofWindowsPath: program, prefix: prefix) else { return false }
            return URL(fileURLWithPath: path).standardizedFileURL.path.lowercased().hasPrefix(base)
        }.map(\.pid)
    }

    /// Ends the Windows programs running from `folder` (a game's own folder) in `prefix`: asked to quit, then ended
    /// after `grace` seconds if still there. Everything else in the environment stays (Steam, other games). Returns
    /// the processes it found; empty when the game isn't running there.
    @discardableResult
    public static func endPrograms(in prefix: URL, under folder: URL, grace: TimeInterval = 3) -> [pid_t] {
        let found = programs(in: prefix, under: folder, among: processes())
        for pid in found { kill(pid, SIGTERM) }
        if !found.isEmpty {
            DispatchQueue.global().asyncAfter(deadline: .now() + grace) {
                for pid in found where kill(pid, 0) == 0 { kill(pid, SIGKILL) }
            }
        }
        return found
    }

    /// The processes that are the game a session started: the Windows programs running from the game's folder in
    /// its environment (an Unreal game's small starter starts the real game from a folder below and waits), and
    /// anything else still under the starter. Stop ends these along with the starter; ending only the starter left
    /// Hogwarts Legacy and Hello Neighbor running full screen behind "Launcher exited… the game is still running"
    /// (17 Dec). Steam and Wine's shared programs are in other folders, so they stay.
    public static func gameFamily(of root: pid_t, command: LaunchCommand) -> [pid_t] {
        var family = Set(descendants(of: root))
        if let home = command.environment["WINEPREFIX"],
           let program = command.arguments.first(where: { $0.hasPrefix("/") && $0.lowercased().hasSuffix(".exe") }) {
            let folder = URL(fileURLWithPath: program).deletingLastPathComponent()
            family.formUnion(programs(in: URL(fileURLWithPath: home), under: folder, among: self.processes()))
        }
        family.remove(root)
        return family.sorted()
    }

    /// The processes of this user running in Wine environments (those with `WINEPREFIX` set).
    public static func inWineEnvironments() -> [ProcessCommandLine] {
        processes().filter { $0.environment["WINEPREFIX"] != nil }
    }

    /// Arguments and environment of every process this user can see.
    static func processes() -> [ProcessCommandLine] {
        var count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        let me = getuid()
        return pids.prefix(Int(max(count, 0))).filter { $0 > 0 }.compactMap { pid in
            // Other users' processes can't be read anyway; skipping them saves a call each.
            var info = proc_bsdshortinfo()
            if proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdshortinfo>.size)) > 0,
               info.pbsi_uid != me { return nil }
            guard var line = commandLine(of: pid) else { return nil }
            line.pid = pid
            return line
        }
    }

    /// Reads `KERN_PROCARGS2`: argc, the executable path, then the arguments and the environment, NUL-separated.
    static func commandLine(of pid: pid_t) -> (ProcessCommandLine)? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        let line = parse(Array(buffer.prefix(size)))
        return line.map { var l = $0; l.pid = pid; return l }
    }

    /// Wine rewrites a Windows program's arguments in place when it starts it and clears the space left over, so a run
    /// of NULs can stand where arguments were. The arguments are read up to argc or that run, and the environment is
    /// every `NAME=value` after it.
    static func parse(_ buffer: [UInt8]) -> ProcessCommandLine? {
        let size = buffer.count
        guard size > MemoryLayout<Int32>.size else { return nil }
        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        func string(from start: Int) -> (String, Int) {
            var end = start
            while end < size, buffer[end] != 0 { end += 1 }
            return (String(decoding: buffer[start..<end], as: UTF8.self), end)
        }
        let (executable, afterExecutable) = string(from: index)
        index = afterExecutable
        while index < size, buffer[index] == 0 { index += 1 }   // padding

        var args: [String] = []
        while args.count < Int(argc), index < size, buffer[index] != 0 {
            let (arg, end) = string(from: index)
            args.append(arg)
            index = end + 1
        }
        var env: [String: String] = [:]
        while index < size {
            if buffer[index] == 0 { index += 1; continue }
            let (pair, end) = string(from: index)
            index = end + 1
            guard let eq = pair.firstIndex(of: "="), eq != pair.startIndex,
                  pair[..<eq].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { continue }
            env[String(pair[..<eq])] = String(pair[pair.index(after: eq)...])
        }
        guard !executable.isEmpty || !args.isEmpty else { return nil }
        return ProcessCommandLine(pid: 0, executable: executable, arguments: args, environment: env)
    }
}

/// Wine starts its desktop program (`explorer.exe /desktop`) when a program first needs a window, and starts it again
/// each time it doesn't come up. When it can't come up at all (seen with an engine in a folder whose path was too
/// long), every attempt adds another copy that also fails, thousands within minutes, until the Mac can't start any
/// new process and everything slows down. Alloy watches its environments and stops one that does this.
public enum WineRunawayGuard {
    /// One desktop per environment is normal (a game in a virtual desktop adds one, a folder window another).
    public static let desktopLimit = 4
    /// Steam with its web helpers runs about 40 processes; a game a few more.
    public static let processLimit = 300

    public struct Runaway: Equatable, Sendable {
        public var prefix: String
        public var desktops: Int
        public var processes: Int
        public var pids: [pid_t]
        public var reason: String
    }

    /// Environments over a limit, among `watched` (paths of Alloy's own environments).
    public static func runaways(in processes: [ProcessCommandLine], watched: Set<String>) -> [Runaway] {
        var byPrefix: [String: [ProcessCommandLine]] = [:]
        for process in processes {
            guard let home = process.environment["WINEPREFIX"] else { continue }
            let path = URL(fileURLWithPath: home).standardizedFileURL.path
            guard watched.contains(path) else { continue }
            byPrefix[path, default: []].append(process)
        }
        return byPrefix.compactMap { prefix, group in
            // Wine clears a program's arguments once it has read them, so "/desktop" can't be relied on: every
            // explorer.exe counts. Besides the desktop, a game rarely opens more than a folder window or two.
            let desktops = group.filter { $0.programName == "explorer.exe" }.count
            let reason: String
            if desktops > desktopLimit {
                reason = "Wine kept starting its desktop program (explorer.exe): \(desktops) copies were running, where one is normal."
            } else if group.count > processLimit {
                reason = "\(group.count) Windows processes were running in it, far more than any game or store needs."
            } else { return nil }
            return Runaway(prefix: prefix, desktops: desktops, processes: group.count, pids: group.map(\.pid).sorted(), reason: reason)
        }
        .sorted { $0.prefix < $1.prefix }
    }

    /// Ends every process of the environment, including copies that never reached Wine's server and so outlive
    /// `wineserver -k`. Returns how many were signalled.
    @discardableResult
    public static func stop(_ runaway: Runaway) -> Int {
        let me = getpid()
        return runaway.pids.filter { $0 > 1 && $0 != me }.reduce(0) { count, pid in kill(pid, SIGKILL) == 0 ? count + 1 : count }
    }
}

/// Wine on macOS stops working properly once the engine's folder path gets long: measured with Alloy's engine, copies
/// at up to 220 characters ran normally, at 235 Wine's services crashed, and at 255 its desktop never came up, so
/// Wine started its desktop program again and again (`WineRunawayGuard`). Alloy keeps well under that.
public enum EnginePath {
    public static let maximumLength = 200

    /// Why the engine can't be used from where it is, or nil when its path is short enough.
    public static func problem(with root: URL) -> String? {
        let length = root.standardizedFileURL.path.utf8.count
        guard length > maximumLength else { return nil }
        return "This engine's folder path is \(length) characters long, and Wine stops working properly past about 220: its desktop and services fail to start. Move Alloy's data folder somewhere with a shorter path (paths up to \(maximumLength) characters work), or reinstall the engine from Setup."
    }
}
