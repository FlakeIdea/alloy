import Foundation

/// Steam games someone already downloaded in CrossOver, played through Steam in Alloy without downloading them again.
///
/// A Steam game needs Steam running beside it, and Alloy can't use the Steam inside a CrossOver bottle, so started from
/// the bottle's folder such a game closes at once (Expedition 33: code 53 after a second). Steam in Alloy can use the
/// same files: each library folder the bottle's Steam lists is added to Alloy's Steam (its `libraryfolders.vdf`), as
/// Settings → Storage → Add Drive would, and Steam then shows those games as installed.
///
/// Alloy only reads the bottles, and only when the person asks. Library folders on other disks (/Volumes) are left
/// out: Alloy never opens other drives. Steam in Alloy then keeps the games it shares with CrossOver up to date, so
/// only one of the two Steams should be open at a time.
public enum CrossOverSteam {
    public struct Library: Equatable, Sendable {
        /// The bottle's name, as CrossOver shows it.
        public var bottle: String
        /// The library folder (it holds `steamapps`).
        public var folder: URL
        /// Fully installed games in it, by name.
        public var games: [String]
        /// Their Steam app IDs and sizes on disk, as Steam lists them for a library.
        public var apps: [(id: String, size: String)] = []

        public static func == (a: Library, b: Library) -> Bool {
            a.bottle == b.bottle && a.folder == b.folder && a.games == b.games && a.apps.map(\.id) == b.apps.map(\.id)
        }
    }

    /// Where CrossOver keeps its bottles.
    public static func bottlesFolder(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/CrossOver/Bottles", isDirectory: true)
    }

    static let steamFolders = ["drive_c/Program Files (x86)/Steam", "drive_c/Program Files/Steam"]

    static func isOnOtherDisk(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return path == "/Volumes" || path.hasPrefix("/Volumes/")
    }

