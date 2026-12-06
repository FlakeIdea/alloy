import Foundation

/// Games built on Chromium: RPG Maker MV and MZ games and others on NW.js, and games on Electron. Chromium draws in a
/// separate GPU process, into a window that the game's main process owns. Wine's Mac driver can't show drawing from
/// another process, and DXMT refuses it ("CreateSwapChain: cross-process swapchain not supported yet"), so the window
/// stays empty or see-through while the game runs, plays its music and takes input. Chromium's `--in-process-gpu` keeps
/// that work in the process that owns the window, where it draws through the game's graphics path on the GPU as usual.
/// Steam's own window has the same problem, and the engine gives its web helper the same switch (patches/wine/0001).
///
/// Chromium 63 and older (NW.js 0.27 and older, Electron 2 and older) also try to show their picture through
/// DirectComposition, which Wine doesn't have: ANGLE's swap chain fails ("SwapChain11::reset … 0x80004001", then
/// "eglCreateWindowSurface … EGL_BAD_ALLOC"), the window stays black or white, and with the GPU in the main process
/// some of these games then stop themselves after a few seconds (a user's report from Dujanah, NW.js 0.23).
/// `--disable-direct-composition` makes them use an ordinary swap chain on the window. Chromium 64 and newer check
/// for DirectComposition themselves and fall back, and on 64 to 69 the switch shifts the picture's colours, so it is
/// given only to the old versions.
///
/// Measured on engine dxmt-0.80-cx26.3-11 (DXMT), M4 MacBook Pro, 120 Hz display, with a WebGL test page laid out
/// as RPG Maker games ship NW.js, each window captured and its colours checked:
/// - NW.js 0.23.7, 0.26.6, 0.27.5 (Chromium 59, 62, 63) and Electron 2.0.18 (Chromium 61): black or white window
///   with --in-process-gpu alone; the right picture at 118 FPS with --disable-direct-composition added.
/// - NW.js 0.28.3, 0.29.4, 0.33.4 (Chromium 64, 65, 69): the right picture with --in-process-gpu alone (also without
///   it); with --disable-direct-composition the background turned from (25,77,203) to (2,20,154) or (8,47,255).
/// - NW.js 0.55.0, 0.80.0, 0.100.0, 0.110.0, 0.119.0, 0.120.0, 0.121.0 (Chromium 92 to 158) and Electron 38.8.6 and
///   45.6.1 (Chromium 140, 156): empty window without the switch, the right picture with --in-process-gpu, WebGL on
///   the GPU through DXMT at 113 to 119 FPS.
public enum ChromiumGame {
    public static let inProcessGPU = "--in-process-gpu"
    public static let disableDirectComposition = "--disable-direct-composition"
    /// The newest Chromium that still needs `disableDirectComposition`.
    static let lastChromiumWithoutDirectCompositionFallback = 63

    public enum Runtime: String, Sendable {
        case nwjs = "NW.js"
        case electron = "Electron"
    }

    /// The switches Alloy adds to a Chromium game's command line, and why.
    public struct Launch: Equatable, Sendable {
        public var runtime: Runtime
        public var arguments: [String]
        /// Chromium's major version when Alloy read it (only for builds old enough to matter), else nil.
        public var chromiumMajor: Int?
    }

