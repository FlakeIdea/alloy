import Foundation

/// Moving Alloy's environments (each game's Windows files, and the games Steam or Epic installed into them) to
/// another folder, such as an external SSD, for Macs short on space (Reddit, 16 Dec 2026). Changing "Environment
/// storage" used to only point Alloy at the new folder: environments already made disappeared from Alloy while
/// their files stayed where they were.
///
/// The move copies every environment first, checks the copy, and only then switches Alloy over and removes the
/// originals, so a failure (a full or unplugged drive) leaves everything as it was. Links inside an environment
/// (Wine's drive letters, and folders such as Documents that point into the person's home) are copied as links,
/// never followed.
public enum EnvironmentStorage {
    public enum Problem: Error, Equatable, LocalizedError {
        case same
        case insideAnEnvironment
        case notWritable
        case noLinks
        case caseSensitive
        case alreadyUsed
        case notEnoughSpace(needed: Int64, free: Int64)

        public var errorDescription: String? {
            switch self {
            case .same: return "Alloy already keeps its environments there."
            case .insideAnEnvironment: return "That folder is inside an environment. Choose a folder outside Alloy's environments."
            case .notWritable: return "Alloy can't write to that folder. A drive formatted for Windows (NTFS) is read-only on a Mac."
            case .noLinks: return "That drive's format (such as ExFAT or FAT) can't hold the links Windows environments need. Use a drive formatted as APFS or Mac OS Extended."
            case .caseSensitive: return "That drive is case-sensitive, and many Windows games break on it. Use a drive formatted as APFS or Mac OS Extended without case-sensitivity."
            case .alreadyUsed: return "That folder already holds Alloy environments. Choose an empty folder."
            case let .notEnoughSpace(needed, free):
                let f = ByteCountFormatter.string(fromByteCount:countStyle:)
                return "That drive has \(f(free, .file)) free, and the environments need \(f(needed, .file))."
            }
        }
    }

    /// The folder the files go into: a folder named Alloy inside the one chosen, unless it is already called that.
    public static func destination(for chosen: URL) -> URL {
        let url = chosen.standardizedFileURL
        return url.lastPathComponent == "Alloy" ? url : url.appendingPathComponent("Alloy", isDirectory: true)
    }

    /// The folders that move: each environment Alloy made under the storage folder, and the save backups.
    public static func movingFolders(prefixes: [WinePrefix], storage: URL) -> [URL] {
        let root = storage.standardizedFileURL.path + "/"
        var folders = prefixes.map { $0.path.standardizedFileURL }.filter { $0.path.hasPrefix(root) }
        let backups = SaveBackups.root(storage: storage)
        if FileManager.default.fileExists(atPath: backups.path) { folders.append(backups.standardizedFileURL) }
        return folders
    }

