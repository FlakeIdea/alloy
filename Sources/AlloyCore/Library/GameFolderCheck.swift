import Foundation

/// Which games' folders are still on disk. It looks at every game's folder, and a folder on an external drive, in
/// Downloads or on the Desktop can make macOS ask the person a question first, which holds the look until it is
/// answered: so this runs off the main thread, and the app's window never waits for it.
public enum GameFolderCheck {
    public struct Result: Equatable, Sendable {
        /// The disk the environments are kept on isn't connected: its name.
        public var missingDisk: String?
        /// Games whose folder is gone (deleted or moved). A folder on a disk that isn't plugged in doesn't count.
        public var gone: Set<UUID> = []
        /// Games whose folder is there.
        public var present: Set<UUID> = []

        public init(missingDisk: String? = nil, gone: Set<UUID> = [], present: Set<UUID> = []) {
            self.missingDisk = missingDisk
            self.gone = gone
            self.present = present
        }
    }

    public static func run(games: [Game], environmentStorage: URL, fileManager fm: FileManager = .default) -> Result {
        var result = Result(missingDisk: EnvironmentStorage.missingDisk(for: environmentStorage, fileManager: fm))
        for game in games {
            if fm.fileExists(atPath: game.folder.path) {
                result.present.insert(game.id)
                continue
            }
            // A folder that is a link (the game was moved to another drive): where the link leads.
            let folder = GameRelocation.linkTarget(of: game.folder, fileManager: fm) ?? game.folder
            let parts = folder.standardizedFileURL.pathComponents
            if parts.count > 2, parts[1] == "Volumes", !fm.fileExists(atPath: "/Volumes/\(parts[2])") { continue }
            result.gone.insert(game.id)
        }
        return result
    }
}