    /// The Chromium runtime that `executable` starts, judged by the files next to it, or nil for any other program.
    /// Only programs that are Chromium's browser process themselves count: a game that embeds Chromium for its menus
    /// (CEF's libcef.dll) draws its own frames and keeps its command line.
    public static func runtime(of executable: URL) -> Runtime? {
        let folder = executable.deletingLastPathComponent()
        func has(_ relative: String) -> Bool {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(relative).path)
        }
        if has("nw.dll") || has("nw_elf.dll") { return .nwjs }
        if (has("resources/app.asar") || has("resources/app/package.json")), has("icudtl.dat"),
           has("v8_context_snapshot.bin") || has("snapshot_blob.bin") {
            return .electron
        }
        return nil
    }

    /// Chromium's major version for a build old enough that it may need `disableDirectComposition`, read from the
    /// version string in the file that holds Chromium (nw.dll for NW.js, the program itself for Electron). Builds that
    /// ship v8_context_snapshot.bin came after Chromium 65 (NW.js 0.33 has it, 0.29 doesn't) and aren't read. Nil when unknown.
    public static func oldChromiumMajor(of executable: URL, runtime: Runtime) -> Int? {
        let folder = executable.deletingLastPathComponent()
        guard !FileManager.default.fileExists(atPath: folder.appendingPathComponent("v8_context_snapshot.bin").path) else { return nil }
        let binary = runtime == .nwjs ? folder.appendingPathComponent("nw.dll") : executable
        // Reading 100 MB takes a moment (about 175 ms on an M4), so each file is read once while Alloy runs.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: binary.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value else { return nil }
        let stamp = "\(size) \((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        if let known = cache.get(binary.path, stamp) { return known }
        guard let data = try? Data(contentsOf: binary, options: .alwaysMapped) else { return nil }
        let major = chromiumMajor(in: data)
        cache.set(binary.path, stamp, major)
        return major
    }

    private static let cache = Cache()

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String: (stamp: String, major: Int?)] = [:]
        func get(_ path: String, _ stamp: String) -> Int?? {
            lock.withLock { entries[path].flatMap { $0.stamp == stamp ? .some($0.major) : nil } }
        }
        func set(_ path: String, _ stamp: String, _ major: Int?) { lock.withLock { entries[path] = (stamp, major) } }
    }

    /// The major version of the Chromium version string ("59.0.3071.115") seen most often in `data`, or nil.
    static func chromiumMajor(in data: Data) -> Int? {
        var counts: [Int: Int] = [:]
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self), raw.count > 8 else { return }
            let count = raw.count
            func isDigit(_ i: Int) -> Bool { i >= 0 && i < count && base[i] >= 0x30 && base[i] <= 0x39 }
            func isDot(_ i: Int) -> Bool { i >= 0 && i < count && base[i] == 0x2E }
            let needle: [UInt8] = [0x2E, 0x30, 0x2E] // ".0."
            var offset = 0
            while offset < count - 3, let hit = memmem(base + offset, count - offset, needle, 3) {
                let dot = base.distance(to: hit.assumingMemoryBound(to: UInt8.self))
                offset = dot + 1
                // Major: two or three digits, not part of a longer number.
                var start = dot
                while isDigit(start - 1) && dot - start < 4 { start -= 1 }
                let majorDigits = dot - start
                guard (2...3).contains(majorDigits), !isDigit(start - 1), !isDot(start - 1) else { continue }
                // Build: four digits, a dot, then the patch: one to three digits, not followed by more of the number.
                var i = dot + 3
                let buildStart = i
                while isDigit(i) && i - buildStart < 5 { i += 1 }
                guard i - buildStart == 4, isDot(i) else { continue }
                i += 1
                let patchStart = i
                while isDigit(i) && i - patchStart < 4 { i += 1 }
                guard (1...3).contains(i - patchStart), !isDigit(i), !isDot(i) else { continue }
                var major = 0
                for j in start..<dot { major = major * 10 + Int(base[j] - 0x30) }
                if major >= 40 { counts[major, default: 0] += 1 }
            }
        }
        return counts.max { a, b in a.value != b.value ? a.value < b.value : a.key < b.key }?.key
    }

    /// Whether the game's own arguments already choose where Chromium's GPU work runs.
    static func setsGPUProcess(_ arguments: [String]) -> Bool {
        arguments.contains { argument in
            let name = switchName(argument)
            return name == inProcessGPU || name == "--disable-gpu" || name == "--single-process"
        }
    }

    static func switchName(_ argument: String) -> String {
        argument.lowercased().split(separator: "=", maxSplits: 1).first.map(String.init) ?? ""
    }

    /// The switches to add for `executable`, if it is a Chromium game: `--in-process-gpu` unless its arguments already
    /// set where it draws, and for Chromium 63 and older `--disable-direct-composition` unless they already have it.
    public static func extraArguments(for executable: URL, arguments: [String]) -> Launch? {
        guard let runtime = runtime(of: executable) else { return nil }
        var extra: [String] = []
        if !setsGPUProcess(arguments) { extra.append(inProcessGPU) }
        let major = oldChromiumMajor(of: executable, runtime: runtime)
        if let major, major <= lastChromiumWithoutDirectCompositionFallback,
           !arguments.contains(where: { switchName($0) == disableDirectComposition }) {
            extra.append(disableDirectComposition)
        }
        guard !extra.isEmpty else { return nil }
        return Launch(runtime: runtime, arguments: extra, chromiumMajor: major)
    }

    static func note(gameName: String, launch: Launch) -> String {
        var parts: [String] = []
        if launch.arguments.contains(inProcessGPU) {
            parts.append("\(inProcessGPU), so its picture reaches the window instead of staying empty")
        }
        if launch.arguments.contains(disableDirectComposition) {
            let version = launch.chromiumMajor.map { "Chromium \($0)" } ?? "an old Chromium"
            parts.append("\(disableDirectComposition), because \(version) otherwise shows a black window and may close itself")
        }
        return "\(gameName) is built on \(launch.runtime.rawValue) (Chromium), so Alloy starts it with " + parts.joined(separator: ", and ") + "."
    }
}
