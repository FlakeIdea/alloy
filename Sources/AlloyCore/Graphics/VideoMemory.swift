import Foundation

/// How much video memory a game is told the Mac has. A Mac's graphics memory is its ordinary memory, and games size
/// their texture pools from this figure: told too much, a large game fills the Mac's memory and stutters every time
/// it loads something new; told too little, it may show blurrier textures or refuse to start.
///
/// The person can leave it to Alloy (`automatic`, the default) or pick a size. Applies to DXMT on an engine with its
/// own Direct3D 12 (`RuntimeInfo.hasDXMTD3D12`), which reads `configKey`.
public enum VideoMemory {
    /// DXMT's option (megabytes), sent in DXMT_CONFIG.
    public static let configKey = "dxgi.videoMemoryMB"
    public static let title = "Video memory"

    /// Alloy's pick for a Mac with this much memory, in megabytes; more for a large game (`isLargeGame`). Only the
    /// 16 GB row is measured (Hogwarts Legacy: told 2 or 3 GB it kept unloading and reloading textures and stuttered
    /// after ten minutes of new areas; told 8 GB it used 7 and ran 34 minutes with no frame over 50 ms, with the
    /// Mac's memory full). The other rows follow the same proportions.
    public static func automaticMB(physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory,
                                   largeGame: Bool = false) -> Int {
        let gb = Int((physicalMemoryBytes + (1 << 29)) >> 30)   // 15.99 GB reads as 16
        switch gb {
        case ..<10: return largeGame ? 3072 : 2048       // 8 GB Macs
        case ..<20: return largeGame ? 8192 : 6144       // 16 and 18 GB
        case ..<28: return largeGame ? 12288 : 8192      // 24 GB
        case ..<40: return largeGame ? 16384 : 12288     // 32 and 36 GB
        default: return 16384                            // 48 GB and more
        }
    }

    /// A game whose files take this much is treated as a large one: big games are the ones that fill video memory.
    public static let largeGameBytes: Int64 = 50 << 30