    /// Bytes on disk in a folder, not following links.
    public static func size(of folder: URL, fileManager fm: FileManager = .default) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let walk = fm.enumerator(at: folder, includingPropertiesForKeys: keys, options: []) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walk {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)
        }
        return total
    }

    /// Why the environments can't go to `destination`, or nil. `needed` is the bytes that will move.
    public static func problem(moving prefixes: [WinePrefix], from storage: URL, to destination: URL, needed: Int64,
                               fileManager fm: FileManager = .default) -> Problem? {
        let dest = destination.standardizedFileURL.resolvingSymlinksInPath()
        let current = storage.standardizedFileURL.resolvingSymlinksInPath()
        if dest.path == current.path { return .same }
        if prefixes.contains(where: { dest.path == $0.path.resolvingSymlinksInPath().path
            || dest.path.hasPrefix($0.path.resolvingSymlinksInPath().path + "/") }) { return .insideAnEnvironment }
        if fm.fileExists(atPath: dest.appendingPathComponent("prefixes.json").path)
            || fm.fileExists(atPath: dest.appendingPathComponent("Prefixes").path) { return .alreadyUsed }
        do { try fm.createDirectory(at: dest, withIntermediateDirectories: true) } catch { return .notWritable }
        // A real link, as the copy will make: also proves the folder can be written to.
        let probe = dest.appendingPathComponent(".alloy-link-check-\(UUID().uuidString.prefix(8))")
        do {
            try fm.createSymbolicLink(atPath: probe.path, withDestinationPath: "/")
            try fm.removeItem(at: probe)
        } catch {
            try? fm.removeItem(at: probe)
            return fm.isWritableFile(atPath: dest.path) ? .noLinks : .notWritable
        }
        let values = try? dest.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey,
                                                        .volumeAvailableCapacityForImportantUsageKey,
                                                        .volumeAvailableCapacityKey, .volumeURLKey])
        if values?.volumeSupportsCaseSensitiveNames == true { return .caseSensitive }
        // Moving within one disk needs no room; to another one, room for everything plus a little to spare.
        let sameVolume = values?.volume != nil
            && (try? current.resourceValues(forKeys: [.volumeURLKey]))?.volume == values?.volume
        if !sameVolume {
            let free = values?.volumeAvailableCapacityForImportantUsage ?? Int64(values?.volumeAvailableCapacity ?? 0)
            let spare: Int64 = 1 << 30
            if free > 0, free < needed + spare { return .notEnoughSpace(needed: needed + spare, free: free) }
        }
        return nil
    }

    public struct Result: Sendable {
        public var prefixes: [WinePrefix]
        public var games: [Game]
        /// The originals, to remove once Alloy uses the copies.
        public var originals: [URL]
    }

    /// Copies the environments and save backups under `storage` to `destination`, writes its prefixes.json, and
    /// returns the environments and games with their new paths. Nothing at `storage` changes. On any error the
    /// partial copy is removed. `progress` gets the bytes copied so far.
    public static func copy(prefixes: [WinePrefix], games: [Game], from storage: URL, to destination: URL,
                            fileManager fm: FileManager = .default, isCancelled: () -> Bool = { false },
                            progress: (Int64) -> Void = { _ in }) throws -> Result {
        let root = storage.standardizedFileURL
        let dest = destination.standardizedFileURL
        let folders = movingFolders(prefixes: prefixes, storage: root)
        var made: [URL] = []
        var copied: Int64 = 0
        do {
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            for folder in folders {
                let relative = String(folder.path.dropFirst(root.path.count + 1))
                let target = dest.appendingPathComponent(relative, isDirectory: true)
                guard !fm.fileExists(atPath: target.path) else { throw Problem.alreadyUsed }
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                made.append(target)
                try copyTree(folder, to: target, fileManager: fm, isCancelled: isCancelled) { copied += $0; progress(copied) }
            }
            var moved = prefixes
            var map: [(old: String, new: URL)] = []
            for i in moved.indices {
                let old = moved[i].path.standardizedFileURL
                guard old.path.hasPrefix(root.path + "/") else { continue }
                let new = dest.appendingPathComponent(String(old.path.dropFirst(root.path.count + 1)), isDirectory: true)
                map.append((old.path, new))
                moved[i].path = new
            }
            // Games installed inside an environment (Steam's and Epic's games, apps) move with it.
            let movedGames = games.map { game -> Game in
                var g = game
                let folder = game.folder.standardizedFileURL.path
                if let m = map.first(where: { folder == $0.old || folder.hasPrefix($0.old + "/") }) {
                    g.folder = URL(fileURLWithPath: m.new.path + folder.dropFirst(m.old.count), isDirectory: true)
                }
                return g
            }
            try JSONFileStore<[WinePrefix]>(fileURL: dest.appendingPathComponent("prefixes.json")).save(moved)
            return Result(prefixes: moved, games: movedGames, originals: folders)
        } catch {
            for url in made { try? fm.removeItem(at: url) }
            if made.isEmpty == false || fm.fileExists(atPath: dest.appendingPathComponent("prefixes.json").path) {
                try? fm.removeItem(at: dest.appendingPathComponent("prefixes.json"))
                try? fm.removeItem(at: dest.appendingPathComponent("Prefixes"))
            }
            throw error
        }
    }

    /// Copies a folder: folders made, files copied (cloned on the same APFS disk), links recreated as links.
    static func copyTree(_ source: URL, to target: URL, fileManager fm: FileManager, isCancelled: () -> Bool,
                         copied: (Int64) -> Void) throws {
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        let base = source.standardizedFileURL.path
        guard let walk = fm.enumerator(atPath: base) else { return }
        while let relative = walk.nextObject() as? String {
            if isCancelled() { throw CocoaError(.userCancelled) }
            let from = base + "/" + relative
            let to = target.path + "/" + relative
            let attributes = try fm.attributesOfItem(atPath: from)
            switch attributes[.type] as? FileAttributeType {
            case .typeSymbolicLink?:
                // The walk lists a link without going into it (the home folder, the whole disk).
                try fm.createSymbolicLink(atPath: to, withDestinationPath: try fm.destinationOfSymbolicLink(atPath: from))
            case .typeDirectory?:
                try fm.createDirectory(atPath: to, withIntermediateDirectories: false)
            case .typeRegular?:
                try fm.copyItem(atPath: from, toPath: to)
                copied((attributes[.size] as? NSNumber)?.int64Value ?? 0)
            default:
                continue // sockets, pipes: nothing a game keeps
            }
        }
    }

    /// Removes the originals after Alloy has switched to the copies, and leaves a note where they were.
    public static func removeOriginals(_ result: Result, storage: URL, fileManager fm: FileManager = .default) {
        for url in result.originals { try? fm.removeItem(at: url) }
        let json = storage.appendingPathComponent("prefixes.json")
        if fm.fileExists(atPath: json.path) {
            try? fm.removeItem(at: storage.appendingPathComponent("prefixes.json.before-move"))
            try? fm.moveItem(at: json, to: storage.appendingPathComponent("prefixes.json.before-move"))
        }
    }

    /// The disk name when the storage folder is on a disk that isn't connected, so Alloy can say so.
    public static func missingDisk(for storage: URL, fileManager fm: FileManager = .default) -> String? {
        let real = GameRelocation.linkTarget(of: storage, fileManager: fm) ?? storage
        let parts = real.standardizedFileURL.pathComponents
        guard parts.count > 2, parts[1] == "Volumes", !fm.fileExists(atPath: "/Volumes/\(parts[2])") else { return nil }
        return parts[2]
    }
}
