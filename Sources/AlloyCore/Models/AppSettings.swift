import Foundation

public struct AppSettings: Codable, Equatable, Sendable {
    public var defaultRuntimeID: String?
    public var libraryLocation: URL
    public var prefixStorageLocation: URL
    public var logLevel: LogLevel
    /// Extra Wine install roots (folders containing bin/wine) added by the user.
    public var customRuntimeRoots: [URL]
    /// Root of a user-supplied DXVK-macOS build (folder containing x64/ and x32/).
    public var dxvkLocation: URL?
    /// Install the Windows components a game needs (Visual C++, .NET) before its first start.
    public var autoInstallComponents: Bool
    /// Where to read components.json from instead of the address built into this release (for testing a release).
    public var componentsURLOverride: URL?
    /// The `Terms.version` the person accepted; nil until they do.
    public var acceptedTermsVersion: Int?
    /// ⌥⌘M shows or hides a running game's performance metrics (the Metal HUD, which every game then loads).
    public var metricsShortcut: Bool
    /// Look for a newer Alloy once a day (one request to flake.co.in that sends nothing about this Mac).
    public var checkForUpdates: Bool
    /// When the daily check finds a newer Alloy, download it in the background and put it in place when Alloy quits,
    /// so the next launch is the new version. Off: the update waits for Install and Restart.
    public var installUpdatesAutomatically: Bool
    /// While a game plays, Steam in its environment runs at background priority (`SteamBackground`).
    public var steamInBackground: Bool
    /// A game's shortcut in Applications shows Alloy's icon in the corner of its own. Off: the game's picture alone.
    public var shortcutBadge: Bool
    /// Games whose shortcut icon is set apart from `shortcutBadge` (by game id): a player keeps Alloy's icon on one
    /// game's shortcut and not on another's.
    public var shortcutBadgeByGame: [String: Bool] = [:]
    /// When a game that is given ray tracing hardware starts, Alloy's ray tracing tag shows over it for a few seconds.
    public var rayTracingOverlay: Bool
    /// With more than one display, the pointer stays on the game's display while a fullscreen game is in front
    /// (`MouseInFullscreen`).
    public var keepMouseInGame: Bool
    /// Copy each environment's game saves before Alloy changes it (`SaveBackups`). Nil until the person has been asked;
    /// backups are made meanwhile.
    public var backupSaves: Bool?
    /// After a game ends, ask whether it worked well (`GameFeedback`); answers are sent to Flake only when given.
    public var askHowGamesRan: Bool
    /// When the person answers that a game didn't run well, send that game's diagnostic report (`SupportReport`) to
    /// Flake with the answer, without asking again. Chosen during setup (on unless unticked) and in Settings.
    public var sendDiagnosticsWhenGamesRunBadly: Bool
    public static let autoDiagnosticsHelp = "When you answer that a game didn't run well, Alloy also sends that game's diagnostic report to Flake, so it can be fixed: your Mac's model, chip and macOS version, the game's settings, the engine, how it ran and the end of its log. Your home folder path and anything that looks like a password is removed. Flake may reply under Messages."
    /// Look up banners and box art for games without any on the Mac, on Steam's public store (`OnlineArtwork`):
    /// sends the game's name only.
    public var findArtworkOnline: Bool
    /// Once a day, add one to Flake's count of Macs using Alloy (`UsageCount`). Nothing that identifies the Mac or
    /// the person is sent or stored.
    public var countActiveUse: Bool
    /// Older game engines the person chose to keep when asked to remove them (their package ids).
    public var keptEngines: [String]
    /// Let Steam put its overlay (Shift-Tab) into games. Off by default: under Wine it hooks every frame and causes
    /// stutter, mostly in the first minutes of play.
    public var steamOverlay: Bool
    /// Reports sent to Flake carry everything that helps find a fault (`AdvancedDiagnostics`): the complete logs of
    /// the game's recent runs, its folder's file list, every setting, and what a checked test run reported. Off
    /// unless the person turns it on, in Settings, after reading what it sends.
    public var sendAdvancedDiagnostics: Bool
    /// The update whose testers have been thanked on this Mac (`TestersThanks.version`); nil until then.
    public var thankedForVersion: String?
    public var backsUpSaves: Bool { backupSaves ?? true }

