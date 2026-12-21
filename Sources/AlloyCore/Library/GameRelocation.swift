import Foundation

/// Moving one game's files to another folder, such as an external SSD, from the game's own menu (email, 20 Dec 2026:
/// a Mac Studio with a small internal disk and a fast external one).
///
/// A Steam game moves the way Steam itself moves it: its folder and its `appmanifest` go to a Steam library on the
/// other drive (`SteamLibraryFolders.addLibrary`), so Steam still knows the game and updates it there. Any other
/// game's folder moves as it is. When that folder was inside the game's environment, where its launcher and the
/// Windows registry expect it, a link is left in its place.
///
/// Files are copied first and the originals removed only after the whole copy succeeded, so a full or unplugged
/// drive leaves the game where it was.
public enum GameRelocation {
    public enum Problem: Error, Equatable, LocalizedError {
        case same
        case notWritable
        case alreadyThere(String)
        case notEnoughSpace(needed: Int64, free: Int64)
        case notInstalled
        case partOfWindows
        case insideItself
        case noSteam
        case outsideItsStore

        public var errorDescription: String? {
            switch self {
            case .same: return "The game is already in that folder."
            case .notWritable: return "Alloy can't write to that folder. A drive formatted for Windows (NTFS) is read-only on a Mac."
            case .alreadyThere(let name): return "That folder already has something called “\(name)”. Choose another folder, or move that one away first."
            case let .notEnoughSpace(needed, free):
                let f = ByteCountFormatter.string(fromByteCount:countStyle:)
                return "That drive has \(f(free, .file)) free, and the game needs \(f(needed, .file))."
            case .notInstalled: return "Steam doesn't list this game as installed, so there is nothing to move yet."
            case .partOfWindows: return "This game's files are mixed with its environment's Windows files and can't be moved on their own. Move every environment instead, in Settings › Locations › Environment storage."
            case .insideItself: return "That folder is inside the game's own folder. Choose a folder outside it."
            case .noSteam: return "Alloy couldn't find Steam in this game's environment."
            case .outsideItsStore: return "This game is installed outside its store's environment, and the store would lose track of it if Alloy moved it. Move it from inside the store's own app instead."
            }
        }
    }

    public enum Kind: Equatable, Sendable {
        /// A Steam game: `common/<installDir>` and the manifest go from one library's `steamapps` to another's.
        case steam(appID: UInt32, installDir: String, from: URL, to: URL)
        /// Any other game: the folder moves to `to`; `leaveLink` puts a link where it was.
        case folder(from: URL, to: URL, leaveLink: Bool)
    }

    public struct Plan: Equatable, Sendable {
        public var kind: Kind
        /// Bytes that will be copied.
        public var needed: Int64
    }

