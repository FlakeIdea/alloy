import Foundation

/// Installs a game from its Windows setup program (setup.exe or .msi) into the game's own environment, then finds
/// the game among the programs the setup added. The setup runs only after the user chose it and confirmed.
public enum GameInstaller {
    /// Folders under drive_c that setups install into; Windows' own folder is never searched.
    static let skippedTopFolders: Set<String> = ["windows"]

    /// Programs under drive_c, as paths relative to drive_c.
    public static func executables(in prefix: WinePrefix, limit: Int = 50_000,
                                   fileManager: FileManager = .default) -> Set<String> {
        let root = prefix.path.appendingPathComponent("drive_c").standardizedFileURL.resolvingSymlinksInPath()
        let base = root.path + "/"
        guard let walker = fileManager.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: Set<String> = []
        var seen = 0
        for case let url as URL in walker {
            seen += 1
            if seen > limit { break }
            let relative = String(url.standardizedFileURL.path.dropFirst(base.count))
            let parts = relative.split(separator: "/")
            if parts.count == 1, skippedTopFolders.contains(parts[0].lowercased()) { walker.skipDescendants(); continue }
            // Wine links "My Documents" and friends to the Mac's home folders; never walk into those.
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { walker.skipDescendants(); continue }
            guard url.pathExtension.lowercased() == "exe" else { continue }
            found.insert(relative)
        }
        return found
    }

    /// The game a setup program installed, when that setup was added to the library as the game itself and has just
    /// run: Play would only run the setup again (a player's report, a setup that ran 24 minutes and installed its game).
    /// `programsBefore`: `executables(in:)` just before the setup started. Programs are compared by path, not by date:
    /// installers give the files they write the dates the files were built on, and on a Mac that moves a file's
    /// creation date back too.
    public static func gameInstalledBy(setup: Game, prefix: WinePrefix, programsBefore: Set<String>) -> Game? {
        guard GameNaming.looksLikeInstaller(URL(fileURLWithPath: setup.executableRelativePath).lastPathComponent) else { return nil }
        let added = executables(in: prefix).subtracting(programsBefore)
        guard var game = installedGame(name: gameName(forSetupNamed: setup.name, file: setup.executableRelativePath),
                                       newExecutables: added, prefix: prefix),
              !GameNaming.looksLikeInstaller(URL(fileURLWithPath: game.executableRelativePath).lastPathComponent) else { return nil }
        game.notes = "Installed by \(setup.executableRelativePath)."
        return game
    }


    /// The folder holding most of the new programs, two levels below drive_c (for example
    /// "Program Files/Some Game" or "GOG Games/Some Game"), or one level for setups that install to C:\SomeGame.
    public static func installFolder(newExecutables: Set<String>) -> String? {
        let installers = ExecutableScanner.ignoredNames
        // What a setup unpacks to work with is not what it installed: a web installer that only got as far as its
        // temporary folder left "users/…/AppData/Local/Temp/is-2CGA0.tmp/7za.exe" as the game, and the file was gone
        // by the next start (World of Warships, 17 Dec).
        let newExecutables = newExecutables.filter { !isTemporary($0) }
        let useful = newExecutables.filter { path in
            let name = (path as NSString).lastPathComponent.lowercased()
            return !installers.contains { name.contains($0) }
        }
        var counts: [String: Int] = [:]
        for path in useful.isEmpty ? newExecutables : useful {
            let parts = path.split(separator: "/").map(String.init)
            guard parts.count >= 2 else { continue }
            let containers = ["program files", "program files (x86)", "gog games", "games", "users", "programdata"]
            let depth = containers.contains(parts[0].lowercased()) && parts.count >= 3 ? 2 : 1
            counts[parts.prefix(depth).joined(separator: "/"), default: 0] += 1
        }
        return counts.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
    }

    /// True for a path inside a temporary folder: "Temp", "tmp", or an installer's own "is-XXXXX.tmp".
    static func isTemporary(_ relativePath: String) -> Bool {
        relativePath.split(separator: "/").dropLast().contains { part in
            let name = part.lowercased()
            return name == "temp" || name == "tmp" || name.hasSuffix(".tmp")
        }
    }

    /// A library entry for what the setup installed, or nil when it added no program Alloy can start.
    /// The game's name from a setup entry's: "Umineko Setup" → "Umineko", "UminekoSetup" → "Umineko" (from its file).
    static func gameName(forSetupNamed name: String, file: String) -> String {
        guard GameNaming.looksLikeInstaller(name + ".exe") else { return name }
        let setupWords: Set<String> = ["setup", "install", "installer", "webinstaller", "websetup"]
        let kept = name.split(separator: " ").filter { !setupWords.contains($0.lowercased()) }.joined(separator: " ")
        return !kept.isEmpty && !GameNaming.looksLikeInstaller(kept + ".exe") ? kept : suggestedName(for: URL(fileURLWithPath: file))
    }

    public static func installedGame(name: String, newExecutables: Set<String>, prefix: WinePrefix) -> Game? {
        guard let relativeFolder = installFolder(newExecutables: newExecutables) else { return nil }
        let folder = prefix.path.appendingPathComponent("drive_c").appendingPathComponent(relativeFolder)
        guard let best = ExecutableScanner.scan(folder: folder).first(where: { $0.score >= 0 && $0.machine?.isSupportedByWineOnMac == true }) else {
            return nil
        }
        return Game(name: name, folder: folder, executableRelativePath: best.relativePath, prefixID: prefix.id,
                    artwork: ArtworkFinder.find(in: folder))
    }

    /// Windows path for a Mac file, through the Z: drive Wine maps to "/".
    public static func windowsPath(for url: URL) -> String {
        "Z:" + url.standardizedFileURL.path.replacingOccurrences(of: "/", with: "\\")
    }

    /// The command that runs the setup: the program itself, or Wine's msiexec for an .msi package.
    public static func setupCommand(installer: URL, prefix: WinePrefix, runtime: WineRuntime, backend: WineBackend) throws -> LaunchCommand {
        if installer.pathExtension.lowercased() == "msi" {
            return try backend.wineToolCommand(["msiexec", "/i", windowsPath(for: installer)], prefix: prefix, runtime: runtime)
        }
        let game = Game(name: "Setup", folder: installer.deletingLastPathComponent(),
                        executableRelativePath: installer.lastPathComponent, prefixID: prefix.id)
        return try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions())
    }

    /// A display name from the setup's file name: "setup_some_game_1.2.exe" → "Some Game".
    public static func suggestedName(for installer: URL) -> String {
        var stem = installer.deletingPathExtension().lastPathComponent
        for noise in ["setup_", "setup-", "install_", "_setup", "-setup", "setup", "installer"] {
            stem = stem.replacingOccurrences(of: noise, with: " ", options: .caseInsensitive)
        }
        let words = stem.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            .split(separator: " ").filter { !$0.allSatisfy { $0.isNumber || $0 == "." || $0 == "(" || $0 == ")" } }
        let name = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        return name.isEmpty ? "New Game" : name
    }
}
