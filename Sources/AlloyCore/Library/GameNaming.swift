import Foundation

/// The name Alloy suggests for a game added from a folder or from its program file.
///
/// A game's program often sits in a folder that says nothing about the game: `The Witcher 3/bin/x64_dx12/witcher3.exe`
/// was added as "x64_dx12", an Unreal game as "Win64", and a downloaded setup program in `~/Applications/PC Games`
/// as "PC Games" (reports, 16 Dec). The name comes from the first folder above the program that isn't one of those.
public enum GameNaming {
    /// Folders that only hold a game's programs.
    static let programFolders: Set<String> = [
        "bin", "bin32", "bin64", "bin_x64", "binx64", "binaries", "win32", "win64", "win_x64", "win-x64", "x64", "x86",
        "x86_64", "x64vk", "dx11", "dx12", "retail", "release", "shipping", "game", "system", "exe", "windows",
        "windowsnoeditor", "client", "build",
    ]
    /// Folders that hold many games or other things: never a game's name.
    static let sharedFolders: Set<String> = [
        "downloads", "desktop", "documents", "applications", "games", "pc games", "my games", "windows games",
        "gog games", "epic games", "program files", "program files (x86)", "drive_c", "common", "steamapps",
        "steamlibrary", "volumes", "users", "library", "home", "temp", "tmp",
    ]

    /// The shared folders nobody names a game after: an entry called "Downloads" was a setup program added from
    /// the Downloads folder by choosing the folder (18 Dec). ("Home", "Library" and "Common" could be a game.)
    static let holdsManyThings: Set<String> = [
        "downloads", "desktop", "documents", "applications", "games", "pc games", "my games", "windows games",
        "program files", "program files (x86)", "drive_c", "steamapps", "steamlibrary",
    ]

    static func isProgramFolder(_ name: String) -> Bool {
        let lower = name.lowercased()
        // "x64_dx12", "win64_shipping", "bin_dx11"…
        return programFolders.contains(lower)
            || ["x64_", "x86_", "win64_", "win32_", "bin_"].contains(where: lower.hasPrefix)
    }

    /// - Parameters:
    ///   - folder: the folder the person chose, or the folder of the program they chose.
    ///   - executable: the program's file name when they chose a program, else nil.
    public static func suggestedName(folder: URL, executable: String? = nil, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                     fileManager: FileManager = .default) -> String {
        var candidate = folder.standardizedFileURL
        var hops = 0
        while hops < 5, candidate.pathComponents.count > 2, isProgramFolder(candidate.lastPathComponent) {
            candidate.deleteLastPathComponent()
            hops += 1
        }
        // Unreal: `<Game>/<Project>/Binaries/Win64` ends at the project's code name ("Phoenix"); the game's folder is
        // the one that also holds Engine.
        if hops > 0, candidate.pathComponents.count > 2 {
            var isDirectory: ObjCBool = false
            let engine = candidate.deletingLastPathComponent().appendingPathComponent("Engine")
            if fileManager.fileExists(atPath: engine.path, isDirectory: &isDirectory), isDirectory.boolValue {
                candidate.deleteLastPathComponent()
            }
        }
        let name = candidate.lastPathComponent
        let shared = sharedFolders.contains(name.lowercased()) || candidate.pathComponents.count <= 2
            || candidate.path == home.standardizedFileURL.path || isProgramFolder(name)
        guard shared else { return name }
        guard let executable, !executable.isEmpty else { return folder.lastPathComponent }
        let file = URL(fileURLWithPath: executable)
        if looksLikeInstaller(file.lastPathComponent) { return GameInstaller.suggestedName(for: file) }
        return readable(file.deletingPathExtension().lastPathComponent)
    }

    /// A library entry still named after a folder programs sit in ("Game", "x64", "Binaries"), from before Alloy knew
    /// better (Elden Ring was "Game", after `ELDEN RING/Game/eldenring.exe`): the name it would get today, or nil
    /// when the name is fine or no better one is found. A name a person typed is never one of those folder names.
    public static func betterName(for game: Game, fileManager: FileManager = .default) -> String? {
        guard isProgramFolder(game.name) || holdsManyThings.contains(game.name.lowercased()) else { return nil }
        let program = game.executableURL
        let name = suggestedName(folder: program.deletingLastPathComponent(), executable: program.lastPathComponent, fileManager: fileManager)
        // Never a drive's name ("/Volumes/T7/x64/game.exe" has no folder of the game's own).
        let parts = program.standardizedFileURL.pathComponents
        if parts.count > 2, parts[1] == "Volumes", parts[2] == name { return nil }
        return name.isEmpty || name == game.name || isProgramFolder(name) || holdsManyThings.contains(name.lowercased()) ? nil : name
    }

    /// The game's folder for a program the person chose, and the program's path inside it. A program in
    /// `bin/x64_dx12` or `Binaries/Win64` belongs to the folder above those: from there Alloy finds the game's DLSS
    /// files, anti-cheat, artwork and its other programs (a DirectX 11 version in `bin/x64`), none of which it saw
    /// from the program's own folder. Never climbs into a folder many games share.
    public static func gameFolder(forProgram program: URL, fileManager: FileManager = .default) -> (folder: URL, relativePath: String) {
        let own = program.deletingLastPathComponent().standardizedFileURL
        var candidate = own
        var hops = 0
        while hops < 5, candidate.pathComponents.count > 2, isProgramFolder(candidate.lastPathComponent) {
            candidate.deleteLastPathComponent()
            hops += 1
        }
        if hops > 0, candidate.pathComponents.count > 2 {
            var isDirectory: ObjCBool = false
            let engine = candidate.deletingLastPathComponent().appendingPathComponent("Engine")
            if fileManager.fileExists(atPath: engine.path, isDirectory: &isDirectory), isDirectory.boolValue {
                candidate.deleteLastPathComponent()
            }
        }
        let name = candidate.lastPathComponent.lowercased()
        guard hops > 0, !sharedFolders.contains(name), candidate.pathComponents.count > 2, !isProgramFolder(name) else {
            return (own, program.lastPathComponent)
        }
        let relative = program.standardizedFileURL.pathComponents.dropFirst(candidate.pathComponents.count).joined(separator: "/")
        return (candidate, relative)
    }

    /// "witcher3" stays; "BeamNG.drive.x64" → "BeamNG.drive"; "Marvel-Win64-Shipping" → "Marvel".
    static func readable(_ stem: String) -> String {
        var name = stem
        for suffix in ["-Win64-Shipping", "-WinGDK-Shipping", "-Win32-Shipping", ".x64", ".x86", "_x64", "_x86", "-x64", "64"] {
            if name.count > suffix.count + 2, name.lowercased().hasSuffix(suffix.lowercased()) {
                name = String(name.dropLast(suffix.count))
                break
            }
        }
        name = name.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? stem : name
    }

    /// A setup or downloader program rather than a game: it belongs under Install from Setup File.
    public static func looksLikeInstaller(_ fileName: String) -> Bool {
        let lower = fileName.lowercased()
        guard lower.hasSuffix(".exe") || lower.hasSuffix(".msi") else { return false }
        if lower.hasSuffix(".msi") { return true }
        let stem = String(lower.dropLast(4))
        let words = stem.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return words.contains(where: { ["setup", "install", "installer", "webinstaller", "websetup"].contains($0) })
            || stem.hasPrefix("setup") || stem.hasSuffix("setup") || stem.hasSuffix("installer") || stem.hasPrefix("install")
    }
}
