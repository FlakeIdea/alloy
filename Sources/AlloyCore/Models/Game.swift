import Foundation

public struct Game: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Folder the user selected. Alloy never moves or deletes anything inside it.
    public var folder: URL
    /// Main executable, relative to `folder`.
    public var executableRelativePath: String
    public var prefixID: UUID?
    public var runtimeID: String?
    public var arguments: [String]
    public var environment: [String: String]
    public var graphics: GraphicsConfiguration
    public var artwork: URL?
    /// The person's own background (the wide art across the library and the game's page), kept in Alloy's folder
    /// (`CustomArtwork`). Nil: the art Alloy finds (Steam's, or online when that is on).
    public var heroArtwork: URL? = nil
    public var notes: String
    public var dateAdded: Date
    public var lastPlayed: Date?
    /// Fingerprint of the executable the user last confirmed. A changed file asks again.
    public var confirmedExecutableFingerprint: String?
    /// The person chose "Not now" on the frame-generation offer, so the game page doesn't offer it again.
    public var declinedFrameGeneration = false
    /// The game asked for DirectX 12 on a graphics path without it (`DirectX12Request`), so it needs D3DMetal.
    public var askedForDirectX12 = false
    /// Runs on Alloy Engine since the last good one that didn't start or that crashed (`AlloyEngineFailures`). At
    /// `AlloyEngineFailures.offerAt` Alloy offers D3DMetal, and stops suggesting Alloy Engine for the game.
    public var alloyEngineFailures = 0
    /// The person chose "Not Now" on the suggestion to move the game to Alloy Engine.
    public var declinedAlloyEngine = false
    /// A Windows app (an editor, a utility, a launcher for something else) rather than a game: opened, not played, and
    /// without game graphics modes or DLSS.
    public var isApp = false
    /// DLLs the person added to this game's environment; Wine loads them before its own.
    public var customDLLs: [CustomDLL] = []
    /// How far scrolling goes while the game holds the mouse, in percent (`ScrollSpeed`). 100 is one wheel step per
    /// wheel click, like Windows.
    public var scrollSpeedPercent = ScrollSpeed.standard
    /// A 32-bit game may use 4 GB of memory instead of 2 GB (`LargeAddressSpace`). On unless the person turns it off.
    public var largeAddressSpace = true
    /// Files a mod or an add-on put in the game's folder under a Windows file's name (`ModLoaderDLLs`) are loaded, as
    /// on Windows. Alloy turns this off for a game such a file stopped at start (`ModLoaderDLLs.stoppedTheStart`).
    public var loadsFolderModFiles = true
    /// DirectX 12 games are offered the Mac's ray tracing hardware where the graphics path has it (`RayTracing`).
    /// On unless the person turns it off.
    public var rayTracing = true
    /// DirectDraw for 32-bit 2D games: cnc-ddraw or Wine's own (`CncDDraw`).
    public var directDraw = DirectDrawMode.automatic
    /// A game store or launcher the person added themselves (`CustomStore`), shown with the other stores.
    public var isCustomStore = false
    /// The graphics path the game was on when the person agreed to try Alloy's engine again (`TestersThanks`), so its
    /// page can put it back with one click. Nil when no such try is under way.
    public var backendBeforeAlloyEngineTrial: GraphicsBackendKind?

    public init(id: UUID = UUID(),
                name: String,
                folder: URL,
                executableRelativePath: String,
                prefixID: UUID? = nil,
                runtimeID: String? = nil,
                arguments: [String] = [],
                environment: [String: String] = [:],
                graphics: GraphicsConfiguration = GraphicsConfiguration(),
                artwork: URL? = nil,
                notes: String = "",
                dateAdded: Date = Date()) {
        self.id = id
        self.name = name
        self.folder = folder
        self.executableRelativePath = executableRelativePath
        self.prefixID = prefixID
        self.runtimeID = runtimeID
        self.arguments = arguments
        self.environment = environment
        self.graphics = graphics
        self.artwork = artwork
        self.notes = notes
        self.dateAdded = dateAdded
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        folder = try c.decode(URL.self, forKey: .folder)
        executableRelativePath = try c.decode(String.self, forKey: .executableRelativePath)
        prefixID = try c.decodeIfPresent(UUID.self, forKey: .prefixID)
        runtimeID = try c.decodeIfPresent(String.self, forKey: .runtimeID)
        arguments = try c.decodeIfPresent([String].self, forKey: .arguments) ?? []
        environment = try c.decodeIfPresent([String: String].self, forKey: .environment) ?? [:]
        graphics = try c.decodeIfPresent(GraphicsConfiguration.self, forKey: .graphics) ?? GraphicsConfiguration()
        artwork = try c.decodeIfPresent(URL.self, forKey: .artwork)
        heroArtwork = try c.decodeIfPresent(URL.self, forKey: .heroArtwork)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        dateAdded = try c.decodeIfPresent(Date.self, forKey: .dateAdded) ?? Date()
        lastPlayed = try c.decodeIfPresent(Date.self, forKey: .lastPlayed)
        confirmedExecutableFingerprint = try c.decodeIfPresent(String.self, forKey: .confirmedExecutableFingerprint)
        declinedFrameGeneration = try c.decodeIfPresent(Bool.self, forKey: .declinedFrameGeneration) ?? false
        askedForDirectX12 = try c.decodeIfPresent(Bool.self, forKey: .askedForDirectX12) ?? false
        alloyEngineFailures = try c.decodeIfPresent(Int.self, forKey: .alloyEngineFailures) ?? 0
        declinedAlloyEngine = try c.decodeIfPresent(Bool.self, forKey: .declinedAlloyEngine) ?? false
        isApp = try c.decodeIfPresent(Bool.self, forKey: .isApp) ?? false
        customDLLs = try c.decodeIfPresent([CustomDLL].self, forKey: .customDLLs) ?? []
        scrollSpeedPercent = try c.decodeIfPresent(Int.self, forKey: .scrollSpeedPercent) ?? ScrollSpeed.standard
        largeAddressSpace = try c.decodeIfPresent(Bool.self, forKey: .largeAddressSpace) ?? true
        loadsFolderModFiles = try c.decodeIfPresent(Bool.self, forKey: .loadsFolderModFiles) ?? true
        rayTracing = try c.decodeIfPresent(Bool.self, forKey: .rayTracing) ?? true
        directDraw = try c.decodeIfPresent(DirectDrawMode.self, forKey: .directDraw) ?? .automatic
        isCustomStore = try c.decodeIfPresent(Bool.self, forKey: .isCustomStore) ?? false
        backendBeforeAlloyEngineTrial = try c.decodeIfPresent(GraphicsBackendKind.self, forKey: .backendBeforeAlloyEngineTrial)
    }

    public var executableURL: URL {
        folder.appendingPathComponent(executableRelativePath).standardizedFileURL
    }
}