    /// The components manifest: the override, else the address the release was built with (Info.plist).
    public var componentsURL: URL? {
        componentsURLOverride ?? (Bundle.main.object(forInfoDictionaryKey: "AlloyComponentsURL") as? String)
            .flatMap { $0.isEmpty ? nil : URL(string: $0) }
    }

    /// A test build ("Alloy Test", `ALLOY_TEST_BUILD=1 scripts/build-app.sh`): its own data folder, and no updates, so
    /// it never touches the regular Alloy's library or replaces itself with a release.
    public static let isTestBuild = Bundle.main.object(forInfoDictionaryKey: "AlloyTestBuild") as? Bool == true

    /// `ALLOY_DATA_DIR` points Alloy at another folder, for screenshots and testing with a demo library.
    public static let supportDirectory: URL = {
        if let custom = ProcessInfo.processInfo.environment["ALLOY_DATA_DIR"], custom.hasPrefix("/") {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(isTestBuild ? "Alloy Test" : "Alloy")
    }()

    public init(supportDirectory: URL = AppSettings.supportDirectory) {
        defaultRuntimeID = nil
        libraryLocation = supportDirectory.appendingPathComponent("library.json")
        prefixStorageLocation = supportDirectory
        logLevel = .standard
        customRuntimeRoots = []
        dxvkLocation = nil
        autoInstallComponents = true
        componentsURLOverride = nil
        acceptedTermsVersion = nil
        metricsShortcut = true
        checkForUpdates = true
        installUpdatesAutomatically = true
        steamInBackground = true
        shortcutBadge = true
        rayTracingOverlay = true
        keepMouseInGame = true
        backupSaves = nil
        askHowGamesRan = true
        sendDiagnosticsWhenGamesRunBadly = true
        findArtworkOnline = true
        countActiveUse = true
        keptEngines = []
        steamOverlay = false
        sendAdvancedDiagnostics = false
        thankedForVersion = nil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        defaultRuntimeID = try c.decodeIfPresent(String.self, forKey: .defaultRuntimeID)
        libraryLocation = try c.decodeIfPresent(URL.self, forKey: .libraryLocation) ?? d.libraryLocation
        prefixStorageLocation = try c.decodeIfPresent(URL.self, forKey: .prefixStorageLocation) ?? d.prefixStorageLocation
        logLevel = try c.decodeIfPresent(LogLevel.self, forKey: .logLevel) ?? .standard
        customRuntimeRoots = try c.decodeIfPresent([URL].self, forKey: .customRuntimeRoots) ?? []
        dxvkLocation = try c.decodeIfPresent(URL.self, forKey: .dxvkLocation)
        autoInstallComponents = try c.decodeIfPresent(Bool.self, forKey: .autoInstallComponents) ?? true
        componentsURLOverride = try c.decodeIfPresent(URL.self, forKey: .componentsURLOverride)
        acceptedTermsVersion = try c.decodeIfPresent(Int.self, forKey: .acceptedTermsVersion)
        metricsShortcut = try c.decodeIfPresent(Bool.self, forKey: .metricsShortcut) ?? true
        checkForUpdates = try c.decodeIfPresent(Bool.self, forKey: .checkForUpdates) ?? true
        installUpdatesAutomatically = try c.decodeIfPresent(Bool.self, forKey: .installUpdatesAutomatically) ?? true
        steamInBackground = try c.decodeIfPresent(Bool.self, forKey: .steamInBackground) ?? true
        shortcutBadge = try c.decodeIfPresent(Bool.self, forKey: .shortcutBadge) ?? true
        shortcutBadgeByGame = try c.decodeIfPresent([String: Bool].self, forKey: .shortcutBadgeByGame) ?? [:]
        rayTracingOverlay = try c.decodeIfPresent(Bool.self, forKey: .rayTracingOverlay) ?? true
        keepMouseInGame = try c.decodeIfPresent(Bool.self, forKey: .keepMouseInGame) ?? true
        backupSaves = try c.decodeIfPresent(Bool.self, forKey: .backupSaves)
        askHowGamesRan = try c.decodeIfPresent(Bool.self, forKey: .askHowGamesRan) ?? true
        sendDiagnosticsWhenGamesRunBadly = try c.decodeIfPresent(Bool.self, forKey: .sendDiagnosticsWhenGamesRunBadly) ?? true
        findArtworkOnline = try c.decodeIfPresent(Bool.self, forKey: .findArtworkOnline) ?? true
        countActiveUse = try c.decodeIfPresent(Bool.self, forKey: .countActiveUse) ?? true
        keptEngines = try c.decodeIfPresent([String].self, forKey: .keptEngines) ?? []
        steamOverlay = try c.decodeIfPresent(Bool.self, forKey: .steamOverlay) ?? false
        sendAdvancedDiagnostics = try c.decodeIfPresent(Bool.self, forKey: .sendAdvancedDiagnostics) ?? false
        thankedForVersion = try c.decodeIfPresent(String.self, forKey: .thankedForVersion)
    }
}

extension AppSettings {
    /// The Settings page's draft, after the settings changed somewhere else in the app (Setup, a message, a prompt
    /// at Play). `base` is what the page took its draft from. A field the person hasn't edited on the page follows
    /// the live value; one they edited keeps the edit. The page used to keep its first copy for the whole session:
    /// Save lit up by itself after any change elsewhere, and saving put the old values back.
    public func following(_ live: AppSettings, from base: AppSettings) -> AppSettings {
        var draft = self
        func follow<Value: Equatable>(_ field: WritableKeyPath<AppSettings, Value>) {
            if draft[keyPath: field] == base[keyPath: field] { draft[keyPath: field] = live[keyPath: field] }
        }
        // Every stored field (`ReviewFixes1217Tests.unEditedSettingsFollowTheLiveOnes` fails when one is missing).
        follow(\.defaultRuntimeID); follow(\.libraryLocation); follow(\.prefixStorageLocation); follow(\.logLevel)
        follow(\.customRuntimeRoots); follow(\.dxvkLocation); follow(\.autoInstallComponents)
        follow(\.componentsURLOverride); follow(\.acceptedTermsVersion); follow(\.metricsShortcut)
        follow(\.checkForUpdates); follow(\.installUpdatesAutomatically); follow(\.steamInBackground)
        follow(\.shortcutBadge); follow(\.shortcutBadgeByGame)
        follow(\.rayTracingOverlay); follow(\.keepMouseInGame); follow(\.backupSaves); follow(\.askHowGamesRan)
        follow(\.sendDiagnosticsWhenGamesRunBadly); follow(\.findArtworkOnline); follow(\.countActiveUse)
        follow(\.keptEngines); follow(\.steamOverlay); follow(\.sendAdvancedDiagnostics); follow(\.thankedForVersion)
        return draft
    }
}

/// Benchmark history per game, stored next to the library.
public final class BenchmarkStore {
    private let store: JSONFileStore<[UUID: [BenchmarkRun]]>
    public private(set) var runs: [UUID: [BenchmarkRun]]

    public init(fileURL: URL) {
        store = JSONFileStore(fileURL: fileURL)
        runs = store.load(default: [:])
    }

    public func add(_ run: BenchmarkRun, gameID: UUID) throws {
        runs[gameID, default: []].append(run)
        try store.save(runs)
    }

    public func remove(runID: UUID, gameID: UUID) throws {
        runs[gameID]?.removeAll { $0.id == runID }
        try store.save(runs)
    }
}
