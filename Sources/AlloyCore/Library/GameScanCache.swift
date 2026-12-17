import Foundation

/// Remembers what scanning each game's files found (`GameTraits`), so a game is scanned once per version of its
/// program instead of each time its page opens or it starts. A scan reads every DLL beside the program and can take
/// a second or more on a large game. An entry is used only while the program's size, date and path are unchanged,
/// and the DLLs and programs beside it are the same files (`fingerprint`).
public final class GameScanCache: @unchecked Sendable {
    /// Raised whenever scanning finds something new (a new kind in `DLSSUsage`, say), so older results are redone.
    static let version = 7  // 3: DLSSUsage.streamline. 4: store games read from their own program; DirectX 12-only programs. 5: Vulkan-only programs (PEImports). 6: Unreal behind a launcher at the top (Marvel Rivals). 7: Unity; helper DLLs no longer counted as the game's DirectX; known Vulkan games

    struct Entry: Codable { var fingerprint: String; var traits: GameTraits }
    struct File: Codable { var version: Int; var entries: [UUID: Entry] }

    public let url: URL
    private let lock = NSLock()
    private var entries: [UUID: Entry]

    public init(url: URL) {
        self.url = url
        let file = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(File.self, from: $0) }
        entries = file?.version == GameScanCache.version ? file?.entries ?? [:] : [:]
    }

    /// The saved result, if the game's program is unchanged since it was scanned.
    public func saved(for game: Game) -> GameTraits? {
        guard let fingerprint = Self.fingerprint(of: game) else { return nil }
        return lock.withLock { entries[game.id].flatMap { $0.fingerprint == fingerprint ? $0.traits : nil } }
    }

    /// The saved result, or a fresh scan (saved for next time). Reads files, so call it off the main thread.
    public func traits(for game: Game, fileManager: FileManager = .default) -> GameTraits {
        if let saved = saved(for: game) { return saved }
        let traits = GameTraits.inspect(game, fileManager: fileManager)
        if let fingerprint = Self.fingerprint(of: game, fileManager: fileManager) {
            lock.withLock { entries[game.id] = Entry(fingerprint: fingerprint, traits: traits) }
            save()
        }
        return traits
    }

    /// What a saved scan was made from: the program (path, size, date) and the DLLs and programs beside it (name, size,
    /// date). The scan reads those DLLs too: a game update that replaced only them (a DLSS library added, the renderer
    /// DLL changed) used to leave the old result in place until the program itself changed. One folder listing.
    static func fingerprint(of game: Game, fileManager: FileManager = .default) -> String? {
        guard let program = ExecutableValidator.fingerprint(of: game.executableURL, fileManager: fileManager) else { return nil }
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let beside = ((try? fileManager.contentsOfDirectory(at: game.executableURL.deletingLastPathComponent(),
                                                            includingPropertiesForKeys: keys)) ?? [])
            .filter { ["dll", "exe"].contains($0.pathExtension.lowercased()) }
            .map { url -> String in
                let values = try? url.resourceValues(forKeys: Set(keys))
                return "\(url.lastPathComponent.lowercased())|\(values?.fileSize ?? 0)|\(Int(values?.contentModificationDate?.timeIntervalSince1970 ?? 0))"
            }
            .sorted()
        // FNV-1a over the list: the same on every start (Swift's own hashes change per process).
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in beside.joined(separator: "\n").utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return "\(program)|\(beside.count)|\(String(hash, radix: 16))"
    }

    /// For a library entry, which may start its game through a store: the store app's files say nothing about the
    /// game, so its own program is read instead (`StoreGameProgram`). Nil for a store app itself, or a store game whose
    /// program the store's files don't name yet. Reads files, so call it off the main thread.
    public func traits(forEntry game: Game, in prefix: WinePrefix?, fileManager: FileManager = .default) -> GameTraits? {
        guard let target = Self.scanned(game, in: prefix, fileManager: fileManager) else { return nil }
        return traits(for: target, fileManager: fileManager)
    }

    /// What is read to learn how a library entry renders: the entry, or for a store game its program.
    public static func scanned(_ game: Game, in prefix: WinePrefix?, fileManager: FileManager = .default) -> Game? {
        guard GameStore.store(for: game) != nil else { return game }
        guard let prefix else { return nil }
        return StoreGameProgram.game(for: game, in: prefix, fileManager: fileManager)
    }

    public func forget(_ gameID: UUID) {
        guard lock.withLock({ entries.removeValue(forKey: gameID) }) != nil else { return }
        save()
    }

    private func save() {
        let file = lock.withLock { File(version: GameScanCache.version, entries: entries) }
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
