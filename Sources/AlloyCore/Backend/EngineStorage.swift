import Foundation

/// Keeping Alloy's game engines on another drive. The engines folder stays where it always was (`Runtimes` in
/// Alloy's own folder) and becomes a link to the folder on the other drive, so every path Alloy and its
/// environments know stays the same, and unplugging the drive is seen as a link that leads nowhere.
public enum EngineStorage {
    public enum Problem: Error, Equatable, LocalizedError {
        case same
        case notWritable
        case alreadyThere
        case insideTheEngines
        case notEnoughSpace(needed: Int64, free: Int64)
        case driveMissing(String)

        public var errorDescription: String? {
            switch self {
            case .same: return "Alloy's game engine is already there."
            case .notWritable: return "Alloy can't write to that folder."
            case .alreadyThere: return "That folder already has an “Alloy Engine” folder with something in it. Choose another folder, or move that one away first."
            case .insideTheEngines: return "That folder is inside Alloy's engine folder. Choose a folder outside it."
            case let .notEnoughSpace(needed, free):
                let f = ByteCountFormatter(); f.countStyle = .file
                return "The engine needs \(f.string(fromByteCount: needed)) and that drive has \(f.string(fromByteCount: free)) free."
            case .driveMissing(let name): return "The drive “\(name)”, where Alloy's game engine is kept, isn't connected."
            }
        }
    }

    /// The folder the engines go into: "Alloy Engine" inside the one chosen, unless it is already called that.
    public static func destination(for chosen: URL) -> URL {
        let url = chosen.standardizedFileURL
        return url.lastPathComponent == "Alloy Engine" ? url : url.appendingPathComponent("Alloy Engine", isDirectory: true)
    }

    /// Where the engines really are when they were moved; nil when they are in Alloy's own folder.
    public static func movedTo(_ runtimes: URL, fileManager fm: FileManager = .default) -> URL? {
        GameRelocation.linkTarget(of: runtimes, fileManager: fm)
    }

    /// The drive's name when the engines were moved to a drive that isn't connected now.
    public static func missingDisk(_ runtimes: URL, fileManager fm: FileManager = .default) -> String? {
        guard let target = movedTo(runtimes, fileManager: fm), !fm.fileExists(atPath: target.path) else { return nil }
        let parts = target.standardizedFileURL.pathComponents
        return parts.count > 2 && parts[1] == "Volumes" ? parts[2] : target.lastPathComponent
    }

    /// The folders in the engines folder, each under the engines folder's own path. Listed by name: when the engines
    /// folder is a link to another drive, listing it as a URL gives nothing (or the other drive's paths), and
    /// Alloy would not know its own engines.
    public static func folders(in runtimes: URL, fileManager fm: FileManager = .default) -> [URL] {
        ((try? fm.contentsOfDirectory(atPath: runtimes.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
            .map { runtimes.appendingPathComponent($0, isDirectory: true) }
    }

    /// Bytes that would move.
    public static func size(_ runtimes: URL, fileManager fm: FileManager = .default) -> Int64 {
        let real = runtimes.resolvingSymlinksInPath()
        return fm.fileExists(atPath: real.path) ? EnvironmentStorage.size(of: real, fileManager: fm) : 0
    }

    /// Why the engines can't go to `destination`, or nil.
    public static func problem(moving runtimes: URL, to destination: URL, needed: Int64, fileManager fm: FileManager = .default) -> Problem? {
        if let missing = missingDisk(runtimes, fileManager: fm) { return .driveMissing(missing) }
        let current = runtimes.resolvingSymlinksInPath().standardizedFileURL.path
        let dest = destination.resolvingSymlinksInPath().standardizedFileURL.path
        if dest == current { return .same }
        if dest.hasPrefix(current + "/") { return .insideTheEngines }
        if let inside = try? fm.contentsOfDirectory(atPath: dest), inside.contains(where: { !$0.hasPrefix(".") }) { return .alreadyThere }
        // The nearest folder that exists is the one that has to take the new folders.
        var parent = destination
        while !fm.fileExists(atPath: parent.path), parent.path != "/" { parent = parent.deletingLastPathComponent() }
        guard fm.isWritableFile(atPath: parent.path) else { return .notWritable }
        let values = try? parent.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeURLKey])
        let sameVolume = values?.volume != nil
            && (try? URL(fileURLWithPath: current).resourceValues(forKeys: [.volumeURLKey]))?.volume == values?.volume
        if !sameVolume {
            let free = values?.volumeAvailableCapacityForImportantUsage ?? Int64(values?.volumeAvailableCapacity ?? 0)
            let spare: Int64 = 512 << 20
            if free > 0, free < needed + spare { return .notEnoughSpace(needed: needed + spare, free: free) }
        }
        return nil
    }

    /// Copies the engines to `destination`, then swaps Alloy's engines folder for a link to it and removes the
    /// originals. `home` is where the engines folder lives when nothing is moved (`runtimes` itself): moving to it
    /// puts the engines back and leaves no link. Nothing is changed until the whole copy is there.
    public static func move(_ runtimes: URL, to destination: URL, fileManager fm: FileManager = .default,
                            isCancelled: () -> Bool = { false }, copied: (Int64) -> Void = { _ in }) throws {
        let source = runtimes.resolvingSymlinksInPath()
        let wasLink = movedTo(runtimes, fileManager: fm) != nil
        let goingHome = destination.standardizedFileURL.path == runtimes.standardizedFileURL.path
        let hasEngines = fm.fileExists(atPath: source.path)

        if goingHome {
            guard wasLink else { throw Problem.same }
            let staging = runtimes.deletingLastPathComponent().appendingPathComponent("Runtimes.moving-\(UUID().uuidString.prefix(8))")
            do {
                var total: Int64 = 0
                try EnvironmentStorage.copyTree(source, to: staging, fileManager: fm, isCancelled: isCancelled) { total += $0; copied(total) }
            } catch { try? fm.removeItem(at: staging); throw error }
            try fm.removeItem(at: runtimes)                      // the link
            try fm.moveItem(at: staging, to: runtimes)
            try? fm.removeItem(at: source)
            return
        }

        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) } // empty: `problem` checked
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if hasEngines {
            do {
                var total: Int64 = 0
                try EnvironmentStorage.copyTree(source, to: destination, fileManager: fm, isCancelled: isCancelled) { total += $0; copied(total) }
            } catch { try? fm.removeItem(at: destination); throw error }
        } else {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        }
        // The swap: the old folder (or link) steps aside, the link takes its place, then the old files go.
        let aside = runtimes.deletingLastPathComponent().appendingPathComponent("Runtimes.before-move-\(UUID().uuidString.prefix(8))")
        let hadSomething = (try? fm.attributesOfItem(atPath: runtimes.path)) != nil
        if hadSomething { try fm.moveItem(at: runtimes, to: aside) }
        do {
            try fm.createDirectory(at: runtimes.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: runtimes, withDestinationURL: destination)
        } catch {
            if hadSomething { try? fm.moveItem(at: aside, to: runtimes) }
            try? fm.removeItem(at: destination)
            throw error
        }
        if hadSomething { try? fm.removeItem(at: aside) }       // a link, or the old engines folder
        if wasLink, hasEngines { try? fm.removeItem(at: source) } // the copy on the drive they left
    }
}