    /// Fully installed Steam games in a library folder (StateFlags bit 4), without Steam's own redistributables.
    static func installedGames(in library: URL, fileManager: FileManager) -> [(name: String, id: String, size: String)] {
        let apps = library.appendingPathComponent("steamapps")
        let files = (try? fileManager.contentsOfDirectory(at: apps, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("appmanifest_") && $0.pathExtension == "acf" }
            .compactMap { url -> (name: String, id: String, size: String)? in
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                let values = StoreLibraryScanner.vdfValues(text)
                guard let id = values["appid"], !id.isEmpty, id.allSatisfy(\.isNumber), id != "228980",
                      let name = values["name"], !name.isEmpty,
                      let flags = values["StateFlags"].flatMap(Int.init), flags & 4 != 0 else { return nil }
                let size = values["SizeOnDisk"].flatMap { $0.allSatisfy(\.isNumber) && !$0.isEmpty ? $0 : nil } ?? "0"
                return (name, id, size)
            }
            .sorted { $0.name < $1.name }
    }

    /// Every Steam library with installed games in CrossOver's bottles, on this Mac's own disk.
    public static func libraries(bottlesFolder: URL = bottlesFolder(), fileManager: FileManager = .default) -> [Library] {
        let bottles = (try? fileManager.contentsOfDirectory(at: bottlesFolder, includingPropertiesForKeys: [.isDirectoryKey]))?
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
        var seen = Set<String>()
        var result: [Library] = []
        for bottle in bottles {
            for relative in steamFolders {
                let steam = bottle.appendingPathComponent(relative, isDirectory: true)
                guard fileManager.fileExists(atPath: steam.appendingPathComponent("steamapps").path) else { continue }
                // Resolving the bottle's drive letters reads only its own links, never the disks they point at.
                for folder in SteamLibraryFolders.folders(steamFolder: steam, prefix: bottle, fileManager: fileManager)
                    where !isOnOtherDisk(folder) {
                    let key = folder.resolvingSymlinksInPath().path.lowercased()
                    guard !isOnOtherDisk(folder.resolvingSymlinksInPath()), seen.insert(key).inserted else { continue }
                    let games = installedGames(in: folder, fileManager: fileManager)
                    if !games.isEmpty {
                        result.append(Library(bottle: bottle.lastPathComponent, folder: folder, games: games.map(\.name),
                                              apps: games.map { ($0.id, $0.size) }))
                    }
                }
            }
        }
        return result
    }

    /// Steam libraries with installed games in a folder the person chose: another Wine wrapper's bottle or prefix
    /// (NotProton, Whisky, Heroic, a Wine prefix), its Steam folder, a Steam library folder, or its steamapps folder.
    /// Only the chosen folder is read, a few levels down: links are never followed (a Wine prefix links to the home
    /// folders) and game folders (steamapps/common) aren't entered. Libraries that this Steam lists elsewhere are
    /// included when they are on this Mac's disk or on the chosen folder's own disk.
    public static func libraries(in chosen: URL, fileManager: FileManager = .default) -> [Library] {
        let root = chosen.standardizedFileURL
        let name = root.lastPathComponent
        let ownDisk: String? = isOnOtherDisk(root) ? root.pathComponents.prefix(3).joined(separator: "/").replacingOccurrences(of: "//", with: "/") : nil
        func allowed(_ url: URL) -> Bool {
            let path = url.resolvingSymlinksInPath().path
            guard isOnOtherDisk(url.resolvingSymlinksInPath()) else { return true }
            guard let ownDisk else { return false }
            return path == ownDisk || path.hasPrefix(ownDisk + "/")
        }
        func isDirectory(_ url: URL) -> Bool {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }
        // Folders holding steamapps, found by walking down from the chosen folder.
        var libraries: [URL] = []
        var queue: [(URL, Int)] = [(root, 0)]
        var visited = 0
        let skipped: Set<String> = ["windows", "common", "dosdevices", "shadercache", "compatdata", "downloading", "temp",
                                    "workshop", "users", "programdata", ".git", "node_modules"]
        while !queue.isEmpty, visited < 4000 {
            let (folder, depth) = queue.removeFirst()
            visited += 1
            if folder.lastPathComponent.lowercased() == "steamapps" {
                libraries.append(folder.deletingLastPathComponent())
                continue
            }
            guard depth < 6, let children = try? fileManager.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsPackageDescendants]) else { continue }
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                where isDirectory(child) && !skipped.contains(child.lastPathComponent.lowercased()) {
                queue.append((child, depth + 1))
            }
        }
        if root.lastPathComponent.lowercased() == "common" { libraries.append(root.deletingLastPathComponent().deletingLastPathComponent()) }
        var seen = Set<String>()
        var result: [Library] = []
        func consider(_ folder: URL) {
            let key = folder.resolvingSymlinksInPath().path.lowercased()
            guard allowed(folder), seen.insert(key).inserted else { return }
            let games = installedGames(in: folder, fileManager: fileManager)
            if !games.isEmpty {
                result.append(Library(bottle: name, folder: folder.standardizedFileURL, games: games.map(\.name),
                                      apps: games.map { ($0.id, $0.size) }))
            }
        }
        for library in libraries {
            consider(library)
            // A Steam install lists its other libraries; their Windows paths are read through the prefix around it.
            guard fileManager.fileExists(atPath: library.appendingPathComponent("steamapps/libraryfolders.vdf").path) else { continue }
            var prefix = library
            while prefix.pathComponents.count > 1, prefix.lastPathComponent != "drive_c" { prefix.deleteLastPathComponent() }
            guard prefix.lastPathComponent == "drive_c" else { continue }
            for folder in SteamLibraryFolders.folders(steamFolder: library, prefix: prefix.deletingLastPathComponent(), fileManager: fileManager) {
                consider(folder)
            }
        }
        return result
    }

    /// The folder as Windows programs in Alloy's environments see it: Z: is the Mac's own disk.
    public static func windowsPath(for folder: URL) -> String {
        "Z:" + folder.standardizedFileURL.path.replacingOccurrences(of: "/", with: #"\"#)
    }

    static func escaped(_ s: String) -> String {
        s.replacingOccurrences(of: #"\"#, with: #"\\"#).replacingOccurrences(of: "\"", with: #"\""#)
    }

    /// The library's own content ID (`libraryfolder.vdf`, written by the Steam that made it), so Alloy's Steam knows it
    /// as the same library; a new one otherwise.
    static func contentID(of folder: URL) -> String {
        if let text = try? String(contentsOf: folder.appendingPathComponent("libraryfolder.vdf"), encoding: .utf8),
           let id = StoreLibraryScanner.vdfValues(text)["contentid"], !id.isEmpty, id.allSatisfy(\.isNumber) {
            return id
        }
        // The bottle's own Steam folder: its ID is entry "0" in that Steam's list, the first one written.
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent("steam.exe").path),
           let text = try? String(contentsOf: folder.appendingPathComponent("steamapps/libraryfolders.vdf"), encoding: .utf8),
           let zero = text.range(of: "\"0\""),
           let match = text[zero.upperBound...].firstMatch(of: #/"contentid"\s+"(\d{5,20})"/#) {
            return String(match.1)
        }
        return String(UInt64.random(in: 1_000_000_000_000_000_000...9_000_000_000_000_000_000))
    }

    public enum AddError: Error, Equatable, LocalizedError {
        case steamNotSetUp
        public var errorDescription: String? {
            "Open Steam in Alloy and sign in once first, then quit it: Steam writes its list of game folders the first time it runs."
        }
    }

    /// Adds the libraries to the Steam install at `steamFolder` (Alloy's, with Steam quit: Steam rewrites the file as it
    /// closes). Ones already listed are skipped; the file as it was is kept beside it. Returns how many were added.
    @discardableResult
    public static func add(_ libraries: [Library], toSteamFolder steamFolder: URL, fileManager: FileManager = .default) throws -> Int {
        let vdf = steamFolder.appendingPathComponent("steamapps/libraryfolders.vdf")
        guard let text = try? String(contentsOf: vdf, encoding: .utf8), let close = text.lastIndex(of: "}") else {
            throw AddError.steamNotSetUp
        }
        let listed = Set(SteamLibraryFolders.windowsPaths(inVDF: text).map { $0.lowercased() })
        let keys = try! NSRegularExpression(pattern: #"^\t"(\d+)"\s*$"#, options: .anchorsMatchLines)
        var next = (keys.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range(at: 1), in: text).flatMap { Int(text[$0]) } }.max() ?? -1) + 1
        var block = ""
        for library in libraries {
            let path = windowsPath(for: library.folder)
            guard !listed.contains(path.lowercased()) else { continue }
            block += """
            \t"\(next)"
            \t{
            \t\t"path"\t\t"\(escaped(path))"
            \t\t"label"\t\t""
            \t\t"contentid"\t\t"\(contentID(of: library.folder))"
            \t\t"totalsize"\t\t"0"
            \t\t"update_clean_bytes_tally"\t\t"0"
            \t\t"time_last_update_verified"\t\t"0"
            \t\t"apps"
            \t\t{
            \(library.apps.map { "\t\t\t\"\($0.id)\"\t\t\"\($0.size)\"\n" }.joined())\t\t}
            \t}

            """
            next += 1
        }
        guard !block.isEmpty else { return 0 }
        let backup = vdf.appendingPathExtension("alloy-backup")
        if fileManager.fileExists(atPath: backup.path) { try fileManager.removeItem(at: backup) }
        try fileManager.copyItem(at: vdf, to: backup)
        var updated = text
        updated.insert(contentsOf: block, at: close)
        try updated.write(to: vdf, atomically: true, encoding: .utf8)
        return block.components(separatedBy: "\"path\"").count - 1
    }
}
