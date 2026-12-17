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
}
