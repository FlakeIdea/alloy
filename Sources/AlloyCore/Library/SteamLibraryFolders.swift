import Foundation

/// Steam can keep games in more than one library folder, for example on an external drive, and lists them all in
/// `steamapps/libraryfolders.vdf`. Alloy only read the folder inside Steam's own install, so games on another
/// drive were missing from its library while Steam still started them (Reddit, 16 Dec 2026). Only folders Steam
/// itself lists, which the player added in Steam, are read.
public enum SteamLibraryFolders {
    /// The Windows paths in libraryfolders.vdf (`"path"  "Z:\\Volumes\\Games\\SteamLibrary"`), unescaped.
    static func windowsPaths(inVDF text: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: #"^\s*"path"\s+"((?:[^"\\]|\\.)*)""#, options: [.anchorsMatchLines, .caseInsensitive])
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            Range(m.range(at: 1), in: text).map { String(text[$0]).replacingOccurrences(of: #"\\"#, with: #"\"#) }
        }
    }

    /// The Mac folder for a Windows path in the prefix: C: is drive_c, other letters follow their dosdevices link.
    static func macPath(forWindows path: String, prefix: URL, fileManager: FileManager = .default) -> URL? {
        let parts = path.replacingOccurrences(of: #"\"#, with: "/").split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let drive = parts.first, drive.count == 2, drive.hasSuffix(":"), drive.first!.isLetter,
              !parts.dropFirst().contains(where: { $0 == ".." }) else { return nil }
        let letter = drive.lowercased()
        let root: URL
        if letter == "c:" {
            root = prefix.appendingPathComponent("drive_c", isDirectory: true)
        } else {
            let link = prefix.appendingPathComponent("dosdevices").appendingPathComponent(letter)
            guard let target = try? fileManager.destinationOfSymbolicLink(atPath: link.path) else { return nil }
            root = target.hasPrefix("/") ? URL(fileURLWithPath: target, isDirectory: true)
                : link.deletingLastPathComponent().appendingPathComponent(target, isDirectory: true)
        }
        return parts.dropFirst().reduce(root) { $0.appendingPathComponent($1, isDirectory: true) }
    }

    /// Every library folder of the Steam install at `steamFolder` (the folder holding steam.exe), its own first.
    public static func folders(steamFolder: URL, prefix: URL, fileManager: FileManager = .default) -> [URL] {
        var result = [steamFolder.standardizedFileURL]
        let vdf = steamFolder.appendingPathComponent("steamapps/libraryfolders.vdf")
        guard let text = try? String(contentsOf: vdf, encoding: .utf8) else { return result }
        for path in windowsPaths(inVDF: text) {
            guard let url = macPath(forWindows: path, prefix: prefix, fileManager: fileManager)?.standardizedFileURL,
                  !result.contains(where: { $0.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path }) else { continue }
            result.append(url)
        }
        return result
    }

    /// Drive letters (other than C: and Z:) that the libraries use, so Alloy keeps them when it tidies drive letters.
    public static func driveLetters(steamFolder: URL) -> Set<String> {
        let vdf = steamFolder.appendingPathComponent("steamapps/libraryfolders.vdf")
        guard let text = try? String(contentsOf: vdf, encoding: .utf8) else { return [] }
        return Set(windowsPaths(inVDF: text).compactMap { path in
            let drive = String(path.prefix(2)).lowercased()
            return drive.count == 2 && drive.hasSuffix(":") && !["c:", "z:"].contains(drive) ? drive : nil
        })
    }

    /// The library folder holding the app's manifest, or Steam's own folder.
    public static func folder(holding appID: UInt32, steamFolder: URL, prefix: URL, fileManager: FileManager = .default) -> URL {
        folders(steamFolder: steamFolder, prefix: prefix, fileManager: fileManager).first {
            fileManager.fileExists(atPath: $0.appendingPathComponent("steamapps/appmanifest_\(appID).acf").path)
        } ?? steamFolder
    }

    // MARK: Adding a library on another drive

    public enum AddProblem: Error, Equatable, LocalizedError {
        case notWritable
        case noFreeLetter
        case insideEnvironment

        public var errorDescription: String? {
            switch self {
            case .notWritable: return "Alloy can't write to that folder. A drive formatted for Windows (NTFS) is read-only on a Mac."
            case .noFreeLetter: return "This environment has no free Windows drive letter left."
            case .insideEnvironment: return "That folder is inside the environment Steam is in. Steam already installs games there; choose a folder on the other drive."
            }
        }
    }

    public struct Added: Equatable, Sendable {
        /// The library folder on the Mac (`<chosen>/SteamLibrary`).
        public var folder: URL
        /// Its Windows drive letter in the environment, as "D:".
        public var drive: String
        /// False when Steam already had this library.
        public var isNew: Bool
    }

    /// The library entry Steam writes for a folder, numbered `index`.
    static func entry(index: Int, windowsPath: String, contentID: UInt64) -> String {
        let path = windowsPath.replacingOccurrences(of: #"\"#, with: #"\\"#)
        return "\t\"\(index)\"\n\t{\n\t\t\"path\"\t\t\"\(path)\"\n\t\t\"label\"\t\t\"\"\n\t\t\"contentid\"\t\t\"\(contentID)\"\n"
            + "\t\t\"totalsize\"\t\t\"0\"\n\t\t\"apps\"\n\t\t{\n\t\t}\n\t}\n"
    }

    /// `text` (a libraryfolders.vdf) with one more library; an empty or missing list gets Steam's own folder first.
    static func adding(windowsPath: String, contentID: UInt64, toVDF text: String?, steamWindowsPath: String) -> String {
        guard let text, let end = text.range(of: "}", options: .backwards) else {
            return "\"libraryfolders\"\n{\n" + entry(index: 0, windowsPath: steamWindowsPath, contentID: contentID ^ 0x5A5A)
                + entry(index: 1, windowsPath: windowsPath, contentID: contentID) + "}\n"
        }
        let index = windowsPaths(inVDF: text).count
        return String(text[..<end.lowerBound]) + entry(index: index, windowsPath: windowsPath, contentID: contentID) + String(text[end.lowerBound...])
    }

    /// Gives Steam a library folder inside `chosen` (a folder on another drive), so its install window offers that
    /// drive: a `SteamLibrary` folder there, a Windows drive letter for `chosen` in the environment, and the entry in
    /// Steam's library list. Steam must not be running (it rewrites the list when it quits). Nothing is changed when
    /// Steam already has that library.
    public static func addLibrary(at chosen: URL, steamFolder: URL, prefix: URL, fileManager fm: FileManager = .default,
                                  contentID: UInt64 = .random(in: 1_000_000_000...UInt64(Int64.max))) throws -> Added {
        let base = chosen.standardizedFileURL
        let library = base.lastPathComponent == "SteamLibrary" ? base : base.appendingPathComponent("SteamLibrary", isDirectory: true)
        let root = library.deletingLastPathComponent()
        let prefixReal = prefix.standardizedFileURL.resolvingSymlinksInPath().path
        if root.resolvingSymlinksInPath().path == prefixReal || root.resolvingSymlinksInPath().path.hasPrefix(prefixReal + "/") { throw AddProblem.insideEnvironment }
        let devices = prefix.appendingPathComponent("dosdevices")
        func letter(for folder: URL) -> String? {
            (try? fm.contentsOfDirectory(atPath: devices.path))?.sorted().first { name in
                name.count == 2 && name.hasSuffix(":") && !["c:", "z:"].contains(name.lowercased())
                    && (try? fm.destinationOfSymbolicLink(atPath: devices.appendingPathComponent(name).path))
                        .map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path } == true
            }?.lowercased()
        }
        if let existing = folders(steamFolder: steamFolder, prefix: prefix, fileManager: fm)
            .first(where: { $0.resolvingSymlinksInPath().path == library.resolvingSymlinksInPath().path }),
           let drive = letter(for: root) {
            return Added(folder: existing, drive: drive.uppercased(), isNew: false)
        }
        do { try fm.createDirectory(at: library.appendingPathComponent("steamapps/common"), withIntermediateDirectories: true) }
        catch { throw AddProblem.notWritable }
        guard fm.isWritableFile(atPath: library.path) else { throw AddProblem.notWritable }
        let drive: String
        if let have = letter(for: root) {
            drive = have
        } else {
            let used = Set(((try? fm.contentsOfDirectory(atPath: devices.path)) ?? []).map { $0.lowercased() })
            guard let free = "defghijklmnopqrstuvwxy".map({ "\($0):" }).first(where: { !used.contains($0) }) else { throw AddProblem.noFreeLetter }
            try fm.createDirectory(at: devices, withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: devices.appendingPathComponent(free).path, withDestinationPath: root.path)
            drive = free
        }
        let marker = library.appendingPathComponent("libraryfolder.vdf")
        if !fm.fileExists(atPath: marker.path) {
            try? Data("\"libraryfolder\"\n{\n\t\"contentid\"\t\t\"\(contentID)\"\n\t\"label\"\t\t\"\"\n}\n".utf8).write(to: marker)
        }
        let windowsPath = drive.uppercased() + #"\SteamLibrary"#
        // Steam's own folder as Windows names it, for a list that doesn't exist yet.
        let drivePath = prefix.appendingPathComponent("drive_c").standardizedFileURL.path
        let steamPath = steamFolder.standardizedFileURL.path
        let steamWindows = steamPath.hasPrefix(drivePath + "/")
            ? "C:" + steamPath.dropFirst(drivePath.count).replacingOccurrences(of: "/", with: #"\"#) : #"C:\Program Files (x86)\Steam"#
        // Steam reads config/libraryfolders.vdf and keeps a copy in steamapps.
        for relative in ["config/libraryfolders.vdf", "steamapps/libraryfolders.vdf"] {
            let file = steamFolder.appendingPathComponent(relative)
            let text = try? String(contentsOf: file, encoding: .utf8)
            if let text, windowsPaths(inVDF: text).contains(where: { $0.lowercased() == windowsPath.lowercased() }) { continue }
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(adding(windowsPath: windowsPath, contentID: contentID, toVDF: text, steamWindowsPath: steamWindows).utf8).write(to: file, options: .atomic)
        }
        return Added(folder: library, drive: drive.uppercased(), isNew: true)
    }
}
