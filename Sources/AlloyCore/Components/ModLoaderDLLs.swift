import Foundation

/// Mod loaders that sit in a game's folder under the name of a Windows file.
///
/// Cyber Engine Tweaks is a `version.dll` beside Cyberpunk2077.exe, RED4ext a `winmm.dll`, BepInEx a `winhttp.dll`,
/// and ASI loaders use `dinput8.dll` or `dsound.dll`. On Windows the game loads the copy in its own folder before the
/// system's. Wine has its own built-in copy of each of these and uses it instead, without a word, so the mods never
/// load ("mods not loading", a Cyberpunk 2077 report on 17 December; checked with a stand-in `version.dll` on engine
/// 3.0.2: ignored without the override, loaded with it, and the built-in one still answers behind it).
///
/// Only these few names, never a graphics file (dxgi, d3d11, d3d12: those are the engine's), and never a genuine
/// Microsoft copy a game shipped by mistake: Wine's own is the better one then.
public enum ModLoaderDLLs {
    public static let names = ["version.dll", "winmm.dll", "winhttp.dll", "dinput8.dll", "dsound.dll"]

    /// The names above that are in `program`'s folder as Windows DLLs for the same kind of program, and aren't Microsoft's.
    public static func found(beside program: URL, machine: PEMachine, fileManager: FileManager = .default) -> [String] {
        let folder = program.deletingLastPathComponent()
        let present = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { name in
            guard let file = present.first(where: { $0.lowercased() == name }) else { return false }
            let url = folder.appendingPathComponent(file)
            guard let info = try? PEInspector.inspect(url), info.machine == machine,
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
            return !isMicrosofts(data)
        }
    }

    /// The names above that are in `program`'s folder at all (the game page's switch shows for these; cheap: no file is read).
    public static func present(beside program: URL, fileManager: FileManager = .default) -> [String] {
        let present = Set(((try? fileManager.contentsOfDirectory(atPath: program.deletingLastPathComponent().path)) ?? []).map { $0.lowercased() })
        return names.filter(present.contains)
    }

    /// A Windows file says who made it in its version details, as UTF-16 text.
    static func isMicrosofts(_ data: Data) -> Bool {
        let needle = Data("Microsoft Corporation".utf16.flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8)] })
        return data.range(of: needle) != nil
    }

    /// WINEDLLOVERRIDES entry: the copy in the game's folder first, Wine's own when there is none.
    public static func override(for found: [String]) -> String? {
        found.isEmpty ? nil : found.map { String($0.dropLast(4)) }.joined(separator: ",") + "=n,b"
    }

    public static func note(gameName: String, found: [String]) -> String {
        let list = list(found)
        return "\(gameName)'s folder has \(list), \(found.count == 1 ? "a name" : "names") mod loaders use: the game loads \(found.count == 1 ? "it" : "them") from its folder, as it would on Windows, instead of Wine's own."
    }

    // MARK: A file that stops the game

    /// Part of `note`, by which a run's log says these files were loaded.
    static let loadedMarker = "mod loaders use: the game loads"
    public static let settingTitle = "Load mod files from the game's folder"
    public static let settingHelp = "A version.dll, winmm.dll, winhttp.dll, dinput8.dll or dsound.dll beside the game is how mod loaders start (Cyber Engine Tweaks, RED4ext, BepInEx). Turn this off if such a file stops the game: Alloy then uses Wine's own, as it did before 3.0.2."

    public static func skippedNote(gameName: String, found: [String]) -> String {
        "\(gameName)'s folder has \(list(found)): not loaded, because “\(settingTitle)” is off for this game. Wine's own \(found.count == 1 ? "copy is" : "copies are") used."
    }

    /// The files named in a run's log by `note`.
    public static func loaded(in log: String) -> [String] {
        guard let line = log.split(whereSeparator: \.isNewline).last(where: { $0.contains(loadedMarker) }) else { return [] }
        return names.filter { line.contains($0) }
    }

    /// A file from the game's folder stopped the game at start. Since 3.0.2 Alloy loads such files as Windows does;
    /// some of them only work beside programs that aren't there under Wine, show their own error box and end the
    /// game (17 December: "RegOpenKeyExW failed. Function result: 2", "Failed to open dlllist.txt for reading", five
    /// games in one day, one of which ran on 3.0.1). Two signs, both only while such a file was loaded:
    ///  - Wine waited on its loader lock: something showed a window while a DLL was still loading, which only a DLL
    ///    loaded at start does;
    ///  - a message box, and the game was gone within a minute without ever making a graphics device;
    ///  - a crash within half a minute, again before any graphics device.
    /// A box from a game that got as far as its graphics is the game's own business (a modded Cyberpunk 2077 that
    /// says its graphics card is too old keeps its mods).
    public static func stoppedTheStart(log: String, ranFor seconds: TimeInterval, stillRunning: Bool = false) -> [String] {
        let files = loaded(in: log)
        guard !files.isEmpty else { return [] }
        if log.contains("loader_section\" wait timed out") { return files }
        let madeGraphics = log.contains("Maximum supported feature level") || log.contains("Created a Direct3D 12 device")
            || log.contains("D3DMetal") && log.contains("confirmed")
        if !stillRunning, seconds < 60, !madeGraphics, log.contains("trace:msgbox:MSGBOX_OnInit") { return files }
        // No box at all: the game crashed within half a minute, before any graphics, with such a file loaded (The
        // Secret of Monkey Island: Special Edition, 20 Dec: a null read in the game's program on both renderers with a
        // winmm.dll beside it). Whether the file is the cause can't be read from the log, so the next start tries
        // without it; the switch on the game's page turns it back on.
        if !stillRunning, seconds < 30, !madeGraphics,
           log.contains("Unhandled page fault") || log.contains("Unhandled exception") { return files }
        return []
    }

    public static func finding(gameName: String, files: [String]) -> DiagnosticFinding {
        DiagnosticFinding(kind: .gameMessage, severity: .error,
            title: "\(list(files)) in the game's folder stopped it",
            detail: "\(gameName)'s folder has \(list(files)), \(files.count == 1 ? "a file" : "files") a mod or an add-on put there. Alloy loaded \(files.count == 1 ? "it" : "them") as Windows would, and \(files.count == 1 ? "it" : "one of them") showed an error and ended the game before it drew anything.",
            suggestion: "Alloy has turned “\(settingTitle)” off for this game, so the next start uses Wine's own \(files.count == 1 ? "copy" : "copies"), as Alloy did before 3.0.2. Start the game again. If you need \(files.count == 1 ? "that file" : "those files") (a mod loader), turn it back on under Options on the game's page.",
            subject: "modloader", evidence: nil)
    }

    public static func list(_ found: [String]) -> String {
        found.count == 1 ? found[0] : found.dropLast().joined(separator: ", ") + " and " + found[found.count - 1]
    }
}