    /// Whether the game in `folder` is a large one, by the room its files take. Stops counting once it knows, and
    /// remembers the answer while the app runs.
    public static func isLargeGame(folder: URL, fileManager: FileManager = .default) -> Bool {
        let key = folder.standardizedFileURL.path
        sizeLock.lock()
        let known = largeByFolder[key]
        sizeLock.unlock()
        if let known { return known }
        var total: Int64 = 0
        if let walker = fileManager.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isSymbolicLinkKey]) {
            for case let file as URL in walker {
                let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey])
                if values?.isSymbolicLink == true { walker.skipDescendants(); continue }
                total += Int64(values?.fileSize ?? 0)
                if total >= largeGameBytes { break }
            }
        }
        let large = total >= largeGameBytes
        sizeLock.lock()
        largeByFolder[key] = large
        sizeLock.unlock()
        return large
    }

    /// Whether `game` is a large one. A game that starts through Steam lives in Steam's folder with every other Steam
    /// game, so its size comes from Steam's own record of it; one that starts through another launcher's link is not
    /// measured (its files can't be told apart), and counts as an ordinary game.
    public static func isLargeGame(_ game: Game, fileManager: FileManager = .default) -> Bool {
        if game.isApp || game.isCustomStore { return false }
        if let link = game.arguments.first(where: { $0.contains("://") }) {
            guard link.hasPrefix("steam://rungameid/") else { return false }
            let id = link.dropFirst("steam://rungameid/".count).prefix { $0.isNumber }
            guard !id.isEmpty else { return false }
            let manifest = game.folder.appendingPathComponent("steamapps/appmanifest_\(id).acf")
            guard let text = try? String(contentsOf: manifest, encoding: .utf8),
                  let size = StoreLibraryScanner.vdfValues(text)["SizeOnDisk"].flatMap(Int64.init) else { return false }
            return size >= largeGameBytes
        }
        guard let folder = folderToMeasure(for: game) else { return false }
        return isLargeGame(folder: folder, fileManager: fileManager)
    }

    /// The folder whose files `isLargeGame(_:)` counts for this game, or nil when it answers without counting any.
    static func folderToMeasure(for game: Game) -> URL? {
        if game.isApp || game.isCustomStore || game.arguments.contains(where: { $0.contains("://") }) { return nil }
        // A launcher on its own (Steam, a store) is not a game.
        let executable = (game.executableRelativePath as NSString).lastPathComponent.lowercased()
        if GameStore.allCases.contains(where: { $0.executableNames.contains(executable) }) { return nil }
        return game.folder
    }

    /// Whether `isLargeGame(_:)` would have to go through the game's folder now: its files are counted for the
    /// answer and haven't been yet this session. Play asks this first and counts off the main thread, so a large
    /// folder (or a slow disk) doesn't hold the window still.
    public static func needsMeasuring(_ game: Game) -> Bool {
        guard let folder = folderToMeasure(for: game) else { return false }
        sizeLock.lock()
        defer { sizeLock.unlock() }
        return largeByFolder[folder.standardizedFileURL.path] == nil
    }

    private static let sizeLock = NSLock()
    nonisolated(unsafe) private static var largeByFolder: [String: Bool] = [:]

    /// The sizes offered on a Mac with this much memory: from 2 GB up to three quarters of the Mac's memory, however
    /// much that is (12 GB on a 16 GB Mac, 96 GB on a 128 GB one, 768 GB on a 1 TB one). The largest is always offered.
    public static func choicesMB(physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> [Int] {
        let gb = Int((physicalMemoryBytes + (1 << 29)) >> 30)
        let most = max(gb * 1024 * 3 / 4, 2048)
        var sizes = [2048, 3072, 4096, 6144, 8192, 10240, 11264, 12288]
        // Then 16, 24, 32, 48, 64, 96, ... for as far as the Mac goes.
        var step = 16384
        while step <= most {
            sizes.append(step)
            if step / 2 * 3 <= most { sizes.append(step / 2 * 3) }
            step *= 2
        }
        sizes = sizes.filter { $0 <= most }
        if sizes.last != most { sizes.append(most) }
        return sizes
    }

    /// Whether this size leaves the Mac short: more than half of its memory. The game's own memory, macOS and other
    /// apps need the rest, so the person is told to close other apps.
    public static func needsWarning(_ megabytes: Int, physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Bool {
        UInt64(megabytes) << 20 > (physicalMemoryBytes + (1 << 29)) / 2
    }

    public static func warning(_ megabytes: Int, physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> String {
        let mac = Int((physicalMemoryBytes + (1 << 29)) >> 30)
        return "\(displayName(megabytes)) is more than half of this Mac's \(mac) GB of memory, and video memory comes "
            + "out of that same memory. For the best experience, quit every other app and background program "
            + "before you play. If memory runs low, the game may stutter or close."
    }

    /// What the game is told: the person's pick if they made one, otherwise Alloy's.
    public static func effectiveMB(_ chosen: Int?, physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory,
                                   largeGame: Bool = false) -> Int {
        chosen ?? automaticMB(physicalMemoryBytes: physicalMemoryBytes, largeGame: largeGame)
    }

    /// The next size up from what the game has now, or nil when it already has the most this Mac offers.
    public static func nextStepMB(after chosen: Int?, physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory,
                                  largeGame: Bool = false) -> Int? {
        let now = effectiveMB(chosen, physicalMemoryBytes: physicalMemoryBytes, largeGame: largeGame)
        return choicesMB(physicalMemoryBytes: physicalMemoryBytes).first { $0 > now }
    }

    /// What accepting "Raise to X" sets: exactly the size the button named, or nil when the game was given that much
    /// or more in the meantime (on its page), so the prompt never raises further than it said and never lowers.
    public static func raiseTarget(promised: Int, chosen: Int?) -> Int? {
        if let chosen, chosen >= promised { return nil }
        return promised
    }

    public static func displayName(_ megabytes: Int) -> String {
        megabytes % 1024 == 0 ? "\(megabytes / 1024) GB" : String(format: "%.1f GB", Double(megabytes) / 1024)
    }

    public static func help(physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory, largeGame: Bool = false) -> String {
        let mac = Int((physicalMemoryBytes + (1 << 29)) >> 30)
        let normal = displayName(automaticMB(physicalMemoryBytes: physicalMemoryBytes))
        let large = displayName(automaticMB(physicalMemoryBytes: physicalMemoryBytes, largeGame: true))
        return "How much video memory the game is told your Mac has. Games decide from this how many textures to "
            + "keep loaded. Told too little, a big game keeps unloading and reloading them, which shows as blurry "
            + "textures and stutter. On a Mac, video memory and ordinary memory are the same memory, so told too "
            + "much, a game can fill the Mac's memory. Automatic picks \(normal) on this \(mac) GB Mac"
            + (large == normal ? "" : ", and \(large) for large games (50 GB or more on disk)")
            + (largeGame && large != normal ? "; this is a large game. " : ". ")
            + "Raise it if textures look blurry or the game stutters in new places; lower it if the Mac runs out "
            + "of memory. Takes effect the next time the game starts."
    }

    /// Whether a game's session log shows it stopped for lack of video memory. Games say this in their own words
    /// (Wine prints the text of a game's error box to the log), so this looks for the usual ones.
    public static func ranOutOfVideoMemory(log: String) -> Bool {
        let text = log.lowercased()
        return outOfMemoryPhrases.contains { text.contains($0) }
    }

    static let outOfMemoryPhrases = [
        "out of video memory", "out of vram", "not enough video memory", "insufficient video memory",
        "not enough vram", "insufficient vram", "ran out of video memory", "video memory has been exhausted",
        "out of gpu memory", "not enough gpu memory", "dxgi_error_out_of_memory", "d3derr_outofvideomemory",
        "does not meet the minimum video memory", "minimum vram",
    ]
}
