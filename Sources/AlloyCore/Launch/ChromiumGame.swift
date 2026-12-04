import Foundation

/// Games built on Chromium: RPG Maker MV and MZ games and others on NW.js, and games on Electron. Chromium draws in a
/// separate GPU process, into a window that the game's main process owns. Wine's Mac driver can't show drawing from
/// another process, and DXMT refuses it ("CreateSwapChain: cross-process swapchain not supported yet"), so the window
/// stays empty or see-through while the game runs, plays its music and takes input. Chromium's `--in-process-gpu` keeps
/// that work in the process that owns the window, where it draws through the game's graphics path on the GPU as usual.
/// Steam's own window has the same problem, and the engine gives its web helper the same switch (patches/wine/0001).
///
/// Measured on engine dxmt-0.80-cx26.3-11 (DXMT) with NW.js 0.55.0, laid out as RPG Maker games ship it and showing a
/// WebGL test page, M4 MacBook Pro: without the switch the window stayed empty and the log had the DXMT error above,
/// as in a user's report from Disillusion ST; with it the page showed in the window, WebGL ran on the GPU through DXMT
/// ("ANGLE (Apple, Apple M4 Direct3D11 …)") at 117 FPS on a 120 Hz display, and nothing was logged. `--disable-gpu`
/// also avoids the error but moves drawing to the CPU (SwiftShader). Electron is detected by its files and given the
/// same switch, which Chromium reads from its command line there too; no Electron game was tested.
public enum ChromiumGame {
    public static let inProcessGPU = "--in-process-gpu"

    public enum Runtime: String, Sendable {
        case nwjs = "NW.js"
        case electron = "Electron"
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

    /// Whether the game's own arguments already choose where Chromium's GPU work runs.
    static func setsGPUProcess(_ arguments: [String]) -> Bool {
        arguments.contains { argument in
            let switchName = argument.lowercased().split(separator: "=", maxSplits: 1).first.map(String.init) ?? ""
            return switchName == inProcessGPU || switchName == "--disable-gpu" || switchName == "--single-process"
        }
    }

    /// The switch to add for `executable`, if it is a Chromium game whose arguments don't already set where it draws.
    public static func extraArguments(for executable: URL, arguments: [String]) -> (runtime: Runtime, arguments: [String])? {
        guard let runtime = runtime(of: executable), !setsGPUProcess(arguments) else { return nil }
        return (runtime, [inProcessGPU])
    }

    static func note(gameName: String, runtime: Runtime) -> String {
        "\(gameName) is built on \(runtime.rawValue) (Chromium), so Alloy starts it with \(inProcessGPU): its picture then reaches the window instead of staying empty."
    }
}