extension GraphicsConfiguration {
    /// A draft of these settings, after the saved ones changed outside the editor that holds it: a field that wasn't
    /// edited (it still equals `base`, what the draft was taken from) follows `saved`; an edited one keeps the edit.
    public func following(_ saved: GraphicsConfiguration, from base: GraphicsConfiguration) -> GraphicsConfiguration {
        var out = saved
        func keep<Value: Equatable>(_ field: WritableKeyPath<GraphicsConfiguration, Value>) {
            if self[keyPath: field] != base[keyPath: field] { out[keyPath: field] = self[keyPath: field] }
        }
        keep(\.backend); keep(\.preset); keep(\.targetFPS); keep(\.metalHUD); keep(\.syncMode); keep(\.advertiseAVX)
        keep(\.frameRateCap); keep(\.shaderCachePath); keep(\.forceDX11); keep(\.dlss); keep(\.metalFXSpatialFactor)
        keep(\.frameQueue); keep(\.generatedFrames); keep(\.metalFXFrameGeneration); keep(\.generatedFramesLowDelay)
        keep(\.videoMemoryMB); keep(\.frameGenerator); keep(\.keepMemoryMB); keep(\.shaderModel)
        keep(\.fullResolution); keep(\.graphicsCard)
        return out
    }
}

extension Game {
    /// The game editor's draft, after the saved game changed outside the editor (the controls above it, Video memory
    /// or Frame Generation, save straight away). What the person edited and hasn't saved stays; everything else is
    /// the saved game. The editor used to be made anew on every such change, which threw away what was typed in it.
    public func following(_ saved: Game, from base: Game) -> Game {
        var out = saved
        func keep<Value: Equatable>(_ field: WritableKeyPath<Game, Value>) {
            if self[keyPath: field] != base[keyPath: field] { out[keyPath: field] = self[keyPath: field] }
        }
        // The fields the editor changes (`GameEditor.merged`).
        keep(\.name); keep(\.executableRelativePath); keep(\.prefixID); keep(\.runtimeID); keep(\.arguments)
        keep(\.environment); keep(\.largeAddressSpace); keep(\.loadsFolderModFiles); keep(\.directDraw); keep(\.artwork); keep(\.notes)
        out.graphics = graphics.following(saved.graphics, from: base.graphics)
        return out
    }
}

public enum ExecutableValidator {
    /// Checks that the executable exists, stays inside the game folder and is a runnable PE image.
    @discardableResult
    public static func validate(_ game: Game, fileManager: FileManager = .default) throws -> PEInfo {
        let exe = game.executableURL.resolvingSymlinksInPath()
        let folder = game.folder.standardizedFileURL.resolvingSymlinksInPath()
        let folderPath = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
        guard exe.path.hasPrefix(folderPath) else {
            throw AlloyError.executableOutsideGameFolder(path: game.executableRelativePath)
        }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: exe.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw AlloyError.executableNotFound(path: exe.path)
        }
        let info = try PEInspector.inspect(exe)
        guard !info.isDLL else { throw AlloyError.notAWindowsExecutable(path: exe.lastPathComponent) }
        guard info.machine.isSupportedByWineOnMac else {
            throw AlloyError.unsupportedExecutableArchitecture(info.machine.rawValue)
        }
        return info
    }

    /// Size + modification date + path. Cheap, and changes whenever the file is replaced.
    public static func fingerprint(of url: URL, fileManager: FileManager = .default) -> String? {
        guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber,
              let date = attrs[.modificationDate] as? Date else { return nil }
        return "\(url.path)|\(size.int64Value)|\(Int(date.timeIntervalSince1970))"
    }
}