    /// `"installdir"  "Hogwarts Legacy"` in a Steam app manifest.
    static func installDir(inManifest text: String) -> String? {
        let pattern = try! NSRegularExpression(pattern: #"^\s*"installdir"\s+"((?:[^"\\]|\\.)*)""#, options: [.anchorsMatchLines, .caseInsensitive])
        guard let m = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let r = Range(m.range(at: 1), in: text) else { return nil }
        let name = String(text[r]).replacingOccurrences(of: #"\\"#, with: #"\"#)
        return name.isEmpty || name.contains("/") || name.contains(#"\"#) || name == ".." ? nil : name
    }

    /// Folders of an environment that hold Windows itself or every program's files: never one game's own folder.
    static func isSharedWindowsFolder(_ folder: URL, prefix: URL) -> Bool {
        let root = prefix.standardizedFileURL.resolvingSymlinksInPath().path
        let path = folder.standardizedFileURL.resolvingSymlinksInPath().path
        guard path == root || path.hasPrefix(root + "/") else { return false }
        let inside = path.dropFirst(root.count).split(separator: "/").map { $0.lowercased() }
        if inside.count <= 1 { return true }                          // the environment, drive_c, dosdevices
        guard inside[0] == "drive_c" else { return true }
        if inside.count == 2 { return ["windows", "program files", "program files (x86)", "programdata", "users"].contains(inside[1]) }
        return inside[1] == "windows" || (inside[1] == "users" && inside.count <= 3)
    }

    /// What moving a folder game to `chosen` would do, or why it can't.
    public static func planFolderMove(game: Game, prefix: URL?, chosen: URL, fileManager fm: FileManager = .default) throws -> Plan {
        let from = game.folder.standardizedFileURL
        if let prefix, isSharedWindowsFolder(from, prefix: prefix) { throw Problem.partOfWindows }
        let dest = chosen.standardizedFileURL
        let to = dest.appendingPathComponent(from.lastPathComponent, isDirectory: true)
        let fromReal = from.resolvingSymlinksInPath().path, destReal = dest.resolvingSymlinksInPath().path
        if destReal == (fromReal as NSString).deletingLastPathComponent { throw Problem.same }
        if destReal == fromReal || destReal.hasPrefix(fromReal + "/") { throw Problem.insideItself }
        if fm.fileExists(atPath: to.path) { throw Problem.alreadyThere(to.lastPathComponent) }
        let needed = EnvironmentStorage.size(of: from.resolvingSymlinksInPath(), fileManager: fm)
        try checkRoom(at: dest, from: from, needed: needed, fileManager: fm)
        let inEnvironment = prefix.map { fromReal.hasPrefix($0.standardizedFileURL.resolvingSymlinksInPath().path + "/") } ?? false
        return Plan(kind: .folder(from: from, to: to, leaveLink: inEnvironment), needed: needed)
    }

    /// What moving a Steam game to the Steam library at `library` would do, or why it can't. `libraries` are the
    /// Steam install's library folders (`SteamLibraryFolders.folders`).
    public static func planSteamMove(appID: UInt32, libraries: [URL], to library: URL, fileManager fm: FileManager = .default) throws -> Plan {
        guard let from = libraries.first(where: { fm.fileExists(atPath: $0.appendingPathComponent("steamapps/appmanifest_\(appID).acf").path) }),
              let text = try? String(contentsOf: from.appendingPathComponent("steamapps/appmanifest_\(appID).acf"), encoding: .utf8),
              let dir = installDir(inManifest: text) else { throw Problem.notInstalled }
        if from.resolvingSymlinksInPath().path == library.resolvingSymlinksInPath().path { throw Problem.same }
        let target = library.appendingPathComponent("steamapps/common/\(dir)")
        if fm.fileExists(atPath: target.path) { throw Problem.alreadyThere(dir) }
        if fm.fileExists(atPath: library.appendingPathComponent("steamapps/appmanifest_\(appID).acf").path) { throw Problem.alreadyThere("appmanifest_\(appID).acf") }
        let source = from.appendingPathComponent("steamapps/common/\(dir)")
        let needed = fm.fileExists(atPath: source.path) ? EnvironmentStorage.size(of: source.resolvingSymlinksInPath(), fileManager: fm) : 0
        try checkRoom(at: library, from: source, needed: needed, fileManager: fm)
        return Plan(kind: .steam(appID: appID, installDir: dir, from: from, to: library), needed: needed)
    }

    static func checkRoom(at dest: URL, from: URL, needed: Int64, fileManager fm: FileManager) throws {
        do { try fm.createDirectory(at: dest, withIntermediateDirectories: true) } catch { throw Problem.notWritable }
        guard fm.isWritableFile(atPath: dest.path) else { throw Problem.notWritable }
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeURLKey]
        let values = try? dest.resourceValues(forKeys: keys)
        let sameVolume = values?.volume != nil && (try? from.resolvingSymlinksInPath().resourceValues(forKeys: [.volumeURLKey]))?.volume == values?.volume
        if !sameVolume {
            let free = values?.volumeAvailableCapacityForImportantUsage ?? Int64(values?.volumeAvailableCapacity ?? 0)
            let spare: Int64 = 1 << 30
            if free > 0, free < needed + spare { throw Problem.notEnoughSpace(needed: needed + spare, free: free) }
        }
    }

    /// Carries the plan out. Returns the game's new folder when it changed (a folder game moved without a link).
    @discardableResult
    public static func run(_ plan: Plan, fileManager fm: FileManager = .default, isCancelled: () -> Bool = { false },
                           progress: (Int64) -> Void = { _ in }) throws -> URL? {
        var copied: Int64 = 0
        func move(_ source: URL, to target: URL) throws {
            let real = source.resolvingSymlinksInPath()
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let a = try? real.resourceValues(forKeys: [.volumeURLKey]).volume
            let b = try? target.deletingLastPathComponent().resourceValues(forKeys: [.volumeURLKey]).volume
            if let a, let b, a == b {
                try fm.moveItem(at: real, to: target)   // one disk: a rename, nothing is copied
                return
            }
            do {
                try EnvironmentStorage.copyTree(real, to: target, fileManager: fm, isCancelled: isCancelled) { copied += $0; progress(copied) }
            } catch {
                try? fm.removeItem(at: target)
                throw error
            }
            try fm.removeItem(at: real)
        }
        switch plan.kind {
        case let .folder(from, to, leaveLink):
            // A folder that is already a link (moved before): the files move on, and the link is pointed at them.
            let wasLink = (try? fm.destinationOfSymbolicLink(atPath: from.path)) != nil
            try move(from, to: to)
            if wasLink { try? fm.removeItem(at: from) }
            if leaveLink || wasLink {
                try fm.createSymbolicLink(at: from, withDestinationURL: to)
                return nil
            }
            return to
        case let .steam(appID, dir, from, to):
            let manifest = "steamapps/appmanifest_\(appID).acf"
            let source = from.appendingPathComponent("steamapps/common/\(dir)")
            try fm.createDirectory(at: to.appendingPathComponent("steamapps/common"), withIntermediateDirectories: true)
            if fm.fileExists(atPath: source.path) { try move(source, to: to.appendingPathComponent("steamapps/common/\(dir)")) }
            // The manifest last: Steam reads a game as installed where its manifest is.
            try fm.copyItem(at: from.appendingPathComponent(manifest), to: to.appendingPathComponent(manifest))
            try fm.removeItem(at: from.appendingPathComponent(manifest))
            return nil
        }
    }

    /// Where a folder that is a link (left by a move) really is.
    public static func linkTarget(of folder: URL, fileManager fm: FileManager = .default) -> URL? {
        guard let target = try? fm.destinationOfSymbolicLink(atPath: folder.path) else { return nil }
        return target.hasPrefix("/") ? URL(fileURLWithPath: target, isDirectory: true)
            : folder.deletingLastPathComponent().appendingPathComponent(target, isDirectory: true).standardizedFileURL
    }
}
