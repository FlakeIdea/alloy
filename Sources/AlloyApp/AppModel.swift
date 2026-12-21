import AppKit
import Foundation
import os
import UniformTypeIdentifiers
import AlloyCore

/// The simple app has three places: games, the one-click setup, and everything else under Advanced.
enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case library, setup, advanced, flake
    var id: String { rawValue }
    var title: String {
        switch self {
        case .library: return "Games"
        case .setup: return "Setup"
        case .advanced: return "Advanced"
        case .flake: return "Flake"
        }
    }
    var symbol: String {
        switch self {
        case .library: return "square.grid.2x2.fill"
        case .setup: return "arrow.down.circle.fill"
        case .advanced: return "slider.horizontal.3"
        case .flake: return ""
        }
    }
}

enum AdvancedTab: String, CaseIterable, Identifiable, Hashable {
    case environments, diagnostics, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .environments: return "Environments"
        case .diagnostics: return "Diagnostics"
        case .settings: return "Settings"
        }
    }
}

/// A launch waiting for the user to confirm the executable.
struct PendingLaunch: Identifiable {
    let id = UUID()
    let game: Game
    let command: LaunchCommand
    let info: PEInfo
    let runtime: WineRuntime
    let prefix: WinePrefix
}

/// The setup wizard's pages, in order.
enum WizardPage: Int, CaseIterable {
    case welcome, terms, location, install, done

    var title: String {
        switch self {
        case .welcome: "Welcome"
        case .terms: "Terms"
        case .location: "Location"
        case .install: "Install"
        case .done: "Ready"
        }
    }
}

enum AppSheet: Identifiable, Equatable {
    /// Terms of use, from Settings.
    case terms
    case guide
    /// Open-source licences of the engine and what Alloy downloads.
    case licences
    /// First launch starts at the welcome page; Setup and launches with something missing start at Install.
    /// Shown over the window rather than as a sheet (see `WizardOverlay`).
    case wizard(WizardPage)
    /// Install a game through Steam or Epic from its store link.
    case storeGame
    /// The question in front of "Send advanced diagnostics", opened from a box in a conversation with Flake.
    case advancedDiagnostics

    var isWizard: Bool { if case .wizard = self { true } else { false } }

    var id: String {
        switch self {
        case .terms: "terms"
        case .guide: "guide"
        case .licences: "licences"
        case .wizard(let page): "wizard-\(page.rawValue)"
        case .storeGame: "store-game"
        case .advancedDiagnostics: "advanced-diagnostics"
        }
    }
}

/// "Did the game work well?", asked along the bottom of the Games page after a game ends (`FeedbackBar`).
struct PendingFeedback: Identifiable, Equatable, Codable {
    var id = UUID()
    let gameID: UUID
    let gameName: String
    /// The engine and graphics path it ran on (`FeedbackPolicy.setup`).
    let setup: String
    /// Opens with the review box showing (for the development screenshots).
    var opensReview = false
    /// Asked after a DirectX 12 run on Alloy's engine, whose DirectX 12 is experimental: asked after every run, and
    /// "Something Was Wrong" also offers D3DMetal.
    var directX12: Bool? = nil
}

/// Play was pressed for a game set to another engine than its environment's (`EngineChange`): asked before anything
/// starts there.
struct EngineChangeChoice: Identifiable {
    let id = UUID()
    let game: Game
    let prefix: WinePrefix
    let runtime: WineRuntime
    let extraArguments: [String]
    let title: String
    let message: String
}

struct AlertItem: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// Play was pressed for Epic's launcher, or a game in its environment, and Epic's new launcher is installed there
/// (`EpicLauncherPreview`): asked whether to remove it before anything starts.
struct EpicPreviewChoice: Identifiable {
    let id = UUID()
    let game: Game
    let preview: URL
    let extraArguments: [String]
}

@MainActor
final class AppModel: ObservableObject {
    @Published var settings: AppSettings
    @Published private(set) var games: [Game] = []
    @Published private(set) var runtimes: [WineRuntime] = [] { didSet { engineCache.clear() } }
    /// False until the first engine scan has finished: until then an empty `runtimes` means "not looked yet", so
    /// nothing says an engine is needed.
    @Published private(set) var runtimesScanned = false
    @Published private(set) var prefixes: [WinePrefix] = []
    @Published var selection: SidebarItem? = .library
    @Published var advancedTab: AdvancedTab = .environments
    @Published var selectedGameID: UUID?
    @Published private(set) var states: [UUID: LaunchState] = [:]
    /// Store apps open in their environment that this run of Alloy didn't start (still open when Alloy was restarted,
    /// or started by something else): their processes. Shown as open, and Stop closes them. Before, a store that was
    /// open across an Alloy restart showed "Installed" and Open started it a second time (20 Dec).
    @Published private(set) var storesOpenOutside: [UUID: [pid_t]] = [:]
    /// Games' output, kept apart from the rest of the model: it changes several times a second while Steam or a game
    /// runs, and publishing it here redrew every page each time, which made scrolling stutter.
    let logStore = LogStore()
    var logs: [UUID: [LogLine]] { logStore.lines }
    @Published private(set) var findings: [UUID: [DiagnosticFinding]] = [:]
    @Published var pendingLaunch: PendingLaunch?
    @Published var alert: AlertItem?
    /// Epic's new launcher was found where Play would start Epic's launcher or one of its games (GitHub issue 4).
    @Published var epicPreviewChoice: EpicPreviewChoice?
    @Published var engineChangeChoice: EngineChangeChoice?
    /// Environments where "Start Anyway" was chosen: not asked again until Alloy is opened again.
    private var epicPreviewKept: Set<UUID> = []
    /// Moving environments to another folder (Settings › Locations): the plan to confirm, then the copy's progress.
    @Published var environmentMove: EnvironmentMoveState?
    @Published var engineMove: EngineMoveState?
    /// Games whose files are moving to another drive (the game's menu), by game.
    @Published var gameMoves: [UUID: GameMoveState] = [:]

    private let settingsStore: JSONFileStore<AppSettings>
    @Published var pendingFeedback: PendingFeedback?
    /// A short thank-you in place of the question after an answer is sent.
    @Published var feedbackThanked = false
    private let feedbackStore: JSONFileStore<FeedbackMemory>
    private var feedback: FeedbackMemory
    private var sendingFeedback = false
    private var library: GameLibrary
    private(set) var prefixManager: PrefixManager
    let launcher: GameLauncher
    private var sessions: [UUID: LaunchSession] = [:]
    private var refreshTimer: Timer?

    var logsDirectory: URL { AppSettings.supportDirectory.appendingPathComponent("Logs") }
    var runtimesDirectory: URL { AppSettings.supportDirectory.appendingPathComponent("Runtimes") }
    @Published var importingD3DMetal = false
    /// Progress text per game store while its app is being installed.
    @Published var storeInstallStatus: [GameStore: String] = [:]
    /// Games Steam or Epic is downloading, read from the stores' files every few seconds while a store app runs.
    @Published private(set) var storeDownloads: [StoreDownload] = []
    private var storePollTick = 0
    /// Whether this network lets each store's app sign in; nil until checked.
    @Published private(set) var storeConnectivity: [GameStore: StoreConnectivity.Status] = [:]
    @Published private(set) var checkingStores = false
    /// ⌥⌘M while a game runs, registered only then so it never takes the keys from other apps for long.
    private let metricsHotKey = MetricsHotKey()
    @Published var rosettaInstalled = Rosetta.isInstalled()
    /// The sheet over the main window: terms, graphics guide or setup wizard.
    @Published var sheet: AppSheet?
    /// What the setup wizard shows per step.
    @Published var setupStates: [SetupRunner.Step: SetupRunner.State] = [:]
    @Published private(set) var runningSetup = false
    @Published var installingRosetta = false
    /// Progress text per environment while Windows components (Visual C++, .NET) are being installed.
    @Published var componentStatus: [UUID: String] = [:]
    /// Games being prepared for their start (components installing); Play waits for them.
    @Published private(set) var preparing: Set<UUID> = []
    /// Low Power Mode or heat slowing the Mac, explained; checked every few seconds.
    @Published private(set) var macConditions: String? = MacConditions.current
    /// Box art found for each game, looked up once per game and artwork setting.
    var covers: [UUID: (key: String, images: CoverArt.Images)] = [:]

    func cover(for game: Game) -> CoverArt.Images {
        let key = "\(game.artwork?.path ?? "")|\(game.heroArtwork?.path ?? "")|\(game.arguments.joined(separator: " "))|\(game.prefixID?.uuidString ?? "")"
        if let cached = covers[game.id], cached.key == key { return cached.images }
        // A game's own picture is usually a file in its folder: not opened (here, on the main thread) until the first
        // look at the folders is back. Until then the game shows the art Alloy keeps itself, or its name.
        var shown = game
        if !gameFoldersRead, let art = shown.artwork,
           !CustomArtwork.isAlloysCopy(art, gameID: game.id, supportDirectory: AppSettings.supportDirectory) { shown.artwork = nil }
        var images = CoverArt.images(for: shown, prefix: prefix(game.prefixID))
        let online = OnlineArtwork.saved(for: game.id, supportDirectory: AppSettings.supportDirectory)
        images.portrait = images.portrait ?? online.portrait
        images.hero = images.hero ?? online.hero
        images.logo = images.logo ?? online.logo
        guard gameFoldersRead else { return images }
        covers[game.id] = (key, images)
        if images.hero == nil || images.portrait == nil { lookUpArtwork(for: game) }
        return images
    }
    /// What each opened game needs, from its files (scanned off the main thread).
    @Published var traits: [UUID: GameTraits] = [:] {
        didSet {
            // What a game's files hold decides which generator makes its added frames, and a store game's files are
            // read after its settings were saved: the saved choice then moves to the right generator.
            for (id, found) in traits where oldValue[id] != found { moveFrameGenerationToItsGenerator(gameID: id) }
        }
    }
    /// Each game's scan, kept until its program changes, so games aren't rescanned on every visit or start.
    let scans = GameScanCache(url: AppSettings.supportDirectory.appendingPathComponent("game-scans.json"))
    /// The first look at the games' folders at start is back: each game's saved scan, the games the stores have
    /// installed, the folders that are gone. It is read off the main thread (`readGameFoldersAtStart`), because macOS
    /// may put a question to the person before it lets an app into a folder (an external drive, Downloads), and the
    /// window must not wait for the answer. Until it is back, nothing in a game's folder is opened on the main thread.
    @Published private(set) var gameFoldersRead = false
    /// A look at the games' folders is under way (`checkMissingGames`), so a second one isn't started beside it.
    var checkingGameFolders = false
    /// Anti-cheat found in each game's folder, read with its traits.
    @Published var antiCheat: [UUID: [String]] = [:]

    /// A runtime with D3DMetal, the only DirectX 12 path on this Mac, is installed.
    var hasD3DMetal: Bool { runtimes.contains { backend.capabilities(of: $0).status(of: .d3dMetal).isUsable } }
    /// The newest D3DMetal the engines have, as Apple numbers it ("4.0b4"); nil when none has D3DMetal.
    var d3dMetalVersion: String? {
        runtimes.filter { backend.capabilities(of: $0).status(of: .d3dMetal).isUsable }.compactMap(\.d3dMetalVersion)
            .max { D3DMetalVersion.isOlder($0, than: $1) }
    }
    /// Apple's newer D3DMetal (`D3DMetalVersion.recommended`) is worth offering: none added yet, or an older one.
    var offersNewerD3DMetal: Bool {
        D3DMetalVersion.offersRecommended(over: hasD3DMetal ? (d3dMetalVersion ?? "") : nil,
                                          macOSMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }
    /// Downloadable game engines, once components.json has been read.
    @Published private(set) var manifest: ComponentManifest?
    @Published private(set) var manifestError: String?
    /// Download and unpack progress of the game engine, 0…1, with a status line.
    @Published private(set) var engineProgress: (fraction: Double, status: String)?
    /// Progress text while a game's setup program is running; nil when idle.
    @Published var setupInstallStatus: String?
    /// A dropped or chosen file waiting for the add-game or install-game sheet.
    @Published var pendingAdd: URL?
    /// The add sheet is for a Windows app rather than a game.
    @Published var addingApp = false
    @Published var pendingSetup: URL?
    /// The game whose remove window is open.
    @Published var pendingRemoval: Game?
    /// Versions confirmed by an install in this session; Wine writes its registry file up to 30 s later.
    @Published private(set) var visualCppInstalled: [UUID: String] = [:]
    /// Quiet questions shown along the bottom of the window (`NudgeBar`): an old engine to delete, an environment
    /// whose game is gone. The first is shown; answering or dismissing it shows the next.
    @Published var nudges: [Nudge] = []
    /// Questions put off with Not Now, kept under Messages from Alloy until they're answered (`messages.json`).
    @Published var messages: [Nudge] = []
    /// "Did the game work well?" questions that weren't answered, also under Messages from Alloy.
    @Published var waitingQuestions: [PendingFeedback] = []
    /// The Messages from Alloy popover is open.
    @Published var showingMessages = false
    /// The reply from Flake whose card under Messages was put off with Later (`ReplyFromFlakeCard`). A newer reply
    /// brings the card back.
    @Published var replyCardPutOff: Int?
    /// Conversations with Flake about diagnostic reports sent from this Mac (`support-conversations.json`).
    @Published var supportThreads: [SupportThread] = []
    /// The conversation open in Messages (`SupportThread.ref`), or nil for the list.
    @Published var openThread: String?
    /// When Alloy last asked flake.co.in for replies, so opening Messages doesn't ask again straight away.
    var lastReplyCheck: Date?
    /// Progress of a store the person is adding themselves.
    @Published var customStoreStatus: String?
    /// The Add Another Store sheet is open.
    @Published var addingCustomStore = false
    let componentCache = ComponentCache()
    let engineCache = EngineCache()
    /// Questions answered or dismissed this session, so they aren't asked again until Alloy opens next.
    var answeredNudges: Set<String> = []
    /// The warning that the engine is older than this Alloy has been shown since Alloy opened (`warnEngineIsBehind`).
    var warnedEngineBehindThisRun = false
    /// A game started from its shortcut with Alloy kept hidden (`startQuietly`), while that start is watched.
    var quietStart: QuietStart?
    var quietWatch: Task<Void, Never>?
    /// The game the library's banner is showing, whose art is also behind the window.
    @Published var bannerGameID: UUID?
    /// Games whose artwork is being looked up online.
    var fetchingArtwork: Set<UUID> = []
    /// Environments Alloy is setting up (`wineboot`) before a game starts in them.
    @Published var settingUp: Set<UUID> = []
    /// Environments whose setup was run a second time because the first left them unfinished.
    private var setUpRetried: Set<UUID> = []
    /// What happened to diagnostics sent from the Diagnostics page, per game.
    @Published var diagnosticsSent: [UUID: DiagnosticsSendState] = [:]
    /// A graphics path chosen before its engine was ready (D3DMetal being added): applied once it is.
    var pendingBackendSwitch: (gameID: UUID, kind: GraphicsBackendKind)?
    /// Starts in a row that didn't open, per game (`CrashStreak`).
    var failedStarts: [UUID: Int] = [:]
    /// The set of older engines whose sizes are being counted for "Delete the older game engine?" (its message id).
    var measuringOldEngines: String?
    /// The thank-you to people who tested the day-one engine (`TestersThanks`), over the window, once after the update.
    @Published var showingTestersThanks = false
    /// Games whose next start is a checked test run (`AdvancedDiagnostics`), asked for from Diagnostics.
    var checkedRuns: Set<UUID> = []

    init() {
        // Data saved under the app's former names (Metalgate, WildRun) moves to Alloy's folder, once.
        // Not in a test build: both work on the regular Alloy folder, which a test build leaves alone.
        if !AppSettings.isTestBuild {
            if ProcessInfo.processInfo.environment["ALLOY_DATA_DIR"] == nil { try? DataMigration.migrateIfNeeded() }
            DataMigration.renameEngines()
        }
        let support = AppSettings.supportDirectory
        settingsStore = JSONFileStore(fileURL: support.appendingPathComponent("settings.json"))
        let settings = settingsStore.load(default: AppSettings())
        self.settings = settings
        feedbackStore = JSONFileStore(fileURL: support.appendingPathComponent("game-feedback.json"))
        feedback = feedbackStore.load(default: FeedbackMemory())
        library = GameLibrary(fileURL: settings.libraryLocation)
        prefixManager = PrefixManager(storageRoot: settings.prefixStorageLocation)
        launcher = GameLauncher(logsDirectory: support.appendingPathComponent("Logs"))
        // Before anything below saves the settings: whether this Alloy was used before this update.
        let usedAlloyBefore = settings.acceptedTermsVersion != nil || !library.games.isEmpty
        games = library.games
        prefixes = prefixManager.allPrefixes
        repairStoreGameEnvironments()
        renameGamesNamedAfterAProgramFolder()
        loadMessages()
        // Before anything below changes the library (and so writes the file again).
        noteDamagedLibrary()
        loadSupportThreads()
        readStoreGameTraits()
        refreshRuntimes()
        // Each game's saved scan, the stores' installed games and the folders that are gone: read off the main thread.
        readGameFoldersAtStart()
        sendQueuedFeedback()
        if ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_DIR"] == nil {
            // The website's game engine list, each time Alloy opens: someone who updated Alloy is asked to install the
            // newer engine when they press Play (askToInstallNewerEngine), not only after opening Setup.
            if settings.checkForUpdates, settings.componentsURL != nil { loadManifest() }
            countUseIfDue()
            startCheckingForReplies()
            if (settings.acceptedTermsVersion ?? 0) < Terms.version {
                // People who installed with the .pkg agreed on its licence page. Someone updating from older terms
                // is still shown what changed in the app, however Alloy was updated.
                if !acceptedOlderTerms, (Terms.acceptedByInstaller() ?? 0) >= Terms.version {
                    self.settings.acceptedTermsVersion = Terms.version
                    saveSettings()
                } else {
                    // Updating from a version with older terms: straight to what changed, not the first-time welcome.
                    sheet = .wizard(acceptedOlderTerms ? .terms : .welcome)
                }
            }
            // After the terms, when they changed: the overlay waits behind the wizard.
            offerTestersThanksIfDue(usedAlloyBefore: usedAlloyBefore)
        }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pullSessionOutput() }
        }
        startRunawayGuard()
    }

    var termsAccepted: Bool { (settings.acceptedTermsVersion ?? 0) >= Terms.version }

    func acceptTerms() {
        settings.acceptedTermsVersion = Terms.version
        saveSettings()
    }

    // MARK: Setup wizard

    func setupRunner(installRosetta: Bool) -> SetupRunner {
        SetupRunner(backend: backend, runtimesDirectory: runtimesDirectory, downloads: componentDownloads,
                    componentsURL: settings.componentsURL, installRosetta: installRosetta)
    }

    func refreshSetupStates() {
        let runner = setupRunner(installRosetta: false)
        Task.detached {
            let states = runner.currentStates()
            await MainActor.run { if !self.runningSetup { self.setupStates = states } }
        }
    }

    /// Installs everything that is missing. The wizard's button says that this accepts Apple's licence for Rosetta 2.
    func installEverything() {
        guard !runningSetup, engineProgress == nil, !engineDriveIsMissing() else { return }
        runningSetup = true
        let runner = setupRunner(installRosetta: true)
        Task.detached {
            await runner.run { step, state in
                await MainActor.run {
                    self.setupStates[step] = state
                    switch (step, state) {
                    case (.engine, .working(let status, let fraction)): self.engineProgress = (fraction ?? 0, status)
                    case (.engine, _): self.engineProgress = nil
                    case (.rosetta, .working): self.installingRosetta = true
                    case (.rosetta, _): self.installingRosetta = false
                    default: break
                    }
                }
            }
            await MainActor.run {
                self.runningSetup = false
                self.engineProgress = nil
                self.installingRosetta = false
                self.rosettaInstalled = Rosetta.isInstalled()
                self.refreshRuntimes()
            }
        }
    }

    // MARK: Setup where the person is

    /// True while the question "install what games need?" is up. It is asked on the page the person is on (a game's
    /// page, the library, a sheet); nothing sends them to the Setup page.
    @Published var offeringSetup = false

    /// Rosetta 2 is still to install, which means agreeing to Apple's licence for it.
    var setupNeedsRosetta: Bool { !rosettaInstalled }

    /// Asks to install the game engine (and Rosetta 2 if missing) right here. Does nothing while it is installing.
    func offerSetupInPlace() {
        guard !runningSetup, !engineDriveIsMissing() else { return }
        if manifest == nil, settings.componentsURL != nil { loadManifest() }
        offeringSetup = true
    }

    /// What the question says: what is downloaded, how large, and Apple's licence when Rosetta 2 is part of it.
    var setupOfferMessage: String {
        let size = manifest?.runtimes.first.map { " (\(RuntimeInstaller.megabytes($0.downloadBytes)))" } ?? ""
        return "Alloy downloads its game engine\(size) and the Windows components games ask for, once. It installs in the background and shows its progress here."
            + (setupNeedsRosetta ? " Rosetta 2 is Apple software: installing it means you accept Apple's licence for it." : "")
    }

    /// The step Install Everything is on, for a progress line outside the wizard.
    var setupProgress: (status: String, fraction: Double?)? {
        guard runningSetup else { return nil }
        for step in SetupRunner.Step.allCases {
            if case .working(let status, let fraction) = setupStates[step] { return (status, fraction) }
        }
        return ("Getting ready…", nil)
    }

    /// Why the last Install Everything stopped, if it did.
    var setupFailure: String? {
        guard !runningSetup else { return nil }
        for step in SetupRunner.Step.allCases {
            if case .failed(let reason) = setupStates[step] { return reason }
        }
        return nil
    }

    /// Nothing to run a game with. When that is because setup isn't finished, offers to finish it on the spot;
    /// otherwise (a custom Wine folder that went away) explains.
    func offerEngine(orExplain title: String) {
        if setupStepsLeft > 0 || runningSetup { offerSetupInPlace() } else { alert = AlertItem(title: title, message: RuntimeInstallGuide.summary) }
    }

    func showAdvanced(_ tab: AdvancedTab) {
        advancedTab = tab
        selection = .advanced
    }

    // MARK: Lookups

    var backend: WineBackend {
        WineBackend(installRoots: WineBackend().installRoots + settings.customRuntimeRoots,
                    managedRuntimesDirectory: runtimesDirectory)
    }

    func game(_ id: UUID?) -> Game? { id.flatMap { id in games.first { $0.id == id } } }
    func prefix(_ id: UUID?) -> WinePrefix? { id.flatMap { id in prefixes.first { $0.id == id } } }
    var ownPrefixes: [WinePrefix] { prefixes }
    /// The runaway guard's loop (`AppModel+RunawayGuard`) and when it last told the person about each environment.
    var runawayGuardTask: Task<Void, Never>?
    var lastRunawayReport: [UUID: Date] = [:]
    /// Engines Alloy tried to give its kept D3DMetal this session (`addKeptD3DMetalToNewEngines`).
    var d3dMetalCompanionTried: Set<String> = []

    func runtime(for game: Game) -> WineRuntime? {
        let wanted = game.runtimeID ?? prefix(game.prefixID)?.runtimeID ?? settings.defaultRuntimeID
        return runtimes.first { $0.id == wanted } ?? runtimes.first
    }

    /// Runtime and graphics path for a new game. With an existing environment only its runtime is considered; without
    /// one, only the engine picked in Settings › Engine for new games, when one is (`GraphicsDefaults.enginesForNewGames`).
    /// `anyEngine` looks at every engine, for a player asking for faster graphics (Compatibility mode off).
    func graphicsDefault(for game: Game, existingPrefixID: UUID?, traits: GameTraits? = nil,
                         anyEngine: Bool = false) -> GraphicsDefaults.Choice {
        var candidates = anyEngine ? runtimes : newGameEngines(runtimes)
        if let id = existingPrefixID, let prefix = prefix(id) {
            candidates = runtimes.filter { $0.id == prefix.runtimeID }
        }
        let preferred = runtimes.first { $0.id == settings.defaultRuntimeID }
        let known = traits ?? scans.traits(forEntry: game, in: prefix(game.prefixID)) ?? GameTraits(usage: [], machine: .x64)
        let program = GameScanCache.scanned(game, in: prefix(game.prefixID))?.executableURL.lastPathComponent
            ?? game.executableURL.lastPathComponent
        return GraphicsDefaults.choose(traits: known, runtimes: candidates,
                                       preferredRuntime: existingPrefixID == nil ? preferred : candidates.first, backend: backend,
                                       program: program)
    }

    /// The engines a new environment may go on, out of `among`: the one picked in Settings, or all when that's Best.
    func newGameEngines(_ among: [WineRuntime]) -> [WineRuntime] {
        GraphicsDefaults.enginesForNewGames(among, defaultRuntimeID: settings.defaultRuntimeID)
    }

    /// A faster setup than the game has now: offered when it is not on DXMT or D3DMetal (or its runtime cannot
    /// run the one it is set to) and an installed runtime can.
    func recommendedUpgrade(for game: Game, traits: GameTraits) -> GraphicsDefaults.Choice? {
        // A store game can't move to another engine (see `switchBackend`), so only its own engine's paths are offered.
        let home = StoreGameHome.home(of: game, among: ownPrefixes)
        // An engine picked on the game's page is the player's choice: not undone by an offer on every visit, as Not
        // Now isn't (the page's Graphics backend list still offers other engines' paths).
        if home == nil, game.runtimeID != nil, game.runtimeID == prefix(game.prefixID)?.runtimeID { return nil }
        let choice = graphicsDefault(for: game, existingPrefixID: home?.id, traits: traits)
        guard [.dxmt, .d3dMetal].contains(choice.backend), choice.runtime != nil else { return nil }
        if let home, home.runtimeID != choice.runtime?.id { return nil }
        let current = game.graphics.backend
        // A DirectX 12-only game doesn't start on DXMT (DirectX 10 and 11 only), however fast that is for others.
        // (Not a game already on Alloy's own DirectX 12: that was chosen, by Alloy before 3.0.2 or by the player.)
        if GraphicsDefaults.needsD3DMetal(traits.usage), choice.backend == .d3dMetal, current != .d3dMetal,
           !runsDirectX12(game) { return choice }
        // A game that asked for DirectX 12 while it ran: the same, though its program also names DirectX 11.
        if game.askedForDirectX12, !runsDirectX12(game) {
            var dx12 = traits
            dx12.usage = [.d3d12]
            let forDX12 = graphicsDefault(for: game, existingPrefixID: home?.id, traits: dx12)
            if forDX12.backend == .d3dMetal, forDX12.runtime != nil, home.map({ $0.runtimeID == forDX12.runtime?.id }) ?? true {
                return forDX12
            }
        }
        // A game that ships DLSS Frame Generation, on a path without it: offered even when that path is fast.
        if choice.frameGeneration, !game.declinedFrameGeneration,
           !(capabilities(for: game)?.metalFXFrameGeneration.contains(current) == true && !game.graphics.forceDX11Applies) {
            return choice
        }
        // Without the frame-generation offer, a game already on a fast path is left alone, apart from D3DMetal games
        // that Alloy Engine runs (`alloyEngineSuggestion`).
        if choice.frameGeneration, [.dxmt, .d3dMetal].contains(current) { return nil }
        if [.dxmt, .d3dMetal].contains(current), capabilities(for: game)?.status(of: current).isUsable == true {
            return current == .d3dMetal ? alloyEngineSuggestion(for: game, traits: traits) : nil
        }
        // Not Alloy Engine for a game that failed on it or whose player said Not Now.
        if choice.backend == .dxmt, !mayOfferAlloyEngine(game) { return nil }
        return choice
    }

    /// Moves a game onto the recommended runtime and graphics path. An environment made with another runtime is
    /// left as it is (with its saves); the game gets a new one on the recommended runtime.
    func applyUpgrade(_ choice: GraphicsDefaults.Choice, to game: Game) {
        guard let runtime = choice.runtime else { return }
        if StoreGameHome.home(of: game, among: ownPrefixes) != nil {
            switchBackend(choice.backend, runtime: runtime, for: game)
            return
        }
        var g = game
        if prefix(g.prefixID)?.runtimeID != runtime.id {
            let short = choice.backend == .dxmt ? "Alloy Engine" : "D3DMetal"
            guard let p = createPrefix(name: "\(game.name) (\(short))", runtime: runtime) else { return }
            g.prefixID = p.id
            initializePrefix(p)
        }
        g.runtimeID = nil
        g.graphics.backend = choice.backend
        // Frame generation needs the game's DirectX 12 path.
        g.graphics.forceDX11 = choice.frameGeneration ? false : choice.forceDX11 || g.graphics.forceDX11
        g.graphics.dlss = choice.dlss || g.graphics.dlss
        g.graphics.advertiseAVX = true
        g.graphics.syncMode = .default
        save(g)
    }

    /// The Metal graphics paths (DXMT, D3DMetal) that a game's current engine doesn't include but another installed
    /// one does, with that engine. The game's editor lists them so they can be chosen without first knowing which
    /// engine holds which.
    /// The newest engine that passes: Alloy's own packages are listed newest first, engines found elsewhere before
    /// them and engines made on this Mac after them, in no order of age.
    func newestRuntime(where passes: (WineRuntime) -> Bool) -> WineRuntime? {
        let managed = runtimesDirectory.standardizedFileURL.path + "/"
        return runtimes.first { $0.root.standardizedFileURL.path.hasPrefix(managed) && EngineUpdate.marker(of: $0) != nil && passes($0) }
            ?? runtimes.last(where: passes)
    }

    func backendsInOtherRuntimes(for game: Game) -> [(kind: GraphicsBackendKind, runtime: WineRuntime)] {
        let here = capabilities(for: game)
        return [GraphicsBackendKind.dxmt, .d3dMetal].compactMap { kind in
            guard here?.status(of: kind).isUsable != true else { return nil }
            guard let runtime = newestRuntime(where: { self.backend.capabilities(of: $0).status(of: kind).isUsable }) else { return nil }
            return (kind, runtime)
        }
    }

    /// Moves a game onto a graphics path that lives in another engine. Environments belong to one engine, so the
    /// game gets its own environment on that engine (reused if this was done before); the current one stays on disk
    /// with its saves. Returns the game as saved.
    @discardableResult
    func switchBackend(_ kind: GraphicsBackendKind, runtime: WineRuntime, for game: Game) -> Game? {
        var g = game
        // A game that starts through a store stays in the store's environment, where its files and the store are.
        if let home = StoreGameHome.home(of: game, among: ownPrefixes), let store = GameStore.store(for: game) {
            guard home.runtimeID == runtime.id else {
                let canAdd = kind == .d3dMetal && home.runtimeID.flatMap { id in runtimes.first { $0.id == id } }
                    .map { D3DMetalCompanion.canHave($0, managedRuntimesDirectory: runtimesDirectory) } == true
                alert = AlertItem(title: "\(game.name) stays on \(store.displayName)'s engine",
                                  message: "\(game.name) starts through \(store.displayName), so it runs in \(store.displayName)'s environment, where the game and \(store.displayName) are installed. \(canAdd ? "Choose D3DMetal on the game's page: Alloy adds it to that engine from Apple's Game Porting Toolkit." : kind == .d3dMetal ? "D3DMetal can't be added to that engine. Install Alloy's game engine from Setup, which can take it." : "\(kind.displayName) isn't part of that engine.")")
                return nil
            }
            g.prefixID = home.id
            g.runtimeID = nil
            g.graphics.backend = kind
            g.graphics.syncMode = .default
            save(g)
            return g
        }
        if prefix(g.prefixID)?.runtimeID != runtime.id {
            let name = "\(game.name) (\(kind == .dxmt ? "Alloy Engine" : kind.displayName))"
            if let existing = ownPrefixes.first(where: { $0.name == name && $0.runtimeID == runtime.id }) {
                g.prefixID = existing.id
            } else {
                guard let p = createPrefix(name: name, runtime: runtime) else { return nil }
                g.prefixID = p.id
                initializePrefix(p)
            }
        }
        g.runtimeID = nil
        g.graphics.backend = kind
        g.graphics.syncMode = .default
        save(g)
        return g
    }

    /// The D3DMetal 4 path for a game that ships DLSS Frame Generation, when a runtime for it is installed.
    func frameGenerationChoice(for game: Game, traits: GameTraits) -> GraphicsDefaults.Choice? {
        let home = StoreGameHome.home(of: game, among: ownPrefixes)
        let choice = graphicsDefault(for: game, existingPrefixID: home?.id, traits: traits)
        return choice.frameGeneration && choice.runtime != nil ? choice : nil
    }

    func declineFrameGeneration(for game: Game) {
        var g = game
        g.declinedFrameGeneration = true
        save(g)
    }

    /// Whether any installed runtime runs DLSS Frame Generation (D3DMetal 4 with frame interpolation).
    var hasD3DMetalFrameGeneration: Bool {
        runtimes.contains { backend.capabilities(of: $0).metalFXFrameGeneration.contains(.d3dMetal) }
    }

    func capabilities(for game: Game) -> BackendCapabilities? {
        runtime(for: game).map { backend.capabilities(of: $0) }
    }

    /// The game gets the Mac's ray tracing hardware, so its cover and page carry the ray tracing tag.
    func offersRayTracing(_ game: Game) -> Bool {
        RayTracing.isOffered(to: game, capabilities: capabilities(for: game), traits: traits[game.id])
    }

    func state(of id: UUID) -> LaunchState {
        let state = states[id] ?? .idle
        if !state.isRunning, let pid = storesOpenOutside[id]?.first { return .running(pid: pid) }
        return state
    }

    /// Looks, off the main thread, for store apps open without a session of this Alloy (see `storesOpenOutside`).
    private func refreshStoresOpenOutside() {
        let candidates: [(id: UUID, prefix: URL, programs: Set<String>)] = games.compactMap { game in
            guard let store = GameStore.store(for: game), !StoreLibraryScanner.startsAGame(game),
                  sessions[game.id]?.state.isRunning != true, followed[game.id] == nil,
                  let prefix = prefix(game.prefixID) else { return nil }
            return (game.id, prefix.path, store.executableNames)
        }
        guard !candidates.isEmpty || !storesOpenOutside.isEmpty else { return }
        Task.detached(priority: .utility) {
            var found: [UUID: [pid_t]] = [:]
            for candidate in candidates {
                let pids = WindowsProcesses.list(in: candidate.prefix).filter { candidate.programs.contains($0.program) }.map(\.pid)
                if !pids.isEmpty { found[candidate.id] = pids }
            }
            let result = found
            await MainActor.run { [weak self] in
                guard let self, self.storesOpenOutside != result else { return }
                self.storesOpenOutside = result
            }
        }
    }

    // MARK: Runtimes & prefixes

    func refreshRuntimes() {
        let backend = self.backend
        Task.detached {
            let found = backend.discoverRuntimes()
            await MainActor.run {
                self.runtimes = found
                self.runtimesScanned = true
                self.runtimesChanged()
            }
        }
    }

    func refreshPrefixes() { prefixes = prefixManager.allPrefixes }

    // MARK: Engine updates

    /// The newer game engine this environment can move to, if one is installed.
    func engineUpdate(for prefix: WinePrefix) -> WineRuntime? {
        guard let current = runtimes.first(where: { $0.id == prefix.runtimeID }) else { return nil }
        // Reads each engine's package marker on disk, so it's worked out once per change to the engines.
        if let known = engineCache.newer[current.id] { return known }
        let newer = EngineUpdate.newer(than: current, among: runtimes, managedDirectory: runtimesDirectory)
        engineCache.newer[current.id] = .some(newer)
        return newer
    }

    /// Engine builds a newer installed build replaces.
    var replacedEngines: [WineRuntime] {
        if let known = engineCache.replaced { return known }
        let replaced = EngineUpdate.superseded(among: runtimes, managedDirectory: runtimesDirectory)
        engineCache.replaced = replaced
        return replaced
    }

    /// Something is running in this environment (a game, Steam, an installer).
    func isRunning(in prefix: WinePrefix) -> Bool {
        followed.keys.contains { game($0)?.prefixID == prefix.id } || sessions.values.contains { session in
            session.state.isRunning && session.command.environment["WINEPREFIX"].map {
                URL(fileURLWithPath: $0).standardizedFileURL == prefix.path.standardizedFileURL
            } == true
        }
    }

    /// Moves the environment, and every game in it, onto the newest game engine. Only which engine runs it changes:
    /// its files, saves and installed games stay as they are.
    func moveToNewestEngine(_ prefix: WinePrefix) {
        guard engineUpdate(for: prefix) != nil else { return }
        guard !isRunning(in: prefix) else {
            alert = AlertItem(title: "Close what's running in \(prefix.name) first",
                              message: "Quit the games and store apps running in this environment, then update its game engine.")
            return
        }
        withSaveBackup(of: prefix, reason: "Before moving to a newer game engine") { [weak self] in
            self?.moveToNewestEngineNow(prefix)
        }
    }

    private func moveToNewestEngineNow(_ prefix: WinePrefix) {
        guard let newest = engineUpdate(for: prefix) else { return }
        let old = prefix.runtimeID
        var p = prefix
        p.runtimeID = newest.id
        do { try prefixManager.update(p) } catch { report(error, title: "Could not update \(prefix.name)"); return }
        refreshPrefixes()
        for game in games where game.prefixID == prefix.id && game.runtimeID != nil && game.runtimeID == old {
            var g = game
            g.runtimeID = nil
            save(g)
        }
        if let runtime = runtimes.first(where: { $0.id == newest.id }) { updateWine(in: p, runtime: runtime) }
    }

    func createPrefix(name: String, runtime: WineRuntime?) -> WinePrefix? {
        do {
            let p = try prefixManager.createPrefix(name: name, runtimeID: runtime?.id)
            refreshPrefixes()
            return p
        } catch { report(error, title: "Could not create environment"); return nil }
    }

    /// Runs `wineboot --init`. Only the macOS Wine loader runs; no user-supplied Windows program.
    func initializePrefix(_ prefix: WinePrefix) { setUp(prefix, then: nil) }

    /// Waiting starts, per environment, for the set-up to finish.
    private var afterSetUp: [UUID: [@MainActor () -> Void]] = [:]

    /// Sets the environment up (`wineboot --init`) and runs `then` when it is done. Asked twice, it runs once.
    func setUp(_ prefix: WinePrefix, then: (@MainActor () -> Void)?) {
        if let then { afterSetUp[prefix.id, default: []].append(then) }
        guard !settingUp.contains(prefix.id) else { return }
        guard let runtime = runtimes.first(where: { $0.id == prefix.runtimeID }) ?? runtimes.first else {
            afterSetUp[prefix.id] = nil
            offerEngine(orExplain: "No Wine runtime"); return
        }
        do {
            let command = try backend.initializePrefixCommand(prefix: prefix, runtime: runtime)
            let session = try launcher.launch(gameID: prefix.id, gameName: "prefix-\(prefix.name)", command: command)
            settingUp.insert(prefix.id)
            track(session, id: prefix.id) { [weak self] _ in
                // Wine writes the environment's registry when its server closes, a few seconds after the setup
                // program itself is done. Asked at once, a good environment looks unfinished, so this waits for it.
                // One that still isn't there is set up a second time before anyone waiting is told.
                Task { @MainActor [weak self] in
                    for _ in 0..<80 where !prefix.isInitialized() { try? await Task.sleep(nanoseconds: 500_000_000) }
                    guard let self else { return }
                    self.settingUp.remove(prefix.id)
                    self.refreshPrefixes()
                    if !prefix.isInitialized(), self.setUpRetried.insert(prefix.id).inserted {
                        self.setUp(prefix, then: nil)
                        if self.settingUp.contains(prefix.id) { return }
                    }
                    self.setUpRetried.remove(prefix.id)
                    let waiting = self.afterSetUp.removeValue(forKey: prefix.id) ?? []
                    for next in waiting { next() }
                }
            }
        } catch {
            afterSetUp[prefix.id] = nil
            report(error, title: "Could not set up \(prefix.name)")
        }
    }

    /// Builds an Alloy-managed D3DMetal runtime from Apple's Game Porting Toolkit redistributable that the
    /// user downloaded and whose licence they accepted. The selected Wine build and the image are only read.
    /// `switching` is the game to put on D3DMetal once it is added. Without one (Setup's Add D3DMetal, a fix), a
    /// switch left waiting by an earlier try is dropped: adding D3DMetal for its own sake never moves a game.
    func importD3DMetal(for switching: (gameID: UUID, kind: GraphicsBackendKind)? = nil) {
        if switching != nil || !importingD3DMetal { pendingBackendSwitch = switching }
        importingD3DMetal = true
        Task.detached {
            let found = D3DMetalImporter.findOnThisMac()
            await MainActor.run {
                self.importingD3DMetal = false
                self.importD3DMetal(found: found)
            }
        }
    }

    /// Uses D3DMetal already on this Mac after the person confirms, else asks them to choose the toolkit.
    private func importD3DMetal(found: D3DMetalRedistributable?) {
        var redist = found
        if let found {
            let confirm = NSAlert()
            confirm.messageText = "Use D3DMetal \(D3DMetalVersion.display(found.version) ?? "") from Apple's Game Porting Toolkit?"
            confirm.informativeText = "Alloy found it at \(LogRedactor.redact(found.lib.path)). It's used under Apple's licence for the toolkit, which you accepted when you downloaded it. Alloy copies it into its own engine folder and leaves the original as it is."
            confirm.addButton(withTitle: "Use It")
            confirm.addButton(withTitle: "Choose Another…")
            confirm.addButton(withTitle: "Cancel")
            switch confirm.runModal() {
            case .alertFirstButtonReturn: break
            case .alertSecondButtonReturn: redist = nil
            // Cancel: the game that was waiting for D3DMetal stays as it is, also when D3DMetal is added later.
            default: pendingBackendSwitch = nil; return
            }
        }
        if redist == nil {
            guard let source = AppModel.chooseFolder(prompt: "Use This Toolkit") else { pendingBackendSwitch = nil; return }
            redist = D3DMetalImporter.locate(in: source)
        }
        guard let redist else {
            pendingBackendSwitch = nil
            alert = AlertItem(title: "D3DMetal not found",
                              message: "Download “\(D3DMetalVersion.recommendedDownloadName)” from Apple (developer.apple.com/download, free: Apple asks you to sign in with your Apple Account), open the disk image and click Add D3DMetal again. Alloy finds it by itself once it's mounted.")
            return
        }
        // Alloy's own engine gets D3DMetal beside it, so games keep their environment (and Steam and Epic games their
        // store's) when they switch to D3DMetal.
        let engines = enginesThatCanHaveD3DMetal()
        if !engines.isEmpty {
            addD3DMetal(redist, to: engines)
            return
        }
        guard let base = runtimes.first(where: D3DMetalImporter.isPlainManagedBuild)
                ?? runtimes.first(where: { $0.kind == .gamePortingToolkit && D3DMetalImporter.isLayerableBase($0) }) else {
            pendingBackendSwitch = nil
            alert = AlertItem(title: "No Game Porting Toolkit Wine build",
                              message: "D3DMetal needs a Wine build made from Apple's Game Porting Toolkit sources. Install one (for example Gcenx's game-porting-toolkit build), then try again.")
            return
        }
        importingD3DMetal = true
        let runtimesDirectory = self.runtimesDirectory
        Task.detached {
            do {
                try D3DMetalImporter.makeManagedRuntime(name: "D3DMetal \(redist.version ?? "")".trimmingCharacters(in: .whitespaces),
                                                        base: base, redist: redist, runtimesDirectory: runtimesDirectory)
                await MainActor.run { self.importingD3DMetal = false; self.refreshRuntimes() }
            } catch {
                await MainActor.run {
                    self.importingD3DMetal = false
                    self.pendingBackendSwitch = nil
                    self.report(error, title: "D3DMetal import failed")
                }
            }
        }
    }

    func trashPrefix(_ prefix: WinePrefix) {
        guard !isRunning(in: prefix), !settingUp.contains(prefix.id) else {
            alert = AlertItem(title: "Close what's running in \(prefix.name) first",
                              message: "Quit the games and store apps running in this environment, then move it to the Trash.")
            return
        }
        withSaveBackup(of: prefix, reason: "Before moving the environment to the Trash") { [weak self] in
            self?.trashPrefixNow(prefix)
        }
    }

    private func trashPrefixNow(_ prefix: WinePrefix) {
        do {
            try prefixManager.trashPrefix(id: prefix.id)
            for var g in games where g.prefixID == prefix.id { g.prefixID = nil; save(g) }
            refreshPrefixes()
        } catch { report(error, title: "Could not remove environment") }
    }

    func stopAll(in prefix: WinePrefix) {
        guard let runtime = runtimes.first(where: { $0.id == prefix.runtimeID }) ?? runtimes.first else { return }
        let command = backend.stopPrefixCommand(prefix: prefix, runtime: runtime)
        try? LaunchSession(command: command, logFile: nil).start()
    }

    func installDXVK(into prefix: WinePrefix) {
        guard let source = settings.dxvkLocation else {
            alert = AlertItem(title: "DXVK location not set",
                              message: "Download a DXVK-macOS build yourself and select its folder (containing x64/ and x32/) in Settings.")
            return
        }
        do { try prefixManager.installDXVK(from: source, into: prefix); refreshPrefixes() }
        catch { report(error, title: "DXVK install failed") }
    }

    func uninstallDXVK(from prefix: WinePrefix) {
        do { try prefixManager.uninstallDXVK(from: prefix); refreshPrefixes() }
        catch { report(error, title: "Could not restore original DLLs") }
    }

    // MARK: Save backups

    @Published private(set) var backingUpSaves: UUID?
    private var askedAboutBackups = false

    var saveBackupsRoot: URL { SaveBackups.root(storage: settings.prefixStorageLocation) }

    /// Copies the environment's saves (when the setting is on), then runs `then`. If the copy fails, asks whether to go
    /// ahead without it.
    func withSaveBackup(of prefix: WinePrefix, reason: String, then: @escaping @MainActor () -> Void) {
        guard settings.backsUpSaves else { then(); return }
        // Another backup still copying: this one waits its turn (it was skipped, and the environment went without one).
        guard backingUpSaves == nil else {
            Task { @MainActor [weak self] in
                while self?.backingUpSaves != nil { try? await Task.sleep(nanoseconds: 300_000_000) }
                self?.withSaveBackup(of: prefix, reason: reason, then: then)
            }
            return
        }
        backingUpSaves = prefix.id
        let storage = settings.prefixStorageLocation
        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<SaveBackups.Backup?, Error> in
                Result { try SaveBackups.backUp(prefix: prefix, reason: reason, storage: storage) }
            }.value
            guard let self else { return }
            self.backingUpSaves = nil
            if case .failure(let error) = result {
                let ask = NSAlert()
                ask.messageText = "Alloy couldn't back up the saves in \(prefix.name)"
                ask.informativeText = "\(LogRedactor.redact(error.localizedDescription))\n\nContinue without a backup?"
                ask.addButton(withTitle: "Cancel")
                ask.addButton(withTitle: "Continue Without Backup")
                guard ask.runModal() == .alertSecondButtonReturn else { return }
            }
            then()
        }
    }

    func saveBackups(for prefix: WinePrefix) -> [SaveBackups.Backup] {
        SaveBackups.list(prefixID: prefix.id, storage: settings.prefixStorageLocation)
    }

    func revealSaveBackups() {
        try? FileManager.default.createDirectory(at: saveBackupsRoot, withIntermediateDirectories: true)
        NSWorkspace.shared.open(saveBackupsRoot)
    }

    /// Puts a backup's files back into its environment after asking, and backs up the current saves first.
    func restoreSaves(_ backup: SaveBackups.Backup, into prefix: WinePrefix) {
        guard !isRunning(in: prefix) else {
            alert = AlertItem(title: "Close what's running in \(prefix.name) first",
                              message: "Quit the games and store apps running in this environment, then restore its saves.")
            return
        }
        let ask = NSAlert()
        ask.messageText = "Restore the saves from \(DateFormatter.localizedString(from: backup.manifest.date, dateStyle: .medium, timeStyle: .short))?"
        ask.informativeText = "Saves and settings in \(prefix.name) with the same names are replaced by the backup's (\(backup.manifest.files) files). Saves made since then that the backup doesn't have stay. Alloy backs up the current saves first."
        ask.addButton(withTitle: "Restore")
        ask.addButton(withTitle: "Cancel")
        guard ask.runModal() == .alertFirstButtonReturn else { return }
        let storage = settings.prefixStorageLocation
        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<Int, Error> in
                Result {
                    try SaveBackups.backUp(prefix: prefix, reason: "Before restoring an older backup", storage: storage)
                    return try SaveBackups.restore(backup, into: prefix)
                }
            }.value
            switch result {
            case .success(let count):
                self?.alert = AlertItem(title: "Saves restored", message: "\(count) files were put back into \(prefix.name).")
            case .failure(let error):
                self?.report(error, title: "Could not restore the saves")
            }
        }
    }

    /// Asked once: keep backing up saves before big changes, or not.
    func askAboutSaveBackupsIfNeeded() {
        guard settings.backupSaves == nil else { return }
        let ask = NSAlert()
        ask.messageText = "Back up game saves before big changes?"
        ask.informativeText = SaveBackups.settingHelp + "\n\nYou can change this later in Settings."
        ask.addButton(withTitle: "Keep Backups On")
        ask.addButton(withTitle: "Turn Off")
        settings.backupSaves = ask.runModal() == .alertFirstButtonReturn
        saveSettings()
    }

    // MARK: Game engine

    /// True when an installed runtime runs DirectX 10/11 games through Metal (DXMT).
    var hasGameEngine: Bool { runtimes.contains { backend.capabilities(of: $0).status(of: .dxmt).isUsable } }

    /// Steps Setup still needs before games run: Rosetta 2 and the game engine.
    var setupStepsLeft: Int { (rosettaInstalled ? 0 : 1) + (hasGameEngine || !runtimesScanned ? 0 : 1) }

    /// Runs Apple's Rosetta installer; SetupView asks the person to agree to Apple's licence first.
    func installRosetta() {
        guard !installingRosetta else { return }
        installingRosetta = true
        Task.detached {
            let failure: String?
            do { try Rosetta.install(); failure = nil } catch {
                failure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            await MainActor.run {
                self.installingRosetta = false
                self.rosettaInstalled = Rosetta.isInstalled()
                if let failure { self.alert = AlertItem(title: "Rosetta 2 was not installed", message: failure) }
            }
        }
    }

    var installedPackages: [String: RuntimeInstaller.Marker] { RuntimeInstaller.installedMarkers(in: runtimesDirectory) }

    /// A newer game engine to download, when one is already installed (Setup offers the first one in the list).
    var engineDownloadUpdate: RuntimePackage? {
        guard engineProgress == nil, hasGameEngine, let package = manifest?.runtimes.first,
              EngineUpdate.isUpdate(package, installed: Array(installedPackages.values)) else { return nil }
        return package
    }

    /// Reads the list of downloadable game engines from the address this release was built with.
    func loadManifest() {
        guard let url = settings.componentsURL else {
            manifestError = "This copy of Alloy was built without a download address for the game engine. Install it from a package file instead."
            return
        }
        manifestError = nil
        Task {
            do { manifest = try await RuntimeInstaller.fetchManifest(from: url); askForNewEngine(); warnEngineIsBehind() }
            catch { manifestError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        }
    }

    func installEngine(_ package: RuntimePackage) {
        guard engineProgress == nil, !runningSetup else { return }
        engineProgress = (0, "Starting the download…")
        let runtimesDirectory = self.runtimesDirectory
        let downloads = AppSettings.supportDirectory.appendingPathComponent("Downloads/runtimes")
        Task.detached {
            do {
                _ = try await RuntimeInstaller.install(package, into: runtimesDirectory, downloads: downloads) { fraction, status in
                    Task { @MainActor in self.engineProgress = (fraction, status) }
                }
                await MainActor.run { self.engineProgress = nil; self.refreshRuntimes() }
            } catch {
                await MainActor.run { self.engineProgress = nil; self.report(error, title: "The game engine was not installed") }
            }
        }
    }

    /// Installs a game engine package the user downloaded themselves (a .tar.xz from an Alloy release).
    func installEngine(fromArchive archive: URL) {
        guard engineProgress == nil else { return }
        engineProgress = (0.5, "Unpacking \(archive.lastPathComponent)…")
        let runtimesDirectory = self.runtimesDirectory
        Task.detached {
            do {
                _ = try RuntimeInstaller.unpack(archive: archive, into: runtimesDirectory)
                await MainActor.run { self.engineProgress = nil; self.refreshRuntimes() }
            } catch {
                await MainActor.run { self.engineProgress = nil; self.report(error, title: "The game engine was not installed") }
            }
        }
    }

    // MARK: Windows components

    var componentDownloads: URL { AppSettings.supportDirectory.appendingPathComponent("Downloads") }

    /// Installs the components into the environment one after another, showing progress on the environment.
    func install(_ components: [WindowsComponent], into prefix: WinePrefix) {
        guard let runtime = runtimes.first(where: { $0.id == prefix.runtimeID }) ?? runtimes.first else {
            offerEngine(orExplain: "No game engine"); return
        }
        guard componentStatus[prefix.id] == nil, !components.isEmpty else { return }
        componentStatus[prefix.id] = "Preparing…"
        let backend = self.backend, downloads = componentDownloads
        Task.detached {
            do {
                try await AppModel.installComponents(components, into: prefix, runtime: runtime, backend: backend, downloads: downloads) { status in
                    Task { @MainActor in self.componentStatus[prefix.id] = status }
                }
                await MainActor.run { self.finishedComponents(in: prefix) }
            } catch {
                await MainActor.run {
                    self.componentStatus[prefix.id] = nil
                    self.report(error, title: "Windows components were not installed")
                }
            }
        }
    }

    /// Microsoft's .NET Framework replaces Wine Mono for every program in the environment and is a large download,
    /// so the player says yes first.
    func confirmDotNetFramework(into prefix: WinePrefix) {
        guard let runtime = runtimes.first(where: { $0.id == prefix.runtimeID }) ?? runtimes.first else {
            offerEngine(orExplain: "No game engine"); return
        }
        guard componentStatus[prefix.id] == nil else { return }
        let ask = NSAlert()
        ask.messageText = "Install Microsoft .NET Framework 4.8 in \(prefix.name)?"
        ask.informativeText = "Alloy downloads it from Microsoft (about \(DotNetFramework.approximateMegabytes) MB) and installs it in place of Wine Mono, Wine's own .NET, for every program in this environment. It takes several minutes. Close the programs running in \(prefix.name) first."
        ask.addButton(withTitle: "Install")
        ask.addButton(withTitle: "Cancel")
        guard ask.runModal() == .alertFirstButtonReturn else { return }
        componentStatus[prefix.id] = "Preparing…"
        let backend = self.backend, downloads = componentDownloads.appendingPathComponent("dotnet-framework")
        Task.detached {
            do {
                try await DotNetFramework.install(into: prefix, runtime: runtime, backend: backend, downloads: downloads) { status in
                    Task { @MainActor in self.componentStatus[prefix.id] = status }
                }
                await MainActor.run { self.finishedComponents(in: prefix) }
            } catch {
                await MainActor.run {
                    self.componentStatus[prefix.id] = nil
                    self.report(error, title: "Microsoft .NET Framework was not installed")
                }
            }
        }
    }

    /// Games already asked about Microsoft's .NET Desktop Runtime since Alloy opened.
    private static var askedDotNetDesktop: Set<UUID> = []

    /// A game that stopped at once because it needs Microsoft's .NET Desktop Runtime is asked about it right away,
    /// once per game while Alloy is open, instead of leaving the install button on its page alone: players kept
    /// meeting Microsoft's "You must install .NET" window (ESCAPEAWAY!, 16 and 18 Dec). Nothing installs without Install.
    /// A setup program the player added as a game has run: the game it installed joins the library after a yes
    /// (`GameInstaller.gameInstalledBy`). Before, Play kept running the setup and the game never showed up (a player's report).
    /// Whether a library entry is a setup program (a player's report): its environment's programs are listed before it starts,
    /// so the game it installs can be offered afterwards.
    private func isSetupEntry(_ game: Game) -> Bool {
        !game.isApp && GameNaming.looksLikeInstaller(URL(fileURLWithPath: game.executableRelativePath).lastPathComponent)
    }

    func offerGameInstalledBySetup(_ setup: Game, ended state: LaunchState) {
        guard let before = programsBeforeSetup.removeValue(forKey: setup.id) else { return }
        if case .failed = state { return }
        guard isSetupEntry(setup), let prefix = prefix(setup.prefixID) else { return }
        let scans = scans
        Task.detached {
            guard let installed = GameInstaller.gameInstalledBy(setup: setup, prefix: prefix, programsBefore: before) else { return }
            let traits = scans.traits(for: installed)
            await MainActor.run { [weak self] in
                guard let self else { return }
                // Already in the library: added by hand, or the setup ran before.
                let folder = installed.folder.standardizedFileURL.path
                guard !self.games.contains(where: {
                    $0.folder.standardizedFileURL.path == folder
                        && $0.executableRelativePath.lowercased() == installed.executableRelativePath.lowercased()
                }) else { return }
                // Where the game is, as the player would see it in Windows: C:\Program Files\Umineko\Umineko.exe.
                let driveC = prefix.path.appendingPathComponent("drive_c").standardizedFileURL.path + "/"
                let program = installed.folder.appendingPathComponent(installed.executableRelativePath).standardizedFileURL.path
                let shown = program.hasPrefix(driveC)
                    ? "C:\\" + program.dropFirst(driveC.count).replacingOccurrences(of: "/", with: "\\") : installed.executableRelativePath
                let setupFile = URL(fileURLWithPath: setup.executableRelativePath).lastPathComponent
                let ask = NSAlert()
                ask.messageText = "Add \(installed.name) to your library?"
                ask.informativeText = "“\(setup.name)” runs a setup program (\(setupFile)), and it has installed the game in the same environment: \(shown). Playing “\(setup.name)” again would only run the setup again."
                ask.addButton(withTitle: "Add Game")
                ask.addButton(withTitle: "Not Now")
                guard ask.runModal() == .alertFirstButtonReturn else { return }
                var game = installed
                let choice = self.graphicsDefault(for: game, existingPrefixID: prefix.id, traits: traits)
                game.graphics.backend = choice.backend
                game.graphics.forceDX11 = choice.forceDX11
                game.graphics.dlss = choice.dlss
                game.notes += " Graphics default: \(choice.reason)"
                self.traits[game.id] = traits
                self.add(game)
                self.selection = .library
            }
        }
    }

    func offerDotNetDesktop(for game: Game, findings: [DiagnosticFinding]) {
        guard !Self.askedDotNetDesktop.contains(game.id), let prefix = prefix(game.prefixID),
              let finding = findings.first(where: { fixes(for: $0, game: game).contains(.installDotNetDesktop) }),
              let need = DotNetDesktopRuntime.need(subject: finding.subject) else { return }
        Self.askedDotNetDesktop.insert(game.id)
        DispatchQueue.main.async { [weak self] in self?.confirmDotNetDesktop(need, into: prefix, gameName: game.name) }
    }

    /// Microsoft's .NET Desktop Runtime for a program built on modern .NET, after the player's yes (`DotNetDesktopRuntime`).
    /// `gameName`: asked right after that game stopped for want of it, rather than from the game's page.
    func confirmDotNetDesktop(_ need: DotNetDesktopRuntime.Need, into prefix: WinePrefix, gameName: String? = nil) {
        guard let runtime = runtimes.first(where: { $0.id == prefix.runtimeID }) else { return }
        guard componentStatus[prefix.id] == nil else { return }
        let ask = NSAlert()
        ask.messageText = gameName.map { "\($0) needs Microsoft \(need.name)" } ?? "Install Microsoft \(need.name) in \(prefix.name)?"
        ask.informativeText = "Alloy downloads it from Microsoft (about \(DotNetDesktopRuntime.approximateMegabytes) MB) and installs it in this environment, beside the .NET that is already there. Microsoft’s licence for .NET applies. It takes a few minutes."
        ask.addButton(withTitle: "Install")
        ask.addButton(withTitle: "Cancel")
        guard ask.runModal() == .alertFirstButtonReturn else { return }
        componentStatus[prefix.id] = "Preparing…"
        let backend = self.backend, downloads = componentDownloads.appendingPathComponent("dotnet-desktop")
        Task.detached {
            do {
                try await DotNetDesktopRuntime.install(need, into: prefix, runtime: runtime, backend: backend, downloads: downloads) { status in
                    Task { @MainActor in self.componentStatus[prefix.id] = status }
                }
                await MainActor.run { self.finishedComponents(in: prefix) }
            } catch {
                await MainActor.run {
                    self.componentStatus[prefix.id] = nil
                    self.report(error, title: "Microsoft \(need.name) was not installed")
                }
            }
        }
    }

    nonisolated static func installComponents(_ components: [WindowsComponent], into prefix: WinePrefix, runtime: WineRuntime,
                                              backend: WineBackend, downloads: URL,
                                              progress: @escaping @Sendable (String) -> Void) async throws {
        for component in components where !component.isInstalled(in: prefix) {
            switch component {
            case .visualCpp:
                _ = try await VisualCppRuntime.install(into: prefix, runtime: runtime, backend: backend,
                                                       downloads: ComponentDownloads.folder(for: .visualCpp, in: downloads), progress: progress)
            case .dotNet:
                try await WineMono.install(into: prefix, runtime: runtime, backend: backend,
                                           downloads: ComponentDownloads.folder(for: .dotNet, in: downloads), progress: progress)
            }
        }
    }

    private func finishedComponents(in prefix: WinePrefix) {
        componentStatus[prefix.id] = nil
        if let version = VisualCppRuntime.installedVersion(.x64, in: prefix) { visualCppInstalled[prefix.id] = version }
        for game in games where game.prefixID == prefix.id {
            findings[game.id]?.removeAll { $0.kind == .missingRuntimeComponent }
        }
        objectWillChange.send()
    }

    // MARK: Simple graphics

    func setPlayMode(_ mode: PlayMode, for game: Game) {
        var g = game
        mode.apply(to: &g.graphics)
        save(g)
    }

    func setScrollSpeed(_ percent: Int, for game: Game) {
        guard ScrollSpeed.range.contains(percent), percent != game.scrollSpeedPercent else { return }
        var g = game
        g.scrollSpeedPercent = percent
        save(g)
    }

    /// DLSS → MetalFX: games that support DLSS get Apple MetalFX upscaling instead.
    func setMetalFXScaling(_ on: Bool, for game: Game) {
        var g = game
        g.graphics.dlss = on
        save(g)
    }

    /// Hardware ray tracing for DirectX 12 games, on graphics paths that have it (`BackendCapabilities.rayTracing`).
    func setRayTracing(_ on: Bool, for game: Game) {
        guard on != game.rayTracing else { return }
        var g = game
        g.rayTracing = on
        save(g)
    }

    /// Alloy Frame Generation, from the game's Graphics panel: Off, Smooth or Low delay. Which generator makes the
    /// frames follows from the game and its engine (`FrameGenerationChoice.usesGameData`), so the two are never both on.
    func setFrameGeneration(_ choice: FrameGenerationChoice, for game: Game) {
        var g = game
        choice.apply(to: &g.graphics, capabilities: capabilities(for: game), traits: traits[game.id])
        save(g)
    }

    /// Keeps a saved Frame Generation choice on the one generator the game's files call for
    /// (`FrameGenerationChoice.reconciled`), so Alloy's own generator never runs on top of the engine's.
    func moveFrameGenerationToItsGenerator(gameID: UUID) {
        guard let game = games.first(where: { $0.id == gameID }),
              let fixed = FrameGenerationChoice.reconciled(game.graphics, capabilities: capabilities(for: game),
                                                           traits: traits[gameID]) else { return }
        var g = game
        g.graphics = fixed
        save(g)
    }

    /// MetalFX upscaling of every frame by a whole factor (for games without DLSS or FSR 3); nil is off.
    func setSpatialUpscaling(_ factor: Double?, for game: Game) {
        var g = game
        g.graphics.metalFXSpatialFactor = factor
        save(g)
    }

    /// Compatibility mode is Wine's own Direct3D (OpenGL) in the same environment. Turning it off returns to the
    /// Metal path Alloy picks for the game, which may need a new environment on the game engine.
    func setCompatibilityMode(_ on: Bool, for game: Game) {
        if on {
            var g = game
            g.graphics.backend = .wined3dOpenGL
            g.graphics.metalFXSpatialFactor = nil
            save(g)
            return
        }
        let choice = graphicsDefault(for: game, existingPrefixID: nil, traits: traits[game.id], anyEngine: true)
        guard [.dxmt, .d3dMetal].contains(choice.backend), choice.runtime != nil else {
            alert = AlertItem(title: "No faster graphics for this game",
                              message: "The installed game engine has no Metal path for this game's DirectX version. \(choice.reason)")
            return
        }
        applyUpgrade(choice, to: game)
    }

    // MARK: Installing games from a setup program

    /// Makes an environment for the game on the game engine, runs the setup the user chose there and adds the game it
    /// installed. The user confirmed the setup in the app first.
    func installGame(from setup: URL, name: String) {
        let choice = GraphicsDefaults.choose(usage: [.d3d11], machine: .x64, runtimes: newGameEngines(runtimes),
                                             preferredRuntime: runtimes.first { $0.id == settings.defaultRuntimeID }, backend: backend)
        guard let runtime = choice.runtime else {
            offerEngine(orExplain: "No game engine"); return
        }
        guard setupInstallStatus == nil, let prefix = createPrefix(name: name, runtime: runtime) else { return }
        setupInstallStatus = "Preparing an environment for \(name)…"
        let backend = self.backend, launcher = self.launcher
        Task.detached {
            do {
                let initialize = try launcher.launch(gameID: prefix.id, gameName: "prefix-\(prefix.name)",
                                                     command: try backend.initializePrefixCommand(prefix: prefix, runtime: runtime))
                guard initialize.waitUntilExit(timeout: 600) == .exited(code: 0), prefix.waitUntilInitialized() else {
                    throw AlloyError.launchFailed("The environment for \(name) could not be set up.")
                }
                let before = GameInstaller.executables(in: prefix)
                await MainActor.run { self.refreshPrefixes(); self.setupInstallStatus = "Running \(setup.lastPathComponent). Follow its steps; keep the suggested install folder." }
                let session = try launcher.launch(gameID: UUID(), gameName: "setup-\(name)",
                                                  command: try GameInstaller.setupCommand(installer: setup, prefix: prefix, runtime: runtime, backend: backend))
                let state = await session.waitForExit()
                let added = GameInstaller.executables(in: prefix).subtracting(before)
                guard let installed = GameInstaller.installedGame(name: name, newExecutables: added, prefix: prefix) else {
                    throw AlloyError.launchFailed("The setup ended (\(state.summary.lowercased())) without installing a program Alloy can start. If it installed somewhere unusual, add the game with Add Game Folder and choose that folder inside the environment.")
                }
                let traits = self.scans.traits(for: installed)
                await MainActor.run {
                    var game = installed
                    let choice = self.graphicsDefault(for: game, existingPrefixID: prefix.id, traits: traits)
                    game.graphics.backend = choice.backend
                    game.graphics.forceDX11 = choice.forceDX11
                    game.graphics.dlss = choice.dlss
                    game.notes = "Installed from \(setup.lastPathComponent). Graphics default: \(choice.reason)"
                    self.setupInstallStatus = nil
                    self.traits[game.id] = traits
                    self.add(game)
                    self.selection = .library
                }
            } catch {
                await MainActor.run { self.setupInstallStatus = nil; self.report(error, title: "\(name) was not installed") }
            }
        }
    }

    /// Makes an environment, unpacks the app package the user chose and confirmed into it, and adds the program to
    /// the library (as a game or an app). Nothing from the package runs until the user starts it.
    func installPackage(from package: URL, info: AppPackage.Info, name: String, isApp: Bool) {
        let choice = GraphicsDefaults.choose(usage: [.d3d11], machine: info.architecture == "x86" ? .x86 : .x64, runtimes: newGameEngines(runtimes),
                                             preferredRuntime: runtimes.first { $0.id == settings.defaultRuntimeID }, backend: backend)
        guard let runtime = choice.runtime else {
            offerEngine(orExplain: "No game engine"); return
        }
        guard setupInstallStatus == nil, let prefix = createPrefix(name: name, runtime: runtime) else { return }
        setupInstallStatus = "Preparing an environment for \(name)…"
        let backend = self.backend, launcher = self.launcher
        Task.detached {
            do {
                let initialize = try launcher.launch(gameID: prefix.id, gameName: "prefix-\(prefix.name)",
                                                     command: try backend.initializePrefixCommand(prefix: prefix, runtime: runtime))
                guard initialize.waitUntilExit(timeout: 600) == .exited(code: 0), prefix.waitUntilInitialized() else {
                    throw AlloyError.launchFailed("The environment for \(name) could not be set up.")
                }
                await MainActor.run { self.refreshPrefixes(); self.setupInstallStatus = "Unpacking \(package.lastPathComponent)…" }
                var unpacked = try AppPackage.install(package, info: info, name: name, into: prefix)
                unpacked.isApp = isApp
                let installed = unpacked
                let traits = self.scans.traits(for: installed)
                await MainActor.run {
                    var game = installed
                    if !isApp {
                        let choice = self.graphicsDefault(for: game, existingPrefixID: prefix.id, traits: traits)
                        game.graphics.backend = choice.backend
                        game.graphics.forceDX11 = choice.forceDX11
                        game.graphics.dlss = choice.dlss
                    }
                    self.setupInstallStatus = nil
                    self.traits[game.id] = traits
                    self.add(game)
                    self.selection = .library
                }
            } catch {
                await MainActor.run {
                    self.setupInstallStatus = nil
                    self.report(error, title: "\(name) was not installed")
                    // The environment was made a moment ago for this package and holds nothing else, so it goes to the
                    // Trash (where it can still be recovered) rather than cluttering the Environments page.
                    if !self.games.contains(where: { $0.prefixID == prefix.id }) {
                        try? self.prefixManager.trashPrefix(id: prefix.id)
                        self.refreshPrefixes()
                    }
                }
            }
        }
    }

    /// A folder or file dropped on the library: a setup program opens the install sheet, anything else the add sheet.
    func handleDrop(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        if ext == "msi" || AppPackage.isPackage(url) || (ext == "exe" && ["setup", "install"].contains(where: name.contains)) {
            pendingSetup = url
        } else {
            addingApp = false
            pendingAdd = url
        }
    }

    // MARK: Game stores

    /// The store app's library entry, if it is installed.
    func storeEntry(_ store: GameStore) -> Game? {
        let entries = games.filter { GameStore.store(for: $0) == store && !StoreLibraryScanner.startsAGame($0) }
        // Alloy's own copy before a store app added from CrossOver's bottle (players' reports): what that one installs
        // stays in the bottle, where Alloy doesn't look.
        return entries.first { !SteamLibrary.isInCrossOverBottle($0.executableURL) } ?? entries.first
    }

    /// The store's app is gone from its environment and isn't anywhere else Alloy knows (its own update removed it:
    /// Epic's new launcher can replace the old one, GitHub issue 4). Not when its drive is only disconnected.
    func storeAppIsGone(_ entry: Game) -> Bool {
        guard !FileManager.default.fileExists(atPath: entry.executableURL.path),
              EnvironmentStorage.missingDisk(for: entry.folder) == nil else { return false }
        guard let prefix = prefix(entry.prefixID) else { return true }
        return EnvironmentStorage.missingDisk(for: prefix.path) == nil && StoreInstaller.movedStoreApp(for: entry, in: prefix) == nil
    }

    /// What the last one-click fix on a game's page changed, shown until the game is started again.
    @Published var appliedFix: [UUID: String] = [:]
    /// Programs in a setup entry's environment just before it started (`offerGameInstalledBySetup`).
    private var programsBeforeSetup: [UUID: Set<String>] = [:]

    /// The finding's fixes that would change something for this game, best first.
    func fixes(for finding: DiagnosticFinding, game: Game) -> [DiagnosticFix] {
        let prefix = prefix(game.prefixID)
        return finding.fixes.filter {
            if [.installVisualCpp, .installDotNet, .installDotNetFramework, .installDotNetDesktop, .stopEnvironment].contains($0), prefix == nil { return false }
            if $0 == .installDotNetDesktop {
                guard let prefix, let need = DotNetDesktopRuntime.need(subject: finding.subject),
                      DotNetDesktopRuntime.release(for: need) != nil, !DotNetDesktopRuntime.isInstalled(need, in: prefix) else { return false }
            }
            if [.installDotNetFramework, .installDotNet].contains($0), let prefix, DotNetFramework.isInstalled(in: prefix) { return false }
            if $0 == .installVisualCpp, let prefix, !canInstallVisualCpp(in: prefix) { return false }
            return $0.applies(to: game, capabilities: capabilities(for: game), traits: traits[game.id],
                              visualCppInstalled: prefix.map { isInstalled(.visualCpp, in: $0) } ?? true,
                              dotNetInstalled: prefix.map { isInstalled(.dotNet, in: $0) } ?? true,
                              hasD3DMetal: hasD3DMetal)
        }
    }

    /// A finding put on a game's page outside the reading of a finished run's log: a game added by its launcher
    /// (before the first start), Steam that may be waiting for an answer (while the game is still awaited).
    func showLauncherFinding(_ finding: DiagnosticFinding, for gameID: UUID) {
        guard !(findings[gameID] ?? []).contains(where: { $0.id == finding.id }) else { return }
        findings[gameID, default: []].insert(finding, at: 0)
    }

    func apply(_ fix: DiagnosticFix, for finding: DiagnosticFinding, game: Game) {
        switch fix {
        case .installVisualCpp: if let p = prefix(game.prefixID) { install([.visualCpp], into: p) }
        case .installDotNet: if let p = prefix(game.prefixID) { install([.dotNet], into: p) }
        case .installDotNetFramework: if let p = prefix(game.prefixID) { confirmDotNetFramework(into: p) }; return
        case .installDotNetDesktop:
            if let p = prefix(game.prefixID), let need = DotNetDesktopRuntime.need(subject: finding.subject) { confirmDotNetDesktop(need, into: p) }
            return
        case .addD3DMetal: importD3DMetal(); return
        case .openSetup: offerSetupInPlace(); return
        case .addDLL: chooseDLLs(for: game); return
        case .stopEnvironment: if let p = prefix(game.prefixID) { stopAll(in: p) }
        case .turnOffSteamOverlay:
            settings.steamOverlay = false
            saveSettings()
        case .repairEnvironment:
            guard let p = prefix(game.prefixID), let r = runtime(for: game), !isRunning(in: p) else {
                alert = AlertItem(title: "Stop the programs in this environment first",
                                  message: "Alloy can only repair an environment while nothing is running in it. Stop the game (and Steam, if it's open there), then click Repair again.")
                return
            }
            repair(p, runtime: r)
        case .startThroughSteam:
            // The entry becomes a Steam entry: it joins Steam's environment, and merges with the entry Alloy's own
            // look at Steam's library made for the same game, if there is one.
            var g = game
            guard fix.apply(to: &g) else { return }
            traits[g.id] = nil
            save(g)
            repairStoreGameEnvironments()
        case .startGameProgram:
            // The graphics were chosen from the launcher, which uses none: chosen again from the game's own program.
            var g = game
            guard fix.apply(to: &g) else { return }
            traits[g.id] = nil
            save(g)
            let scans = scans
            Task.detached {
                let found = scans.traits(for: g)
                await MainActor.run {
                    guard var current = self.game(g.id), current.executableRelativePath == g.executableRelativePath else { return }
                    let choice = self.graphicsDefault(for: current, existingPrefixID: current.prefixID, traits: found)
                    current.graphics.backend = choice.backend
                    current.graphics.forceDX11 = choice.forceDX11
                    current.graphics.dlss = choice.dlss
                    self.traits[current.id] = found
                    self.save(current)
                }
            }
        default:
            var g = game
            guard fix.apply(to: &g) else { return }
            save(g)
        }
        findings[game.id]?.removeAll { $0.id == finding.id }
        appliedFix[game.id] = fix.done.isEmpty ? "\(fix.title): started. Press Play when it's done." : "\(fix.done) Press Play to try again."
    }

    /// Stores set up in Alloy that can install games from a link.
    var gameInstallStores: [GameStore] { [GameStore.steam, .epic].filter { storeEntry($0) != nil } }

    /// Opens the store app at the game: Steam's install dialog, or the game's page in Epic's launcher. The store
    /// checks ownership and downloads; the game joins the library when its install finishes.
    func installThroughStore(_ link: StoreGameLink) {
        guard let entry = storeEntry(link.store) else {
            alert = AlertItem(title: "\(link.store.displayName) isn't installed", message: "Install it first: Add Game › Install from Steam or Epic offers it. Alloy sets it up in its own environment.")
            return
        }
        if sessions[entry.id]?.state.isRunning == true, let prefix = prefix(entry.prefixID), let runtime = runtime(for: entry) {
            // The running store app takes the address from a second start of its program, which then ends.
            var g = entry
            g.arguments += [link.address]
            do {
                let session = LaunchSession(command: try backend.launchCommand(for: g, prefix: prefix, runtime: runtime,
                                                                               options: LaunchOptions(logLevel: settings.logLevel)),
                                            logFile: nil)
                try session.start()
                Task.detached { _ = session.waitUntilExit(timeout: 120) }
                sessions[entry.id]?.note("Asked \(link.store.displayName) to install \(link.summary)")
            } catch { report(error, title: "Could not open \(link.store.displayName)") }
        } else {
            requestLaunch(entry, extraArguments: [link.address])
        }
        storePollTick = 0
    }

    /// Reads what the stores are downloading, and adds games whose download finished to the library. Measuring a
    /// download walks its files, so it runs in the background, never on the main thread while the page scrolls.
    func refreshStoreDownloads() {
        guard !readingStoreDownloads else { return }
        let targets = gameInstallStores.compactMap { store in storeEntry(store).flatMap { prefix($0.prefixID) }.map { (store, $0) } }
        readingStoreDownloads = true
        Task { [weak self] in
            let now = await Task.detached(priority: .utility) {
                targets.flatMap { StoreDownloads.current(of: $0.0, in: $0.1) }
            }.value
            guard let self else { return }
            self.readingStoreDownloads = false
            if now != self.storeDownloads {
                let finished = !Set(self.storeDownloads.map(\.id)).isSubset(of: Set(now.map(\.id)))
                self.storeDownloads = now
                if finished { self.importStoreGames() }
            }
        }
    }
    private var readingStoreDownloads = false

    /// Makes an environment for the store on the runtime Alloy picks for DirectX 11 games, downloads the store's
    /// official installer, runs it there and adds the store app to the library. The user confirmed this in the app first.
    func installStore(_ store: GameStore) {
        // Prefer runtimes the store fully works on (Steam's windows draw, and every store can sign in). The engine
        // picked in Settings is used when it is one of them; one the store can't sign in on isn't (`newGameEngines`).
        let ready = runtimes.filter { store.missingRequirements(in: $0).isEmpty }
        let candidates = newGameEngines(ready.isEmpty ? runtimes : ready)
        let choice = GraphicsDefaults.choose(usage: [.d3d11], machine: .x64, runtimes: candidates,
                                             preferredRuntime: candidates.first { $0.id == settings.defaultRuntimeID }, backend: backend)
        guard let runtime = choice.runtime else {
            offerEngine(orExplain: "No Wine runtime"); return
        }
        // An earlier, unfinished attempt's environment is reused rather than duplicated.
        guard let prefix = ownPrefixes.first(where: { $0.name == store.environmentName && $0.runtimeID == runtime.id })
                ?? createPrefix(name: store.environmentName, runtime: runtime) else { return }
        var graphics = GraphicsConfiguration(backend: choice.backend)
        // DLSS → MetalFX is set per game when its files show it ships DLSS, never for a whole store environment:
        // it makes the graphics layer report an NVIDIA GPU, which a game without DLSS has no use for.
        graphics.dlss = false
        let backend = self.backend
        let installer = AppSettings.supportDirectory.appendingPathComponent("Downloads/\(store.installerFileName)")
        storeInstallStatus[store] = "Setting up the \(store.environmentName) environment…"
        // The installer's output goes to the Logs folder, like a game's (and like Add Another Store's installers).
        let logs = StoreInstaller.Logs(store: store, prefix: prefix, launcher: launcher)
        Task.detached {
            do {
                // Set when the installer had started the store itself and Alloy ended that copy (see StoreInstaller).
                let startedByInstaller = OSAllocatedUnfairLock(initialState: false)
                let entry = try await StoreInstaller.install(store, into: prefix, runtime: runtime, backend: backend, graphics: graphics,
                                                             installer: installer, logs: logs,
                                                             appStartedByInstaller: { startedByInstaller.withLock { $0 = true } }) { status in
                    Task { @MainActor in self.storeInstallStatus[store] = status }
                }
                let reopen = startedByInstaller.withLock { $0 }
                await MainActor.run {
                    self.storeInstallStatus[store] = nil
                    self.refreshPrefixes()
                    // The entry for an app that was gone is replaced, not kept beside the new one.
                    for stale in self.games where GameStore.store(for: stale) == store && !StoreLibraryScanner.startsAGame(stale)
                        && self.storeAppIsGone(stale) { self.removeKeepingEnvironment(stale) }
                    self.add(entry)
                    // The installer had opened the store; it opens again, now through Alloy (logged, shown as running).
                    if reopen { self.requestLaunch(entry) }
                }
            } catch {
                await MainActor.run {
                    self.storeInstallStatus[store] = nil
                    // With where the installer's output is, when it got far enough to write any.
                    let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    self.alert = AlertItem(title: "\(store.displayName) was not installed", message: reason + logs.failureNote())
                    self.checkStoreConnectivity([store])
                }
            }
        }
    }

    /// Checks from macOS whether each store's sign-in servers answer, so a filtered network is named as the cause.
    func checkStoreConnectivity(_ stores: [GameStore] = GameStore.allCases) {
        guard !stores.isEmpty else { return }
        #if DEBUG
        // Development aid: `ALLOY_SNAPSHOT_ONLINE=1` treats every store as reachable, for pictures taken on a network
        // (or in a shell) that can't reach them.
        if ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_ONLINE"] != nil {
            for store in stores { storeConnectivity[store] = .reachable }
            return
        }
        #endif
        checkingStores = true
        Task {
            await withTaskGroup(of: (GameStore, StoreConnectivity.Status).self) { group in
                for store in stores { group.addTask { (store, await StoreConnectivity.check(store)) } }
                for await (store, status) in group { storeConnectivity[store] = status }
            }
            checkingStores = false
        }
    }

    /// Adds games installed through Steam or the Epic Games Launcher to the library; they start through the store.
    func importStoreGames() {
        for store in [GameStore.steam, .epic] {
            guard let entry = storeEntry(store), let prefix = prefix(entry.prefixID) else { continue }
            guard addStoreGames(StoreLibraryScanner.installedGames(of: store, in: prefix), entry: entry, prefix: prefix) else { return }
        }
        games = library.games
    }

    /// Adds the games a store has installed that the library doesn't have yet. False when one couldn't be saved.
    private func addStoreGames(_ found: [StoreLibraryScanner.Found], entry: Game, prefix: WinePrefix) -> Bool {
        let added = StoreLibraryScanner.newEntries(for: found, storeEntry: entry, existing: games)
        for game in added {
            do { try library.add(game) } catch { report(error, title: "Could not add \(game.name)"); return false }
        }
        applyStoreGameDefaults(added, in: prefix)
        return true
    }

    // MARK: The first look at the games' folders

    /// What start-up reads from the games' folders and the stores' files.
    private struct StartUpRead {
        /// The games that were looked at.
        var games: [Game]
        /// Each game's saved scan, where its program is unchanged.
        var traits: [UUID: GameTraits] = [:]
        /// The games each store has installed, with the environment they were read in.
        var storeGames: [(store: GameStore, prefixID: UUID, found: [StoreLibraryScanner.Found])] = []
        var folders = GameFolderCheck.Result()
    }

    /// Start-up's reading of the games' folders, off the main thread. Games on an external drive (or in Downloads, or
    /// on the Desktop) make macOS ask "Alloy would like to access files on a removable volume" at the first read, and
    /// the read waits for the answer: done in `init`, Alloy showed no window until then. Nothing else is read than
    /// before. On an ordinary start the result is back within the short wait and is used here, as it always was;
    /// otherwise the window opens and the library fills in when it arrives.
    private func readGameFoldersAtStart() {
        let games = games, scans = scans, storage = settings.prefixStorageLocation
        let stores = [GameStore.steam, .epic].compactMap { store in
            storeEntry(store).flatMap { prefix($0.prefixID) }.map { (store: store, prefix: $0) }
        }
        let read = BackgroundRead { () -> StartUpRead in
            var read = StartUpRead(games: games)
            // Store games are read from their own program, which takes reading the store's files: `readStoreGameTraits`.
            for game in games where GameStore.store(for: game) == nil { read.traits[game.id] = scans.saved(for: game) }
            for (store, prefix) in stores {
                read.storeGames.append((store, prefix.id, StoreLibraryScanner.installedGames(of: store, in: prefix)))
            }
            read.folders = GameFolderCheck.run(games: games, environmentStorage: storage)
            return read
        }
        let ready = read.value(within: 0.2) { [weak self] late in
            Task { @MainActor in self?.take(late) }
        }
        if let ready { take(ready) }
    }

    private func take(_ read: StartUpRead) {
        var known = traits
        // A scan made while this was being read (a game's page was opened) is the newer one.
        for (id, saved) in read.traits where known[id] == nil && game(id) != nil { known[id] = saved }
        if known != traits { traits = known }
        addStoreGames(read.storeGames)
        gameFoldersRead = true
        // The screenshot mode works on the person's real library and asks nothing about it.
        if ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_DIR"] == nil { noteMissingGames(read.folders, checked: read.games) }
    }

    private func addStoreGames(_ read: [(store: GameStore, prefixID: UUID, found: [StoreLibraryScanner.Found])]) {
        for item in read {
            // The store's entry as it is now: it can have moved while its files were being read.
            guard let entry = storeEntry(item.store), let prefix = prefix(entry.prefixID), prefix.id == item.prefixID else { continue }
            guard addStoreGames(item.found, entry: entry, prefix: prefix) else { return }
        }
        games = library.games
    }

    /// A store game starts with the store's graphics; once its files are scanned it gets the defaults a game added any
    /// other way gets (an Unreal game with DirectX 12 starts on Alloy's DirectX 11). Only for games just added, so a
    /// choice the player made later stays.
    private func applyStoreGameDefaults(_ added: [Game], in prefix: WinePrefix) {
        guard !added.isEmpty else { return }
        let scans = scans
        Task.detached {
            for game in added {
                guard let found = scans.traits(forEntry: game, in: prefix) else { continue }
                let program = GameScanCache.scanned(game, in: prefix)?.executableURL.lastPathComponent
                await MainActor.run {
                    self.traits[game.id] = found
                    guard var current = self.game(game.id),
                          GraphicsDefaults.forcesDX11(found, on: current.graphics.backend, program: program), !current.graphics.forceDX11 else { return }
                    current.graphics.forceDX11 = true
                    self.save(current)
                }
            }
        }
    }

    /// Whether the store's sign-in servers answer, as `checkStoreConnectivity` finds it.
    private func storeStatus(_ store: GameStore) async -> StoreConnectivity.Status {
        #if DEBUG
        // Development aids: every store reachable (website pictures), or blocked (to test Play on a filtered network).
        if ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_ONLINE"] != nil { return .reachable }
        if ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_STORES_BLOCKED"] != nil { return .blockedByNetwork }
        #endif
        return await StoreConnectivity.check(store)
    }

    /// When a store app starts, a blocked network is the usual reason it cannot sign in, so say so at once.
    private func warnIfStoreBlocked(_ game: Game) {
        guard let store = GameStore.store(for: game) else { return }
        Task {
            let status = await StoreConnectivity.check(store)
            storeConnectivity[store] = status
            if let message = StoreConnectivity.explanation(status, store: store) {
                alert = AlertItem(title: status == .offline ? "No internet connection" : "This network blocks \(store.displayName)", message: message)
            }
        }
    }

    // MARK: Visual C++


    var visualCppDownloads: URL { AppSettings.supportDirectory.appendingPathComponent("Downloads/vcredist") }

    /// Downloads Microsoft's Visual C++ 2015–2022 installers (if not already downloaded and verified) and runs them in
    /// the environment. The user confirmed this in the app first.
    func installVisualCpp(into prefix: WinePrefix) { install([.visualCpp], into: prefix) }

    // MARK: Library

    func add(_ game: Game) {
        do { try library.add(game); games = library.games; selectedGameID = game.id }
        catch { report(error, title: "Could not add game") }
        dropQuestionsAboutEnvironmentsInUse()
    }

    /// Asks for DLL files and adds them to the game's environment. Only files the person picks; nothing is downloaded.
    func chooseDLLs(for game: Game) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["dll", "sys"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose DLL files for \(game.name). Use files from the program's own installer or its maker, not DLL download websites."
        guard panel.runModal() == .OK else { return }
        addDLLs(panel.urls, to: game)
    }

    func addDLLs(_ urls: [URL], to game: Game) {
        guard let prefix = prefix(game.prefixID) else {
            alert = AlertItem(title: "No environment", message: "Start \(game.name) once so Alloy creates its environment, then add DLLs.")
            return
        }
        var updated = self.game(game.id) ?? game
        var problems: [String] = []
        for url in urls {
            do {
                let dll = try CustomDLLs.install(url, into: prefix)
                updated.customDLLs.removeAll { $0 == dll }
                updated.customDLLs.append(dll)
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        save(updated)
        if !problems.isEmpty { alert = AlertItem(title: "Some files weren't added", message: problems.joined(separator: "\n\n")) }
    }

    func removeDLL(_ dll: CustomDLL, from game: Game) {
        guard let prefix = prefix(game.prefixID) else { return }
        do {
            // Another game in the same environment may still use it; then only this game stops preferring it.
            let shared = games.contains { $0.id != game.id && $0.prefixID == game.prefixID && $0.customDLLs.contains(dll) }
            if !shared { try CustomDLLs.remove(dll, from: prefix) }
            var updated = self.game(game.id) ?? game
            updated.customDLLs.removeAll { $0 == dll }
            save(updated)
        } catch {
            report(error, title: "\(dll.name) wasn't removed")
        }
    }

    // MARK: Environment tools

    private func runtime(forPrefix prefix: WinePrefix) -> WineRuntime? {
        runtimes.first { $0.id == prefix.runtimeID } ?? runtimes.first
    }

    /// Opens one of Wine's own programs in an environment.
    func open(_ tool: WineTool, in prefix: WinePrefix) {
        runWineTool(tool.arguments, in: prefix, title: "\(tool.title) didn't open")
    }

    func setWindowsVersion(_ version: WindowsVersion, in prefix: WinePrefix) {
        runWineTool(version.arguments, in: prefix, title: "The Windows version wasn't changed")
    }

    private func runWineTool(_ arguments: [String], in prefix: WinePrefix, title: String) {
        guard let runtime = runtime(forPrefix: prefix) else { alert = AlertItem(title: title, message: RuntimeInstallGuide.summary); return }
        do {
            let command = try backend.wineToolCommand(arguments, prefix: prefix, runtime: runtime)
            try LaunchSession(command: command, logFile: nil).start()
        } catch {
            report(error, title: title)
        }
    }

    /// Runs a Windows program the person picks, once, in an environment, after showing what it is.
    func runProgram(in prefix: WinePrefix) {
        guard let url = AppModel.chooseFile(types: ["exe", "msi", "bat"], prompt: "Run") else { return }
        let info = try? PEInspector.inspect(url)
        if url.pathExtension.lowercased() == "exe", info?.machine.isSupportedByWineOnMac != true {
            alert = AlertItem(title: "\(url.lastPathComponent) can't run", message: "It isn't a Windows program Wine can run (\(info?.machine.rawValue ?? "not a valid program")).")
            return
        }
        let confirm = NSAlert()
        confirm.messageText = "Run \(url.lastPathComponent) in \(prefix.name)?"
        confirm.informativeText = "It runs with your user permissions, never as administrator, in this environment only. Only run software you trust.\n\n\(LogRedactor.redact(url.deletingLastPathComponent().path))"
        confirm.addButton(withTitle: "Run")
        confirm.addButton(withTitle: "Cancel")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        let args: [String] = switch url.pathExtension.lowercased() {
        case "msi": ["msiexec", "/i", url.path]
        case "bat": ["start", "/unix", url.path]
        default: [url.path]
        }
        runWineTool(args, in: prefix, title: "\(url.lastPathComponent) didn't start")
    }

    /// Tools, Windows version and Run Program for an environment, as menu items.
    func environmentMenu(for prefix: WinePrefix) -> [MenuChoice] {
        let ready = prefix.isInitialized()
        let current = WindowsVersion.current(in: prefix)
        let backups = saveBackups(for: prefix)
        return [
            MenuChoice(title: "Run a Program in This Environment…", enabled: ready) { self.runProgram(in: prefix) },
            MenuChoice(title: "Windows Tools", enabled: ready, children: WineTool.allCases.map { tool in
                MenuChoice(title: tool.title) { self.open(tool, in: prefix) }
            }),
            MenuChoice(title: "Windows Version", enabled: ready, children: WindowsVersion.allCases.map { version in
                MenuChoice(title: version.title, checked: version == current) { self.setWindowsVersion(version, in: prefix) }
            }),
            MenuChoice(title: "Restore Game Saves", enabled: ready && !backups.isEmpty, children: backups.map { backup in
                MenuChoice(title: SaveBackups.describe(backup)) { self.restoreSaves(backup, into: prefix) }
            }),
        ]
    }

    func save(_ game: Game) {
        do { try library.update(game); games = library.games }
        catch { report(error, title: "Could not save game") }
        dropQuestionsAboutEnvironmentsInUse()
    }

    /// Removes only the library entry; the game's files are untouched.
    func remove(_ game: Game) {
        removeKeepingEnvironment(game)
        offerToRemoveEnvironment(of: game, because: .removed)
    }

    /// Removes the game after the person chose, in the remove window, whether its environment goes too. The choice is
    /// made there, so no question about the environment follows.
    func remove(_ game: Game, deletingEnvironment: Bool) {
        let environment = unsharedEnvironment(of: game)
        removeKeepingEnvironment(game)
        if deletingEnvironment, let environment { trashPrefix(environment) }
    }

    /// Removes only the library entry and Alloy's own data for it (scan, shaders, downloaded artwork).
    func removeKeepingEnvironment(_ game: Game) {
        launcher.stop(gameID: game.id)
        do { try library.remove(id: game.id); games = library.games }
        catch { report(error, title: "Could not remove game"); return }
        removeShortcut(for: game)
        scans.forget(game.id)
        // Its saved shaders are Alloy's own data, made again if the game is added back. Moved to the Trash.
        let shaders = ShaderCache.directory(for: game.id, supportDirectory: AppSettings.supportDirectory)
        if FileManager.default.fileExists(atPath: shaders.path) { try? FileManager.default.trashItem(at: shaders, resultingItemURL: nil) }
        OnlineArtwork.forget(game.id, supportDirectory: AppSettings.supportDirectory)
        covers[game.id] = nil
        nudges.removeAll { $0.gameID == game.id && $0.kind != .removeEnvironment }
        if selectedGameID == game.id { selectedGameID = nil }
    }

    // MARK: Launching

    /// Validates everything and asks for confirmation unless this exact executable was confirmed before.
    /// `extraArguments` are added for this start only (a store address), not saved with the game.
    /// Play, from a click. A second click while the first is still getting ready (components, first-time setup, an
    /// engine's refresh, Steam opening) does nothing: it started a second preparation, or a second game when the wait
    /// ended, and ended in "Launch failed".
    func requestLaunch(_ game: Game, extraArguments: [String] = []) {
        guard !preparing.contains(game.id), !launchWaiting.contains(game.id), followed[game.id] == nil, gameMoves[game.id] == nil else { return }
        if requireNewEngine(before: game, extraArguments: extraArguments) { return }
        if extraArguments.isEmpty, askToInstallNewerEngine(before: game) { return }
        if offerStoreCertificate(before: game, then: { [weak self] in self?.continueAfterCertificate(game, extraArguments: extraArguments) }) {
            return
        }
        continueAfterCertificate(game, extraArguments: extraArguments)
    }

    private func continueAfterCertificate(_ game: Game, extraArguments: [String]) {
        if let store = storeToCheckBeforeStart(game) {
            checkStoreThenLaunch(game, store: store, extraArguments: extraArguments)
            return
        }
        continueLaunch(game, extraArguments: extraArguments)
    }

    /// The store a game starts through, when it has to be reachable first. On a network that blocks the store, the
    /// store can't sign in: Alloy used to open it anyway and wait up to 90 seconds on "Getting Ready…" for a sign-in
    /// that never came. Not when the store is already open and signed in (Steam), where the game starts at once.
    private func storeToCheckBeforeStart(_ game: Game) -> GameStore? {
        guard StoreLibraryScanner.startsAGame(game), let store = GameStore.store(for: game) else { return nil }
        if store == .steam, let prefix = prefix(game.prefixID), steamIsOpen(in: prefix) { return nil }
        return store
    }

    /// Checks the store's sign-in servers (a few seconds at most), then starts the game, or, when this network blocks
    /// the store or the Mac is offline, starts nothing and says why at once.
    private func checkStoreThenLaunch(_ game: Game, store: GameStore, extraArguments: [String]) {
        preparing.insert(game.id)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let status = await self.storeStatus(store)
            self.storeConnectivity[store] = status
            self.preparing.remove(game.id)
            if let reason = StoreConnectivity.explanation(status, store: store) {
                self.alert = AlertItem(
                    title: status == .offline ? "No internet connection" : "This network blocks \(store.displayName)",
                    message: "\(game.name) wasn't started: it starts through \(store.displayName), which has to sign "
                        + "in first. " + reason)
                return
            }
            self.continueLaunch(self.current(game), extraArguments: extraArguments)
        }
    }

    /// Removes Epic's new launcher with its own uninstaller (games stay), then starts what Play was pressed for. When
    /// the regular launcher is gone too, or Play was pressed for the new launcher itself, the regular launcher is
    /// installed again in the same environment.
    func removeEpicPreview(_ choice: EpicPreviewChoice) {
        epicPreviewChoice = nil
        let game = current(choice.game)
        guard let prefix = prefix(game.prefixID), let runtime = runtime(for: game) else { return }
        let failed = "Epic’s new launcher wasn’t removed"
        guard let uninstaller = EpicLauncherPreview.uninstaller(for: choice.preview, prefix: prefix, graphics: game.graphics) else {
            alert = AlertItem(title: failed, message: "Its uninstaller isn’t in its folder in \(prefix.name), so Alloy can’t remove it. Nothing was changed.")
            return
        }
        let command: LaunchCommand
        do {
            command = try backend.launchCommand(for: uninstaller, prefix: prefix, runtime: runtime,
                                                options: LaunchOptions(logLevel: settings.logLevel))
        } catch {
            report(error, title: failed)
            return
        }
        launchWaiting.insert(game.id)
        componentStatus[prefix.id] = "Removing Epic’s new launcher…"
        Task.detached {
            let session = LaunchSession(command: command, logFile: nil)
            if (try? session.start()) != nil { _ = session.waitUntilExit(timeout: 300) }
            let removed = EpicLauncherPreview.executable(in: prefix) == nil
            await MainActor.run {
                self.launchWaiting.remove(game.id)
                self.componentStatus[prefix.id] = nil
                guard removed else {
                    self.alert = AlertItem(title: failed, message: "Its uninstaller didn’t finish in \(prefix.name). Press Play to try again.")
                    return
                }
                let current = self.current(game)
                if FileManager.default.fileExists(atPath: current.executableURL.path), !EpicLauncherPreview.isPreview(current.executableURL) {
                    self.continueLaunch(current, extraArguments: choice.extraArguments)
                } else if GameStore.store(for: current) == .epic {
                    self.installStore(.epic)
                }
            }
        }
    }

    /// Starts without removing Epic's new launcher; not asked again for this environment until Alloy is opened again.
    func keepEpicPreview(_ choice: EpicPreviewChoice) {
        epicPreviewChoice = nil
        let game = current(choice.game)
        guard let prefix = prefix(game.prefixID) else { return }
        epicPreviewKept.insert(prefix.id)
        continueLaunch(game, extraArguments: choice.extraArguments)
    }

    private func askAboutEngineChange(_ game: Game, prefix: WinePrefix, runtime: WineRuntime, extraArguments: [String]) {
        let from = EngineChange.engineName(id: prefix.runtimeID, among: runtimes)
        let others = games.filter { $0.prefixID == prefix.id && $0.id != game.id && ($0.runtimeID == nil || $0.runtimeID == prefix.runtimeID) }
        engineChangeChoice = EngineChangeChoice(
            game: game, prefix: prefix, runtime: runtime, extraArguments: extraArguments,
            title: EngineChange.title(game: game.name, engine: runtime.displayName),
            message: EngineChange.message(game: game.name, environment: prefix.name, from: from, to: runtime.displayName,
                                          otherGames: others.map(\.name), savesBackedUp: settings.backsUpSaves))
    }

    /// Run Anyway: the environment moves to the game's engine (after a save backup, when that setting is on), so the
    /// question isn't asked again, and the game starts.
    func acceptEngineChange(_ choice: EngineChangeChoice) {
        engineChangeChoice = nil
        guard let prefix = prefix(choice.prefix.id) else { return }
        guard !isRunning(in: prefix) else {
            alert = AlertItem(title: "Close what's running in \(prefix.name) first",
                              message: "Quit the games and store apps running in this environment, then press Play again.")
            return
        }
        withSaveBackup(of: prefix, reason: "Before moving to another game engine") { [weak self] in
            guard let self, let prefix = self.prefix(prefix.id), self.moveEnvironment(prefix, to: choice.runtime) else { return }
            self.continueLaunch(self.current(choice.game), extraArguments: choice.extraArguments)
        }
    }

    /// Puts the environment on `runtime` (`EngineChange.move`); games in it whose graphics path that engine lacks get
    /// its best one. Wine refreshes the environment for the engine on the next start.
    @discardableResult
    private func moveEnvironment(_ prefix: WinePrefix, to runtime: WineRuntime) -> Bool {
        let backend = self.backend
        let moved = EngineChange.move(prefix: prefix, to: runtime, games: games, capabilities: backend.capabilities(of: runtime)) { g in
            let known = self.traits[g.id] ?? self.scans.traits(forEntry: g, in: prefix) ?? GameTraits(usage: [], machine: .x64)
            return GraphicsDefaults.choose(traits: known, runtimes: [runtime], preferredRuntime: runtime, backend: backend,
                                           program: g.executableURL.lastPathComponent).backend
        }
        do { try prefixManager.update(moved.prefix) } catch { report(error, title: "Could not move \(prefix.name)"); return false }
        refreshPrefixes()
        wineUpdateTried.remove(prefix.id)
        for g in moved.games { save(g) }
        return true
    }

    /// Games whose start waits for their environment (set up, or refreshed for a new engine).
    private(set) var launchWaiting: Set<UUID> = []

    /// The game as it is saved now: a start that waited must not bring back the settings it was clicked with.
    private func current(_ game: Game) -> Game { self.game(game.id) ?? game }

    /// The main display's size in its own pixels, read once the game has closed (a game can change the display's mode
    /// while it runs).
    static func displayPixels() -> (width: Int, height: Int)? {
        guard let screen = NSScreen.main else { return nil }
        let scale = screen.backingScaleFactor
        return (Int((screen.frame.width * scale).rounded()), Int((screen.frame.height * scale).rounded()))
    }

    /// Entries added before Alloy named a game after its own folder ("Game" for Elden Ring) get that name now.
    private func renameGamesNamedAfterAProgramFolder() {
        for game in games where GameStore.store(for: game) == nil {
            guard let name = GameNaming.betterName(for: game), !games.contains(where: { $0.name == name }) else { continue }
            var renamed = game
            renamed.name = name
            try? library.update(renamed)
        }
        games = library.games
    }

    /// `ForeignWine.asksForEngineFirst` was asked since Alloy was opened.
    private var askedForEngineBeforeAStart = false

    private func continueLaunch(_ game: Game, extraArguments: [String] = []) {
        guard let runtime = runtime(for: game) else {
            findings[game.id] = DiagnosticService.preflight(game: game, runtime: nil, prefix: prefix(game.prefixID))
            offerEngine(orExplain: "No Wine runtime installed")
            return
        }
        // Alloy's engine isn't installed and the only Wine is one that was already on the Mac: ask for the engine
        // first, once. Pressing Play again starts the game on that Wine.
        if runtimesScanned, ForeignWine.asksForEngineFirst(runtime: runtime, hasAlloyEngine: hasGameEngine, alreadyAsked: askedForEngineBeforeAStart) {
            askedForEngineBeforeAStart = true
            findings[game.id] = DiagnosticService.preflight(game: game, runtime: runtime, prefix: prefix(game.prefixID))
            offerSetupInPlace()
            return
        }
        guard let prefix = prefix(game.prefixID) else {
            alert = AlertItem(title: "No environment selected",
                              message: "Edit the game and choose an Alloy environment (prefix) to run it in.")
            return
        }
        // The game or its environment is on a drive that isn't connected: said so at once. Before, Alloy tried to set
        // the environment up for over a minute and then said "Wine stopped", or "Executable not found" for the game.
        if let disk = EnvironmentStorage.missingDisk(for: prefix.path) ?? EnvironmentStorage.missingDisk(for: game.folder) {
            alert = AlertItem(title: "Connect “\(disk)” to play \(game.name)",
                              message: "\(game.name) or its environment is on “\(disk)”, which isn't connected. Connect the drive, then press Play again.")
            return
        }
        // The game is set to another engine than the one its environment was made with (the Engine choice on its
        // page). Asked before anything, Wine's own refresh included, runs there with that engine; an environment
        // that was never set up has nothing to break and just moves (`EngineChange`).
        if EngineChange.isNeeded(prefix: prefix, runtime: runtime) {
            if prefix.isInitialized() {
                askAboutEngineChange(game, prefix: prefix, runtime: runtime, extraArguments: extraArguments)
            } else if moveEnvironment(prefix, to: runtime) {
                continueLaunch(current(game), extraArguments: extraArguments)
            }
            return
        }
        // A store's app that its own update moved (GOG Galaxy 2.1, Epic's launcher 20.x) is followed to where it is now,
        // so Play starts it instead of saying it can't be found. Only when the saved program is gone.
        if let moved = StoreInstaller.movedStoreApp(for: game, in: prefix) {
            var g = game
            g.folder = moved.deletingLastPathComponent()
            g.executableRelativePath = moved.lastPathComponent
            save(g)
            continueLaunch(g, extraArguments: extraArguments)
            return
        }
        // Epic's new launcher can't show its window in Alloy, and while it's installed Epic sends its links (the regular
        // launcher's "restart with new launcher", games handing over to the launcher) to it, so nothing opened (GitHub
        // issue 4). Asked about before anything starts in its environment: Epic's launcher, or a game that hands over to it.
        if !epicPreviewKept.contains(prefix.id), let preview = EpicLauncherPreview.executable(in: prefix) {
            epicPreviewChoice = EpicPreviewChoice(game: game, preview: preview, extraArguments: extraArguments)
            return
        }
        // A game known to need DirectX 12, on a path without it, would only show its own error: asked about first, once.
        if extraArguments.isEmpty, askBeforeStartingWithoutDirectX12(game) { return }
        // A Steam game always starts from Alloy, never from Steam: started by Steam, it got the settings Steam was opened
        // with, Alloy lost track of it, and macOS could leave it in the background without Game Mode. When Steam isn't
        // open yet, Alloy opens it quietly first and starts the game once Steam has signed in.
        // After a move to another engine Wine refreshes the environment on the next start and, started by a game,
        // stops to ask for Wine Mono. Alloy runs that refresh first, without the prompt, once per environment.
        if !wineUpdateTried.contains(prefix.id), !isRunning(in: prefix), prefix.needsWineUpdate(for: runtime) {
            launchWaiting.insert(game.id)
            updateWine(in: prefix, runtime: runtime) { [weak self] in
                guard let self else { return }
                self.launchWaiting.remove(game.id)
                self.continueLaunch(self.current(game), extraArguments: extraArguments)
            }
            return
        }
        // An environment whose first setup was cut short lacks Windows files, and nothing in it starts until they
        // are filled in (`WinePrefix.isIncomplete`). Once per environment and session, before the game.
        if !repairTried.contains(prefix.id), !isRunning(in: prefix), prefix.isIncomplete(for: runtime) {
            launchWaiting.insert(game.id)
            repair(prefix, runtime: runtime) { [weak self] in
                guard let self else { return }
                self.launchWaiting.remove(game.id)
                self.continueLaunch(self.current(game), extraArguments: extraArguments)
            }
            return
        }
        // A new environment (after a switch of graphics path, or a first start) is set up here, then the game starts.
        if !prefix.isInitialized() {
            launchWaiting.insert(game.id)
            setUp(prefix) { [weak self] in
                self?.launchWaiting.remove(game.id)
                guard let self, let p = self.prefix(prefix.id), p.isInitialized() else {
                    self?.alert = AlertItem(title: "\(prefix.name) couldn't be set up", message: "Wine stopped before the environment was ready. Open Diagnostics for the log.")
                    return
                }
                self.continueLaunch(self.current(game), extraArguments: extraArguments)
            }
            return
        }
        // DXVK lives in the environment: added from the folder chosen in Settings.
        if game.graphics.backend == .dxvk, !PrefixManager.hasDXVKInstalled(prefix), settings.dxvkLocation != nil {
            installDXVK(into: prefix)
            guard PrefixManager.hasDXVKInstalled(prefix) else { return }
        }
        // Steam half closed (steam.exe gone, its web helper and service still running, nothing else of this
        // environment's): a new steam.exe can't open beside them, so Steam, or a game Steam starts, never came up.
        // They are stopped first, quietly, on every way of starting Steam; before, only when Alloy opened Steam
        // ahead of a game it then started itself. Once per start.
        if GameStore.store(for: game) == .steam, steamLeftoversTried.remove(game.id) == nil, !isRunning(in: prefix),
           WineProcesses.onlySteamLeftovers(in: prefix.path) {
            steamLeftoversTried.insert(game.id)
            launchWaiting.insert(game.id)
            let command = backend.stopPrefixCommand(prefix: prefix, runtime: runtime)
            Task { @MainActor [weak self] in
                let session = LaunchSession(command: command, logFile: nil)
                if (try? session.start()) != nil { _ = await session.waitForExit() }
                guard let self else { return }
                self.launchWaiting.remove(game.id)
                self.continueLaunch(self.current(game), extraArguments: extraArguments)
            }
            return
        }
        // A game with Valve Anti-Cheat is started by Steam itself, as on Windows and in CrossOver, never by Alloy
        // directly: Counter-Strike 2 said "VAC was unable to verify your game session" (GitHub issue 1).
        let steamStartsForVAC = usesValveAntiCheat(game, prefix: prefix)
        if extraArguments.isEmpty, !preparing.contains(game.id), !steamFallback.contains(game.id), !steamIsOpen(in: prefix),
           !settings.steamOverlay, !steamStartsForVAC, directSteamGame(game, prefix: prefix) != nil, let steam = steamEntry(in: prefix) {
            openSteamThenStart(game, steam: steam, prefix: prefix)
            return
        }
        // The added frames come from one generator (see `moveFrameGenerationToItsGenerator`): checked once more here,
        // for a game whose files were read since its settings were last saved.
        if let fixed = FrameGenerationChoice.reconciled(game.graphics, capabilities: capabilities(for: game), traits: traits[game.id]) {
            var g = game
            g.graphics = fixed
            save(g)
            continueLaunch(g, extraArguments: extraArguments)
            return
        }
        do {
            // With Steam already open, steam.exe would only pass the request on: the game would get Steam's settings
            // instead of its own, and Alloy would lose track of it. The game's own program is started instead.
            // With Steam's overlay wanted (Settings), Steam starts the game: it adds the overlay, which its store pages
            // and Steam Input work through, only to games it starts itself (Team Fortress 2's store, 17 Dec).
            let direct = steamIsOpen(in: prefix) && !settings.steamOverlay && !steamStartsForVAC ? directSteamGame(game, prefix: prefix) : nil
            let info = try ExecutableValidator.validate(direct?.game ?? game)
            // DXMT keeps converted shaders in Alloy's folder, so later starts don't convert them again.
            let shaders = game.graphics.backend == .dxmt && (game.graphics.shaderCachePath ?? "").isEmpty
                ? ShaderCache.prepare(for: game, supportDirectory: AppSettings.supportDirectory) : nil
            var launched = direct?.game ?? game
            if direct == nil { launched.arguments = LauncherSkip.steamStartArguments(launched.arguments) + extraArguments }
            // Video memory on Automatic follows the game's size (`VideoMemory.isLargeGame`), which is counted from
            // its folder. Counted here it held the window still when Play was pressed on a game whose page hadn't
            // been opened: it is counted off the main thread, once, and the start carries on with the answer.
            if launched.graphics.backend == .dxmt, runtime.hasDXMTD3D12, launched.graphics.videoMemoryMB == nil,
               VideoMemory.needsMeasuring(launched) {
                preparing.insert(game.id)
                let measured = launched
                Task { @MainActor [weak self] in
                    _ = await Task.detached { VideoMemory.isLargeGame(measured) }.value
                    guard let self else { return }
                    self.preparing.remove(game.id)
                    self.continueLaunch(self.current(game), extraArguments: extraArguments)
                }
                return
            }
            var launchOptions = LaunchOptions(logLevel: settings.logLevel,
                                              loadMetricsHUD: settings.metricsShortcut,
                                              shaderCacheDirectory: shaders,
                                              steamOverlay: settings.steamOverlay,
                                              gameShipsDLSS: knownShipsDLSS(game),
                                              checkedRun: checkedRuns.contains(game.id))
            // A game a store starts: rules that go by the program's name need the game's, not the store's.
            if GameStore.store(for: game) != nil {
                launchOptions.gameProgram = GameScanCache.scanned(game, in: prefix)?.executableURL
            }
            var command = try backend.launchCommand(for: launched, prefix: prefix, runtime: runtime, options: launchOptions)
            command.notes.insert(DiagnosticReport.graphicsNote(launched.graphics.backend, runtime: runtime), at: 0)
            if checkedRuns.contains(game.id) { command.notes.append(AdvancedDiagnostics.checkedRunNote) }
            if let note = GameSettingsFix.apply(program: launched.executableURL) { command.notes.append(note) }
            if let direct {
                // Steam starts some games in a folder of their own (Portal in `bin`): the program's folder otherwise.
                if let folder = SteamDirectLaunch.workingFolder(of: direct.launch, gameFolder: direct.game.folder) {
                    command.workingDirectory = folder
                }
                let arguments = direct.launch.arguments.isEmpty ? "" : " \(direct.launch.arguments)"
                command.notes.append("Steam is already open, so Alloy starts \(direct.launch.executable)\(arguments) itself, the way Steam would, with \(game.name)'s own settings. Steam still signs it in.")
            } else if StoreLibraryScanner.startsAGame(game), GameStore.store(for: game) == .steam {
                // Why, in the log: reports with "couldn't find how Steam starts this game" gave no way to tell which
                // of Steam's files fell short. Steam open at its sign-in window is not "Steam wasn't open".
                let refusal = directSteamRefusal(game, prefix: prefix).map { ": \($0.reason)" } ?? ""
                let why = steamStartsForVAC ? "it uses Valve Anti-Cheat, so Steam starts it itself, as it does on Windows"
                    : settings.steamOverlay ? "Steam's overlay is on in Settings, and Steam adds it only to games it starts itself"
                    : steamIsOpen(in: prefix) ? "Alloy couldn't find how Steam starts this game in Steam's files\(refusal)"
                    : steamProgramRunning(in: prefix) ? SteamHandOff.notSignedInReason
                    : "Steam wasn't open"
                command.notes.append("Steam starts \(game.name) (\(why)). The game runs with the settings Steam was opened with; Alloy follows it until it closes.")
                if game.graphics.backend == .d3dMetal, steamIsOpen(in: prefix) {
                    command.notes.append("Steam was opened without D3DMetal, so \(game.name) may not get it this time: quit Steam and start the game from Alloy again.")
                }
            }
            let pending = PendingLaunch(game: game, command: command, info: info, runtime: runtime, prefix: prefix)
            let fingerprint = ExecutableValidator.fingerprint(of: game.executableURL)
            if fingerprint != nil && fingerprint == game.confirmedExecutableFingerprint {
                startLaunch(pending, remember: false)
            } else {
                pendingLaunch = pending
            }
        } catch {
            findings[game.id] = DiagnosticService.preflight(game: game, runtime: runtime, prefix: prefix)
            report(error, title: "Cannot launch \(game.name)")
        }
    }

    /// Earlier versions could move a store game to an environment of its own when its graphics path was changed,
    /// which broke starting it and led the store scan to add it a second time. Such games go back to their store's
    /// environment and the duplicate entries are merged.
    func repairStoreGameEnvironments() {
        let (changed, removed) = StoreGameHome.repair(games, prefixes: ownPrefixes)
        guard !changed.isEmpty || !removed.isEmpty else { return }
        for id in removed { try? library.remove(id: id) }
        for game in changed { try? library.update(game) }
        games = library.games
    }

    /// A store game set to a graphics path its store's engine doesn't have (D3DMetal, from when it was moved to another
    /// engine) goes back to that engine's best path. Runs once the engines are known.
    func fixStoreGameGraphicsPaths() {
        guard !runtimes.isEmpty else { return }
        for game in games {
            guard let home = StoreGameHome.home(of: game, among: ownPrefixes), game.prefixID == home.id,
                  let runtime = runtimes.first(where: { $0.id == home.runtimeID }) else { continue }
            let capabilities = backend.capabilities(of: runtime)
            guard !capabilities.status(of: game.graphics.backend).isUsable else { continue }
            var g = game
            g.graphics.backend = capabilities.status(of: .dxmt).isUsable ? .dxmt : .wined3dOpenGL
            save(g)
        }
    }

    /// The library entry for the Steam app itself in this environment.
    func steamEntry(in prefix: WinePrefix) -> Game? {
        games.first { $0.prefixID == prefix.id && GameStore.store(for: $0) == .steam && !StoreLibraryScanner.startsAGame($0) }
    }

    /// Opens Steam in the background, waits up to 90 seconds for it to sign in, then starts the game itself. If Steam
    /// doesn't open or sign in, the game is started the old way, through steam.exe.
    private func openSteamThenStart(_ game: Game, steam: Game, prefix: WinePrefix, clearedLeftovers: Bool = false) {
        // Steam half closed after a game (steam.exe gone, its web helper and service still running, nothing else of
        // this environment's): a new steam.exe can't open beside them. Those are stopped first, quietly.
        if !clearedLeftovers, !isRunning(in: prefix), WineProcesses.onlySteamLeftovers(in: prefix.path),
           let runtime = runtimes.first(where: { $0.id == prefix.runtimeID }) {
            preparing.insert(game.id)
            let command = backend.stopPrefixCommand(prefix: prefix, runtime: runtime)
            Task { @MainActor [weak self] in
                let session = LaunchSession(command: command, logFile: nil)
                if (try? session.start()) != nil { _ = await session.waitForExit() }
                guard let self else { return }
                self.preparing.remove(game.id)
                self.openSteamThenStart(game, steam: steam, prefix: prefix, clearedLeftovers: true)
            }
            return
        }
        let since = Date()
        let log = StoreInstaller.executable(of: .steam, in: prefix)?.deletingLastPathComponent()
            .appendingPathComponent("logs/connection_log.txt")
        preparing.insert(game.id)
        continueLaunch(steam, extraArguments: ["-silent", "-nofriendsui"])
        Task { @MainActor [weak self] in
            // 90 seconds for Steam to open and sign in. Time Steam spends updating itself doesn't count: a new
            // Steam downloads 585 MB first, and the game started beside a Steam still doing that can't reach it.
            var second = 0, updating = 0
            while second < 90, updating < Self.steamUpdateWaitLimit {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self else { return }
                if (second + updating) % 3 == 0 { self.refreshSteamUpdates() }
                if let update = self.steamUpdates[prefix.id] {
                    if update == .offline {
                        self.preparing.remove(game.id)
                        self.alert = AlertItem(title: "Steam couldn’t finish updating",
                                               message: "Steam lost its connection while downloading its own update, so \(game.name) wasn’t started. Check the connection and press Play again: Steam carries on with what it already has.")
                        return
                    }
                    updating += 1
                    continue
                }
                second += 1
                let open = self.steamProgramRunning(in: prefix)
                // Steam didn't start (and isn't waiting for the user to confirm it).
                if !open && self.pendingLaunch == nil && second >= 10 { break }
                if open, let log, let text = try? String(contentsOf: log, encoding: .utf8),
                   SteamDirectLaunch.signedIn(connectionLog: text, since: since) {
                    // Signed in; a moment more for Steam to answer games asking for it.
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    break
                }
            }
            guard let self else { return }
            self.preparing.remove(game.id)
            // Steam open: the game starts directly. Not open: through steam.exe, without trying to open Steam again.
            self.steamFallback.insert(game.id)
            self.continueLaunch(self.current(game))
            self.steamFallback.remove(game.id)
        }
    }

    /// Environments whose Wine refresh Alloy already ran (or tried) this session.
    private var wineUpdateTried: Set<UUID> = []

    /// Whether the game comes with DLSS, as far as Alloy has read its files: only then is it told the Mac has an
    /// NVIDIA GPU. Not yet read counts as no (a game started from its tile before its page was ever opened, or after
    /// its scan was dropped): told NVIDIA without DLSS, games take NVIDIA-only paths and fail (Persona 5 Royal;
    /// Fallout 4 showed "Vendor extension enabled: NVEXT" with no upscaler found, 16 Dec). The files are read in the
    /// background for the next start.
    func knownShipsDLSS(_ game: Game) -> Bool {
        if let known = traits[game.id] ?? scans.saved(for: game) { return MetalFXDLSS.shipsDLSS(known.dlss) }
        let scans = scans, prefix = prefix(game.prefixID)
        Task.detached {
            let found = scans.traits(forEntry: game, in: prefix)
            await MainActor.run { if let found, self.traits[game.id] == nil { self.traits[game.id] = found } }
        }
        return false
    }

    /// Environments Alloy has tried to complete this session (`WinePrefix.isIncomplete`).
    private var repairTried: Set<UUID> = []

    /// Fills in an environment's missing Windows files (`WineBackend.repairPrefixCommand`), then `then`. Games in it
    /// show as preparing. It takes about a minute.
    func repair(_ prefix: WinePrefix, runtime: WineRuntime, then: (() -> Void)? = nil) {
        repairTried.insert(prefix.id)
        let waiting = Set(games.filter { $0.prefixID == prefix.id }.map(\.id))
        preparing.formUnion(waiting)
        let backend = self.backend, launcher = self.launcher
        Task.detached {
            do {
                let session = try launcher.launch(gameID: prefix.id, gameName: "prefix-\(prefix.name)",
                                                  command: try backend.repairPrefixCommand(prefix: prefix, runtime: runtime))
                session.note("\(prefix.name)'s first setup was interrupted, so parts of Windows are missing there. Alloy is completing it. This takes about a minute.")
                _ = await session.waitForExit()
                prefix.waitUntilSetupIsWritten(for: runtime)
                prefix.noteRepair(for: runtime)
            } catch {}
            await MainActor.run {
                self.preparing.subtract(waiting)
                self.refreshPrefixes()
                then?()
            }
        }
    }

    /// Runs `wineboot --update` in the environment (only Wine's own loader), then `then`. Games in it show as preparing.
    private func updateWine(in prefix: WinePrefix, runtime: WineRuntime, then: (() -> Void)? = nil) {
        wineUpdateTried.insert(prefix.id)
        let waiting = Set(games.filter { $0.prefixID == prefix.id }.map(\.id))
        preparing.formUnion(waiting)
        let backend = self.backend, launcher = self.launcher
        Task.detached {
            do {
                let session = try launcher.launch(gameID: prefix.id, gameName: "prefix-\(prefix.name)",
                                                  command: try backend.updatePrefixCommand(prefix: prefix, runtime: runtime))
                _ = await session.waitForExit()
            } catch {}
            await MainActor.run {
                self.preparing.subtract(waiting)
                then?()
            }
        }
    }

    /// Games being started through steam.exe after Steam didn't open or sign in for Alloy.
    private var steamFallback: Set<UUID> = []

    /// Steam is running in this environment, started by Alloy (for the store entry or a game it started).
    /// Steam is open in this environment: started by Alloy, or found among the Mac's processes (opened some other
    /// way, or restarted by its own update). Then games start directly with their own settings.
    /// Open means Steam's main program runs and its connection log last says it signed in: a steam.exe still at its
    /// sign-in or update screen can't pass a game on.
    func steamIsOpen(in prefix: WinePrefix) -> Bool {
        guard steamProgramRunning(in: prefix) else { return false }
        guard let log = StoreInstaller.executable(of: .steam, in: prefix)?.deletingLastPathComponent()
                .appendingPathComponent("logs/connection_log.txt"),
              let text = try? String(contentsOf: log, encoding: .utf8) else { return true }
        return SteamDirectLaunch.signedIn(connectionLog: text, since: .distantPast)
    }

    /// steam.exe itself runs in this environment, signed in or not.
    func steamProgramRunning(in prefix: WinePrefix) -> Bool {
        steamSessionOpen(in: prefix) || WineProcesses.steamIsRunning(in: prefix.path)
    }

    private func steamSessionOpen(in prefix: WinePrefix) -> Bool {
        sessions.values.contains { session in
            guard session.state.isRunning, let path = session.command.environment["WINEPREFIX"],
                  URL(fileURLWithPath: path).standardizedFileURL == prefix.path.standardizedFileURL,
                  let program = session.command.arguments.first else { return false }
            return URL(fileURLWithPath: program).lastPathComponent.lowercased() == "steam.exe"
        }
    }

    /// The game's own program, from Steam's launch settings, for a library entry that starts a game through Steam.
    func directSteamGame(_ game: Game, prefix: WinePrefix) -> (game: Game, launch: SteamAppInfo.Launch)? {
        guard GameStore.store(for: game) == .steam, StoreLibraryScanner.startsAGame(game),
              let steam = StoreInstaller.executable(of: .steam, in: prefix)?.deletingLastPathComponent() else { return nil }
        return SteamDirectLaunch.directGame(for: game, steamFolder: steam, apps: SteamAppInfoReader.apps(steamFolder: steam), prefix: prefix.path)
    }

    /// The Steam game uses Valve Anti-Cheat (Steam's category 8, "Valve Anti-Cheat enabled", in its own files).
    func usesValveAntiCheat(_ game: Game, prefix: WinePrefix) -> Bool {
        guard GameStore.store(for: game) == .steam, StoreLibraryScanner.startsAGame(game),
              let id = CoverArt.steamAppID(of: game).flatMap(UInt32.init),
              let steam = StoreInstaller.executable(of: .steam, in: prefix)?.deletingLastPathComponent() else { return false }
        return SteamAppInfoReader.apps(steamFolder: steam)[id]?.usesValveAntiCheat == true
    }

    /// Why `directSteamGame` has no answer for a Steam game, for the run's log. Nil when it has one.
    func directSteamRefusal(_ game: Game, prefix: WinePrefix) -> SteamDirectLaunch.Refusal? {
        guard GameStore.store(for: game) == .steam, StoreLibraryScanner.startsAGame(game),
              let steam = StoreInstaller.executable(of: .steam, in: prefix)?.deletingLastPathComponent() else { return nil }
        if case .failure(let refusal) = SteamDirectLaunch.directGameOrRefusal(
            for: game, steamFolder: steam, apps: SteamAppInfoReader.apps(steamFolder: steam), prefix: prefix.path) { return refusal }
        return nil
    }

    /// The game has a native macOS version on Steam, which runs better than the Windows one through Wine.
    func steamMacVersion(of game: Game) -> Bool {
        guard let id = CoverArt.steamAppID(of: game).flatMap(UInt32.init), let prefix = prefix(game.prefixID),
              let steam = StoreInstaller.executable(of: .steam, in: prefix)?.deletingLastPathComponent() else { return false }
        return SteamAppInfoReader.apps(steamFolder: steam)[id]?.hasMacVersion == true
    }

    func startLaunch(_ pending: PendingLaunch, remember: Bool) {
        var game = pending.game
        if remember { game.confirmedExecutableFingerprint = ExecutableValidator.fingerprint(of: game.executableURL) }
        game.lastPlayed = Date()
        save(game)
        let command = pending.command
        let runtime = pending.runtime, prefix = pending.prefix
        let needsDLSS = game.graphics.dlss && backend.capabilities(of: runtime).metalFXUpscaling.contains(game.graphics.backend)
        let needsVideo = VideoPlayback.needsSetup(prefix: prefix, runtime: runtime)
        // Once per environment: a crash then ends the game with a log Alloy explains, instead of Wine's debugger window.
        let needsQuietCrashes = !CrashDialog.isOff(in: prefix)
        // Once per environment: Windows' font list names the Mac fonts Alloy links into C:\Windows\Fonts, or
        // DirectWrite programs would lose them (`WindowsFontLinks`).
        let needsFontList = !WindowsFontLinks.registryIsSet(in: prefix.path)
        // Once per environment: fullscreen at the game's resolution is scaled to the screen, not a display mode change.
        let needsScaledFullscreen = !ScaledFullscreen.isOn(in: prefix)
        // When the setting and the environment differ: the pointer stays on a fullscreen game's display.
        let keepMouse = settings.keepMouseInGame
        let needsMouseSwitch = !MouseInFullscreen.isSet(keepMouse, in: prefix)
        // When the game's choice and the environment differ: games see the display's pixels, not its points. Only
        // while the environment is closed: its programs share one list of screen sizes, so a game started with the
        // other setting beside Steam would get Steam's sizes in points while drawing in pixels (`FullResolution`).
        let fullResolution = game.graphics.fullResolution
        let needsResolutionSwitch = !FullResolution.isSet(fullResolution, in: prefix) && WineServer.state(of: prefix) == .stopped
        // Once per environment that has WebView2's updater (Epic's new launcher installs it): it never ends, so steps
        // and sessions that waited for every program never finished (`EdgeUpdater`).
        let edgeUpdater = EdgeUpdater.servicesOn(in: prefix)
        let autoInstall = settings.autoInstallComponents
        let knownTraits = traits[game.id]
        let backend = self.backend, downloads = componentDownloads, scans = self.scans
        let hasSteam = StoreInstaller.executable(of: .steam, in: prefix) != nil
        guard needsDLSS || needsVideo || needsQuietCrashes || needsScaledFullscreen || needsResolutionSwitch || !edgeUpdater.isEmpty || autoInstall || hasSteam else { beginSession(game, command: command); return }
        // Set up once per environment: Windows components the game needs, video decoders for environments made before
        // their runtime had them, and for DLSS → MetalFX the NGX shim and its registry entry.
        let managed = runtime.root.standardizedFileURL.path.hasPrefix(runtimesDirectory.standardizedFileURL.path + "/")
        preparing.insert(game.id)
        Task.detached {
            if !edgeUpdater.isEmpty {
                // First, before steps that wait for every program. Not worth stopping the game for: without it the
                // updater runs as before. Wine reads the services' start when its session starts, so the session these
                // commands started has to end before the next step starts a fresh one without the updater.
                for service in edgeUpdater {
                    let session = LaunchSession(command: EdgeUpdater.turnOffCommand(service, like: command), logFile: nil)
                    if (try? session.start()) != nil { _ = session.waitUntilExit(timeout: 30) }
                }
                _ = WineServer.waitUntilStopped(prefix, timeout: 10)
            }
            if autoInstall {
                let scanned = knownTraits ?? scans.traits(forEntry: game, in: prefix)
                if knownTraits == nil, let scanned { await MainActor.run { self.traits[game.id] = scanned } }
                let traits = scanned ?? GameTraits(usage: [], machine: .x64)
                var missing = WindowsComponent.missing(for: traits, in: prefix)
                    .filter { $0 != .visualCpp || VisualCppRuntime.canInstall(in: prefix) }
                // Epic environments made before Alloy added Wine Mono for the launcher's own .NET installer.
                if GameStore.store(for: game)?.appNeedsWineMono == true, !missing.contains(.dotNet), !WineMono.isInstalled(in: prefix) {
                    missing.append(.dotNet)
                }
                if !missing.isEmpty {
                    await MainActor.run { self.componentStatus[prefix.id] = "Getting \(game.name) ready…" }
                    do {
                        try await AppModel.installComponents(missing, into: prefix, runtime: runtime, backend: backend, downloads: downloads) { status in
                            Task { @MainActor in self.componentStatus[prefix.id] = status }
                        }
                        await MainActor.run { self.finishedComponents(in: prefix) }
                    } catch {
                        // The game still starts: Wine's own stand-ins are enough for many games.
                        await MainActor.run {
                            self.componentStatus[prefix.id] = nil
                            self.report(error, title: "Some Windows components were not installed")
                        }
                    }
                }
            }
            if hasSteam {
                await AppModel.settleSteamRedist(in: prefix, runtime: runtime, backend: backend, downloads: downloads,
                                                 like: command, autoInstall: autoInstall) { status in
                    Task { @MainActor in self.componentStatus[prefix.id] = status }
                }
                await MainActor.run { self.finishedComponents(in: prefix) }
            }
            do {
                if needsVideo {
                    // Not worth stopping the game for: without it videos in menus and cutscenes stay black, as before,
                    // and Alloy tries again at the next start. (Before, a failed registration stopped every game in
                    // the environment with "Could not prepare…".)
                    do { try VideoPlayback.prepare(prefix: prefix, runtime: runtime, like: command) }
                    catch { NSLog("Alloy: videos couldn't be set up in %@: %@", prefix.name, error.localizedDescription) }
                }
                if needsQuietCrashes {
                    // Not worth stopping the game for: without it a crash shows Wine's window, as before.
                    let session = LaunchSession(command: CrashDialog.turnOffCommand(like: command), logFile: nil)
                    if (try? session.start()) != nil { _ = session.waitUntilExit(timeout: 30) }
                }
                if needsFontList, let fontList = try? WindowsFontLinks.registryCommand(like: command, prefix: prefix.path) {
                    // Not worth stopping the game for: without it DirectWrite programs miss these fonts, and Alloy
                    // tries again at the next start.
                    let session = LaunchSession(command: fontList, logFile: nil)
                    if (try? session.start()) != nil { _ = session.waitUntilExit(timeout: 30) }
                }
                if needsScaledFullscreen {
                    // Not worth stopping the game for: without it fullscreen changes the display mode, as before.
                    let session = LaunchSession(command: ScaledFullscreen.turnOnCommand(like: command), logFile: nil)
                    if (try? session.start()) != nil { _ = session.waitUntilExit(timeout: 30) }
                }
                if needsMouseSwitch {
                    let session = LaunchSession(command: MouseInFullscreen.command(on: keepMouse, like: command), logFile: nil)
                    if (try? session.start()) != nil { _ = session.waitUntilExit(timeout: 30) }
                }
                if needsResolutionSwitch {
                    // Not worth stopping the game for: without it the game sees the usual sizes, as before. Like the
                    // scaled fullscreen setting it counts from a fresh session, so the one Alloy's steps started has
                    // to end first: the game then starts a new one with it.
                    let session = LaunchSession(command: FullResolution.command(on: fullResolution, like: command), logFile: nil)
                    if (try? session.start()) != nil { _ = session.waitUntilExit(timeout: 30) }
                    WineServer.waitUntilStopped(prefix, timeout: 10)
                }
                if needsScaledFullscreen {
                    // Wine makes the screen's list of modes when its session starts and keeps it, so the setting
                    // written above only counted from the next session: the first start in every environment still
                    // got the Mac's own modes (no 800×600: Grand Theft Auto: San Andreas stopped with "can't find
                    // 800x600", 16 Dec), and in a Steam environment it waited until Steam had closed. The session
                    // Alloy's own steps started ends about three seconds after them; the game then starts a fresh one.
                    // With Steam or another game open it doesn't end, and the setting counts from the next session.
                    WineServer.waitUntilStopped(prefix, timeout: 10)
                }
                if needsDLSS {
                    let files = game.graphics.backend == .d3dMetal ? runtime.filesForD3DMetal : runtime
                    try MetalFXDLSS.installShims(from: files, into: prefix, runtimeIsManaged: managed)
                }
                if needsDLSS && !MetalFXDLSS.hasRegistryPath(prefix) {
                    let session = LaunchSession(command: MetalFXDLSS.registryCommand(like: command), logFile: nil)
                    try session.start()
                    guard session.waitUntilExit(timeout: 60) == .exited(code: 0) else {
                        throw AlloyError.launchFailed("Wine could not record where the DLSS → MetalFX shim is in \(prefix.name).")
                    }
                }
                await MainActor.run { self.preparing.remove(game.id); self.beginSession(game, command: command) }
            } catch {
                await MainActor.run { self.preparing.remove(game.id); self.report(error, title: "Could not prepare \(prefix.name) for \(game.name)") }
            }
        }
    }

    private func beginSession(_ game: Game, command: LaunchCommand) {
        // A setup program added as a game: list its environment's programs first (off the main thread), so the game it
        // installs can be offered when it ends.
        if isSetupEntry(game), programsBeforeSetup[game.id] == nil, let prefix = prefix(game.prefixID) {
            preparing.insert(game.id)
            Task.detached {
                let before = GameInstaller.executables(in: prefix)
                await MainActor.run {
                    self.preparing.remove(game.id)
                    self.programsBeforeSetup[game.id] = before
                    self.beginSession(game, command: command)
                }
            }
            return
        }
        appliedFix[game.id] = nil
        do {
            let session = try launcher.launch(gameID: game.id, gameName: game.name, command: command)
            FreezeCapture.watch(session)
            PerformanceRecord.watch(session, prefix: prefix(game.prefixID)?.path)
            let backendKind = game.graphics.backend
            let runsDX12 = runsDirectX12(game)
            if !runsDX12 {
                let id = game.id
                DirectX12Request.watch(session) { Task { @MainActor [weak self] in self?.gameAskedForDirectX12(id) } }
            }
            let store = GameStore.store(for: game)
            let started = Date()
            // Only a run that really had DLSS → MetalFX on: a crash in Compatibility mode (no DLSS there) turned the
            // setting off and said "DLSS → MetalFX turned off" for a game that never used it.
            let usedDLSS = store == nil && MetalFXDLSS.isOn(in: command.environment, backend: backendKind)
            let setup = FeedbackPolicy.setup(runtimeID: game.runtimeID, backend: backendKind.rawValue)
            // steam.exe steam://rungameid/… (Steam wasn't open) hands the game to Steam and exits at once: Alloy then
            // follows the game's own process, so the game shows as running and Play doesn't start a second copy.
            let handsOff = store == .steam && StoreLibraryScanner.startsAGame(game)
                && command.arguments.first.flatMap(WindowsProcesses.programName) == "steam.exe"
            let expected = handsOff ? prefix(game.prefixID).flatMap { directSteamGame(game, prefix: $0) }
                .flatMap { WindowsProcesses.programName($0.launch.executable) } : nil
            let usesAlloyDX12 = runsDX12 && backendKind == .dxmt
            // How a run ends: when its process does, or (Steam opened for the game) when the game closes behind Steam.
            let ended: @MainActor (LaunchState) -> Void = { [weak self] ended in
                    // steam.exe ends with code 42 when it hands over to a newer copy of itself (after an update, or a
                    // restart it asks for). That is Steam's business, not the game failing: counted as an error, it
                    // turned DLSS off, added to "keeps crashing" and showed "closed with an error (code 42)".
                    let state = SteamExit.normalised(ended, launcherIsSteam: store == .steam)
                    let ranFor = Date().timeIntervalSince(started)
                    let found = DiagnosticService.afterRun(game: game, log: session.fullLog, state: state, ranFor: ranFor, requestedGraphics: backendKind, prefix: self?.prefix(game.prefixID),
                                                               expectsEngineOutput: DiagnosticService.expectsEngineOutput(game, traits: self?.traits[game.id]),
                                                               vulkanOnly: self?.traits[game.id]?.vulkanOnly ?? false,
                                                               runtime: self?.runtime(for: game), traits: self?.traits[game.id],
                                                               displayPixels: Self.displayPixels(),
                                                               steamOverlay: self?.settings.steamOverlay ?? false)
                    self?.findings[game.id] = found
                    // A game that closed behind its starter has no exit code of its own: its log says whether it crashed.
                    let crashInLog = AlloyEngineFailures.showsCrash(found)
                    if usedDLSS, DLSSSafety.shouldTurnOff(after: state, ranFor: ranFor, crashInLog: crashInLog) {
                        self?.turnOffDLSSAfterCrash(game.id)
                    }
                    if store == nil || StoreLibraryScanner.startsAGame(game) {
                        self?.recordRun(of: game.id, ended: state, ranFor: ranFor, crashInLog: crashInLog)
                    }
                    if found.contains(where: { $0.subject == "modloader" }) {
                        self?.stopLoadingFolderModFiles(game.id, files: ModLoaderDLLs.loaded(in: session.fullLog))
                    } else if found.contains(where: { $0.title == UnrealCrash.directX12OnlyTitle || $0.subject == "message-dx11" }) {
                        // Unreal's crash file or the game's own message box: started with -dx11, it has no DirectX 11.
                        self?.letGameChooseDirectXAfterRefusal(game.id)
                    }
                    self?.offerMoreVideoMemory(for: game.id, log: session.fullLog)
                    self?.offerDotNetDesktop(for: game, findings: found)
                    self?.offerLeavingCompatibilityMode(game.id, findings: found)
                    self?.offerGameInstalledBySetup(game, ended: state)
                    self?.checkedRunEnded(game.id)
                    if store == nil || StoreLibraryScanner.startsAGame(game) {
                        let failed = AlloyEngineFailures.failed(after: state, ranFor: ranFor, findings: found)
                        if backendKind == .dxmt {
                            self?.recordAlloyEngineRun(of: game.id, failed: failed)
                        } else if !failed {
                            self?.suggestAlloyEngineAfterRun(game.id)
                        }
                    }
                    // Asked for DirectX 12 and closed before the watcher's wait was over.
                    if !runsDX12, DirectX12Request.unmet(in: session.fullLog.split(whereSeparator: \.isNewline)) {
                        self?.gameAskedForDirectX12(game.id)
                    }
                    // Games downloaded while the store app was open join the library.
                    if store != nil { self?.importStoreGames() }
                    // Steam's own browser makes a DirectX 12 device too, and its lines share a Steam run's log: a game whose
                    // files show no DirectX 12 (Age of Mythology EE, DirectX 9, 32-bit) didn't run on it.
                    let gameUsesDX12 = (self?.traits[game.id]).map { $0.usage.contains(.d3d12) } ?? true
                    if usesAlloyDX12, gameUsesDX12, DirectX12Request.ranOnAlloyEngine(log: session.fullLog),
                       store == nil || StoreLibraryScanner.startsAGame(game) {
                        self?.askAboutDirectX12Run(game, ended: state, ranFor: ranFor)
                    } else {
                        self?.offerFeedback(game, setup: setup, isStoreApp: store != nil, ended: state)
                    }
                    // Diagnostics the person agreed to send after this run, and replies that waited while it ran.
                    self?.runEndedForConversations(game.id)
            }
            track(session, id: game.id) { [weak self] session in
                // Already ended when the game closed behind Steam, which was left open (`watchGameBehindSteam`).
                if self?.runsEndedBeforeSteam.remove(ObjectIdentifier(session)) != nil { return }
                // Steam restarting itself (code 42: its update on a first start, or a restart it asked for) goes on as a
                // new copy. Wine's programs all keep the run's output open, so the run normally follows that copy by
                // itself and ends only once it has closed too ("Launcher exited… the game is still running", as in report
                // 490's log). Only a copy still open when the run ends is followed here: the game Steam was asked to
                // start, or Steam itself. Following without that check kept a Steam that had already closed shown as
                // "Starting" for 3 minutes (seen with a stand-in steam.exe, 19 Dec).
                let restarted = store == .steam && session.state == .exited(code: SteamExit.restartCode)
                if restarted, let self, let prefix = self.prefix(game.prefixID) {
                    let startsAGame = StoreLibraryScanner.startsAGame(game)
                    Task { @MainActor [weak self] in
                        let open = await Task.detached(priority: .utility) { WineProcesses.steamIsRunning(in: prefix.path) }.value
                        guard let self else { return }
                        if open, handsOff {
                            self.followSteamHandOff(game.id, prefix: prefix.path, expected: expected, ended: ended)
                        } else if open, !startsAGame {
                            self.followSteamHandOff(game.id, prefix: prefix.path, expected: "steam.exe", steamItself: true, ended: ended)
                        } else {
                            ended(session.state)
                        }
                    }
                } else if handsOff, session.state == .exited(code: 0), Date().timeIntervalSince(started) < 60,
                          let self, let prefix = self.prefix(game.prefixID) {
                    self.followSteamHandOff(game.id, prefix: prefix.path, expected: expected, ended: ended)
                } else {
                    ended(session.state)
                }
            }
            if handsOff, let prefix = prefix(game.prefixID) {
                watchGameBehindSteam(game, session: session, prefix: prefix, ended: ended)
            }
            if store == .steam, !StoreLibraryScanner.startsAGame(game), let prefix = prefix(game.prefixID) {
                watchSteamLeftovers(game.id, session: session, prefix: prefix)
            }
            warnIfStoreBlocked(game)
            if store == .steam, let prefix = prefix(game.prefixID) { watchSteamRedist(in: prefix, like: command) }
        } catch { report(error, title: "Launch failed") }
    }

    // MARK: Game reports

    /// Asks "Did the game work well?" once a game has run and closed. Not for store apps, Windows apps, or a game that
    /// never started (Alloy reports that itself).
    private func offerFeedback(_ game: Game, setup: String, isStoreApp: Bool, ended state: LaunchState) {
        if case .failed = state { return }
        // Asking about the same game again would clear anything already typed.
        guard pendingFeedback?.gameID != game.id,
              FeedbackPolicy.shouldAsk(enabled: settings.askHowGamesRan, isStoreApp: isStoreApp || game.isApp,
                                       gameID: game.id, setup: setup, memory: feedback)
        else { return }
        // An unanswered question about an earlier game moves to Messages from Alloy.
        if let earlier = pendingFeedback { keepForLater(earlier) }
        waitingQuestions.removeAll { $0.gameID == game.id }
        saveMessages()
        feedbackThanked = false
        pendingFeedback = PendingFeedback(gameID: game.id, gameName: game.name, setup: setup)
    }

    /// After every run of a DirectX 12 game on Alloy's engine (DirectX 12 there is experimental): how did it run?
    /// Asked each time, not once per game, unless the player turned game questions off in Settings.
    func askAboutDirectX12Run(_ game: Game, ended state: LaunchState, ranFor seconds: TimeInterval) {
        if case .failed = state { return }
        guard settings.askHowGamesRan, !game.isApp, pendingFeedback?.gameID != game.id else { return }
        if let earlier = pendingFeedback { keepForLater(earlier) }
        waitingQuestions.removeAll { $0.gameID == game.id }
        saveMessages()
        feedbackThanked = false
        pendingFeedback = PendingFeedback(gameID: game.id, gameName: game.name,
                                          setup: FeedbackPolicy.setup(runtimeID: game.runtimeID, backend: game.graphics.backend.rawValue),
                                          directX12: true)
    }

    /// Not Now: nothing is sent; the question waits under Messages from Alloy.
    func dismissFeedback() {
        if let pending = pendingFeedback { keepForLater(pending) }
        pendingFeedback = nil
        saveMessages()
    }

    /// Records the answer (so this game isn't asked about again on the same setup) and sends it.
    func answerFeedback(_ pending: PendingFeedback, worked: Bool, review: String?) {
        if pendingFeedback?.id == pending.id { pendingFeedback = nil }
        waitingQuestions.removeAll { $0.id == pending.id }
        saveMessages()
        feedbackThanked = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, pendingFeedback == nil else { return }
            feedbackThanked = false
        }
        FeedbackPolicy.record(gameID: pending.gameID, setup: pending.setup, in: &feedback)
        let dx12 = pending.directX12 == true
        // Flake needs to know the report is about the experimental DirectX 12 (the player is told it's sent).
        let text = dx12 && !worked ? "[DirectX 12 on Alloy's engine] " + (review ?? "") : review
        let sentReport = !worked && settings.sendDiagnosticsWhenGamesRunBadly
        var answer = GameReport(game: pending.gameName, worked: worked, review: text)
        answer.alloyVersion = Flake.displayVersion
        answer.engine = FeedbackPolicy.engineName(ofSetup: pending.setup)
        answer.sentBy = .player
        // A "no" can be answered by Flake under Messages. When diagnostics go with it, their conversation is the one.
        if !worked, !(sentReport && game(pending.gameID) != nil) {
            answer.replyKey = SupportReplies.newKey()
            answer.gameID = pending.gameID
        }
        feedback.outbox.append(answer)
        if feedback.outbox.count > FeedbackPolicy.outboxLimit {
            feedback.outbox.removeFirst(feedback.outbox.count - FeedbackPolicy.outboxLimit)
        }
        saveFeedback()
        sendQueuedFeedback()
        if sentReport, let game = game(pending.gameID) {
            // The setting is the person's yes, given during setup or in Settings; the answer goes with it.
            // Said only when the log that goes with the report shows it: a question kept for later can be answered after
            // another run (REMATCH and Colin McRae Rally reports said DirectX 12 over logs with no DirectX 12 device).
            let sentLogRanDX12 = dx12 && (traits[game.id].map { $0.usage.contains(.d3d12) } ?? true)
                && DirectX12Request.ranOnAlloyEngine(log: fullLog(for: game.id))
            let note = ["Sent automatically: the player answered that \(game.name) didn't run well." + (sentLogRanDX12 ? " It ran DirectX 12 on Alloy's engine." : ""),
                        review ?? ""].filter { !$0.isEmpty }.joined(separator: "\n\n")
            sendDiagnostics(for: game, note: note, sentBy: .automatic)
        }
        if !worked, let game = game(pending.gameID) {
            offerD3DMetalAfterBadRun(game, directX12: dx12, review: review, reportSent: sentReport)
        }
    }

    /// A short note to Flake about a game, sent like an answer (game name and the note, nothing else).
    func tellFlake(about game: Game, _ note: String) {
        var followUp = GameReport(game: game.name, worked: false, review: "[Follow-up] " + note)
        followUp.sentBy = .automatic   // Alloy writes it when the player uses a suggestion; the player didn't answer anything
        feedback.outbox.append(followUp)
        if feedback.outbox.count > FeedbackPolicy.outboxLimit {
            feedback.outbox.removeFirst(feedback.outbox.count - FeedbackPolicy.outboxLimit)
        }
        saveFeedback()
        sendQueuedFeedback()
    }

    /// Sends reports waiting in the outbox. Ones that can't be sent now (offline, server down) wait for the next answer
    /// or the next time Alloy opens.
    private func sendQueuedFeedback() {
        guard !sendingFeedback, !feedback.outbox.isEmpty else { return }
        let client = FeedbackClient(endpoint: FeedbackClient.builtInEndpoint)
        guard client.endpoint != nil else { return }
        sendingFeedback = true
        let queued = feedback.outbox
        Task { [weak self] in
            let left = await client.flush(queued) { [weak self] report, chat in
                await self?.answerOpenedConversation(report, chat: chat)
            }
            guard let self else { return }
            sendingFeedback = false
            let done = queued.count - left.count
            if done > 0, feedback.outbox.starts(with: queued.prefix(done)) { feedback.outbox.removeFirst(done) }
            saveFeedback()
            // Answers given while these were being sent go out now, unless sending is failing.
            if left.isEmpty, !feedback.outbox.isEmpty { sendQueuedFeedback() }
        }
    }

    private func saveFeedback() { try? feedbackStore.save(feedback) }

    // MARK: Steam's first-run installers

    /// Records Steam's .NET, XNA, DirectX and (once installed) Visual C++ installers as done, so Steam doesn't get
    /// stuck "Installing…" under Wine; with automatic components on, installs Wine Mono and Visual C++ first.
    nonisolated static func settleSteamRedist(in prefix: WinePrefix, runtime: WineRuntime, backend: WineBackend, downloads: URL,
                                              like command: LaunchCommand, autoInstall: Bool,
                                              progress: @escaping @Sendable (String) -> Void) async {
        let pending = SteamRedist.pending(in: prefix)
        guard !pending.isEmpty else { return }
        if autoInstall {
            let missing = SteamRedist.components(for: pending).filter {
                !$0.isInstalled(in: prefix) && ($0 != .visualCpp || VisualCppRuntime.canInstall(in: prefix))
            }
            if !missing.isEmpty {
                progress("Installing what Steam's games need…")
                try? await installComponents(missing, into: prefix, runtime: runtime, backend: backend,
                                             downloads: downloads, progress: progress)
            }
        }
        let record = SteamRedist.recordable(pending, visualCppInstalled: VisualCppRuntime.hasMicrosoftDLLs(.x64, in: prefix))
        guard !record.isEmpty else { return }
        let file = prefix.path.appendingPathComponent("drive_c/windows/temp/alloy-steam-redist.reg")
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try SteamRedist.registryFile(record).write(to: file, atomically: true, encoding: .utf8)
            let session = LaunchSession(command: VisualCppRuntime.importCommand(file: #"C:\windows\temp\alloy-steam-redist.reg"#, like: command),
                                        logFile: nil)
            try session.start()
            _ = session.waitUntilExit(timeout: 60)
        } catch {}
        try? FileManager.default.removeItem(at: file)
    }

    /// While Steam runs, games it finishes downloading get the same treatment before the user presses Play in Steam.
    private func watchSteamRedist(in prefix: WinePrefix, like command: LaunchCommand) {
        guard let steamapps = StoreInstaller.executable(of: .steam, in: prefix)?.deletingLastPathComponent()
            .appendingPathComponent("steamapps") else { return }
        let runtime = runtimes.first { $0.id == prefix.runtimeID } ?? runtimes.first
        guard let runtime else { return }
        let backend = self.backend, downloads = componentDownloads, autoInstall = settings.autoInstallComponents
        func signature() -> [String] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: steamapps.path)) ?? []
            return names.filter { $0.hasPrefix("appmanifest_") }.sorted().map { name in
                let date = (try? FileManager.default.attributesOfItem(atPath: steamapps.appendingPathComponent(name).path))?[.modificationDate] as? Date
                return "\(name)@\(date?.timeIntervalSince1970 ?? 0)"
            }
        }
        Task { @MainActor [weak self] in
            var last = signature()
            while true {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, self.isRunning(in: prefix) else { return }
                let now = signature()
                guard now != last else { continue }
                last = now
                await Task.detached {
                    await AppModel.settleSteamRedist(in: prefix, runtime: runtime, backend: backend, downloads: downloads,
                                                     like: command, autoInstall: autoInstall) { _ in }
                }.value
            }
        }
    }

    /// A game that ended badly soon after starting with DLSS → MetalFX goes back to the game's own rendering
    /// next time, and the person is told so they can turn it on again.
    /// A file in the game's folder (winmm.dll, version.dll…) showed an error and ended the game at start: the next
    /// start leaves such files out, as Alloy did before 3.0.2, and says so.
    private func stopLoadingFolderModFiles(_ id: UUID, files: [String]) {
        guard var game = game(id), game.loadsFolderModFiles else { return }
        game.loadsFolderModFiles = false
        save(game)
        let list = ModLoaderDLLs.list(files)
        alert = AlertItem(title: "\(game.name) will start without \(list) next time",
                          message: "The game's folder has \(list), put there by a mod or an add-on. It showed an error and the game closed, so Alloy has turned “\(ModLoaderDLLs.settingTitle)” off for this game. Start it again. If you need that file (a mod loader), turn it back on under Options on the game's page.")
    }

    /// Unreal said the game has no DirectX 11 and Alloy had started it with -dx11: the next start lets the game choose.
    private func letGameChooseDirectXAfterRefusal(_ id: UUID) {
        guard var game = game(id), game.graphics.forceDX11 else { return }
        game.graphics.forceDX11 = false
        save(game)
        alert = AlertItem(title: "Use DirectX 11 turned off for \(game.name)",
                          message: "The game said it only runs with DirectX 12, so next time Alloy starts it with the DirectX it chooses itself, on Alloy's engine. Start it again. If it doesn't run well there, D3DMetal is the other way to run DirectX 12 (Add D3DMetal on the game's page).")
    }

    private func turnOffDLSSAfterCrash(_ id: UUID) {
        guard var game = game(id), game.graphics.dlss else { return }
        game.graphics.dlss = false
        save(game)
        alert = AlertItem(title: "DLSS → MetalFX turned off for \(game.name)",
                          message: "The game closed unexpectedly soon after starting, so next time it runs without MetalFX standing in for DLSS. If it crashes again, the cause is something else: you can turn DLSS back on under Graphics on the game's page.")
    }

    /// Ends the game. When its launcher has already exited (Unreal Engine launchers do), the game is still
    /// running in its environment, so every process there is ended.
    func stop(_ game: Game) {
        // A store app open without a session of this Alloy: its own programs are asked to close.
        if launcher.session(for: game.id)?.state.isRunning != true, let pids = storesOpenOutside[game.id] {
            for pid in pids { kill(pid, SIGTERM) }
            storesOpenOutside[game.id] = nil
            return
        }
        if let pid = followed[game.id] {
            // Still waiting for Steam to start it (0): stopped as soon as it appears.
            stopsRequested.insert(game.id)
            if pid > 0 { kill(pid, SIGTERM) }
            return
        }
        // A game its store started (the session Alloy holds is Steam or the launcher itself), or one whose starter has
        // already exited: only the game's own programs are ended. Before, Stop ended Steam with the game, and for a
        // game behind a starter everything in the environment, other games included (17 Dec).
        if let prefix = prefix(game.prefixID), let session = launcher.session(for: game.id), session.state.isRunning,
           session.launcherHasExited || (GameStore.store(for: game) != nil && StoreLibraryScanner.startsAGame(game)),
           let folder = GameScanCache.scanned(game, in: prefix)?.folder {
            if !WineProcesses.endPrograms(in: prefix.path, under: folder).isEmpty {
                let storeStays = !session.launcherHasExited
                session.note("Stop requested: ending \(game.name)'s own programs" + (storeStays ? "; its store app stays open (press Stop again to close that too)" : ""))
                return
            }
        }
        if !launcher.stop(gameID: game.id), launcher.session(for: game.id)?.state.isRunning == true,
           let prefix = prefix(game.prefixID) {
            stopAll(in: prefix)
        }
    }

    /// Saves a backtrace of every thread in the running game's environment beside its log, then shows it in Finder.
    func saveThreadBacktraces(_ game: Game) {
        guard let session = sessions[game.id], session.state.isRunning, let log = session.logFile else { return }
        let report = FreezeCapture.reportURL(besideLog: log)
        session.note("Saving every thread’s backtrace to \(report.lastPathComponent)")
        Task.detached {
            do {
                try FreezeCapture.capture(like: session.command, to: report)
                await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([report]) }
            } catch {
                await MainActor.run { self.report(error, title: "Could not save thread backtraces") }
            }
        }
    }

    func restart(_ game: Game) {
        if followed[game.id] != nil {
            stop(game)
            Task { @MainActor [weak self] in
                while self?.followed[game.id] != nil { try? await Task.sleep(nanoseconds: 500_000_000) }
                guard let self else { return }
                self.requestLaunch(self.game(game.id) ?? game)
            }
            return
        }
        guard let session = sessions[game.id] else { requestLaunch(game); return }
        stop(game)
        Task {
            _ = await session.waitForExit()
            requestLaunch(self.game(game.id) ?? game)
        }
    }

    /// Games Steam started after steam.exe handed them on, with the pid of the game's process (0 until it appears).
    private var followed: [UUID: pid_t] = [:]
    /// Whether Alloy is following a game Steam started (it counts as running).
    func isFollowed(_ id: UUID) -> Bool { followed[id] != nil }
    /// The processes of a running game: its starter, what that started, its programs in its folder, and the game
    /// Steam started for it.
    func runningProcesses(of game: Game) -> Set<pid_t> {
        var pids: Set<pid_t> = []
        if case .running(let pid) = states[game.id] ?? .idle, pid > 0 {
            pids.insert(pid)
            if let session = sessions[game.id] { pids.formUnion(WineProcesses.gameFamily(of: pid, command: session.command)) }
        }
        if let pid = followed[game.id], pid > 0 { pids.insert(pid) }
        if let prefix = prefix(game.prefixID)?.path {
            pids.formUnion(WineProcesses.programs(in: prefix, under: game.folder, among: WineProcesses.inWineEnvironments()))
        }
        return pids
    }
    /// Games whose start has already stopped Steam's leftover helpers once (`continueLaunch`).
    private var steamLeftoversTried: Set<UUID> = []
    /// Followed games the user asked to stop.
    private var stopsRequested: Set<UUID> = []

    /// Follows the game Steam starts after `steam.exe steam://rungameid/…` exited: shown as starting for up to 90 s,
    /// then running while its process (or the next game program after it, such as a launcher's game) runs.
    /// Runs whose game closed while Steam, opened for it, stayed open: they have already ended, and their session (Steam)
    /// ending later is Steam's own business.
    private var runsEndedBeforeSteam: Set<ObjectIdentifier> = []

    /// Steam added as a game (Alloy's own, or CrossOver's steam.exe) has quit, but its web helper or service stays
    /// open and holds the run's output, so the run never ends and the next Steam can't open beside them (reports
    /// 612, 613). Once only those and Wine's own programs have been left in its environment for about ten seconds,
    /// that environment is stopped (`wineserver -k` with its WINEPREFIX), as before Steam starts again. Nothing
    /// outside the environment is touched: CrossOver's own bottles run under their own wineserver.
    private func watchSteamLeftovers(_ id: UUID, session: LaunchSession, prefix: WinePrefix) {
        guard let runtime = runtimes.first(where: { $0.id == prefix.runtimeID }) else { return }
        let command = backend.stopPrefixCommand(prefix: prefix, runtime: runtime)
        Task { @MainActor [weak self] in
            var watch = WineProcesses.SteamLeftovers()
            while true {
                try? await Task.sleep(nanoseconds: UInt64(WineProcesses.SteamLeftovers.lookInterval * 1_000_000_000))
                guard let self, session.state.isRunning, self.sessions[id] === session else { return }
                guard session.launcherHasExited else { continue }
                // Another of Alloy's runs in this environment (a game started beside Steam) keeps it as it is.
                let others = self.followed.keys.contains { self.game($0)?.prefixID == prefix.id }
                    || self.sessions.contains { key, other in
                        key != id && other.state.isRunning && other.command.environment["WINEPREFIX"].map {
                            URL(fileURLWithPath: $0).standardizedFileURL == prefix.path.standardizedFileURL } == true
                    }
                let only = others ? false
                    : await Task.detached(priority: .utility) { WineProcesses.onlySteamLeftovers(in: prefix.path) }.value
                guard watch.shouldStop(afterLook: only), session.state.isRunning, self.sessions[id] === session else { continue }
                session.note(WineProcesses.SteamLeftovers.stoppedNote)
                let stop = LaunchSession(command: command, logFile: nil)
                if (try? stop.start()) != nil { _ = await stop.waitForExit() }
                return
            }
        }
    }

    /// Steam opened for a game (Steam wasn't open) is the run's own process and stays open after the game: the run
    /// ended only when Steam was closed, and the game looked as if it were still running (a player's report). Once the game's
    /// own programs have run and been gone for ten seconds (`GameBehindSteam`), the run ends as if the game had closed
    /// by itself, Steam's process is let go (so Play starts the game again) and Steam stays open. When steam.exe only
    /// hands the game over and exits (Steam was open), its session ends at once and `followSteamHandOff` follows the
    /// game instead.
    private func watchGameBehindSteam(_ game: Game, session: LaunchSession, prefix: WinePrefix,
                                      ended: @escaping @MainActor (LaunchState) -> Void) {
        let id = game.id
        Task { @MainActor [weak self] in
            var follow = GameBehindSteam()
            while true {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, session.state.isRunning, self.sessions[id] === session else { return }
                let running = await Task.detached(priority: .utility) { () -> Bool in
                    guard let folder = GameScanCache.scanned(game, in: prefix)?.folder else { return true }
                    return !WineProcesses.programs(in: prefix.path, under: folder,
                                                   among: WineProcesses.inWineEnvironments()).isEmpty
                }.value
                guard follow.closed(afterLook: running), session.state.isRunning, self.sessions[id] === session else { continue }
                self.runsEndedBeforeSteam.insert(ObjectIdentifier(session))
                self.launcher.release(gameID: id, session: session)
                session.note(GameBehindSteam.closedNote)
                // Steam's process is no longer the game's run. Held on to, it kept the run shown as running (the
                // output refresh copies a held session's state), Play did nothing and Stop found nothing to stop
                // (21 Dec). Its log stays on the game's page.
                self.logStore.set(session.lines, for: id)
                self.sessions[id] = nil
                self.states[id] = .exited(code: 0)
                ended(.exited(code: 0))
                return
            }
        }
    }

    private func followSteamHandOff(_ id: UUID, prefix: URL, expected: String?, steamItself: Bool = false,
                                    ended: @escaping @MainActor (LaunchState) -> Void) {
        followed[id] = 0
        states[id] = .running(pid: 0)
        sessions[id]?.note(steamItself ? "Steam restarted itself (code 42, usually to finish an update); Alloy follows the new copy until it closes"
                                       : "Steam is starting the game; Alloy follows it until it closes")
        if !steamItself, sessions[id]?.fullLog.contains(SteamHandOff.notSignedInReason) == true {
            showLauncherFinding(SteamHandOff.notSignedInFinding(), for: id)
        }
        Task { @MainActor [weak self] in
            let start = Date()
            var missing = 0
            var notedWaiting = false
            while true {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, let current = self.followed[id] else { return }
                let pid = await Task.detached(priority: .utility) {
                    WineProcesses.handedOffGame(in: prefix, expected: expected)
                }.value
                if let pid {
                    missing = 0
                    if pid != current {
                        if current == 0, notedWaiting {
                            // Steam had its answer: the note on the game's page goes, and the log says so.
                            self.sessions[id]?.note(SteamHandOff.startedNote)
                            self.findings[id]?.removeAll { $0.kind == .steamWaiting }
                            if self.findings[id]?.isEmpty == true { self.findings[id] = nil }
                        }
                        self.followed[id] = pid
                        self.states[id] = .running(pid: pid)
                    }
                    if self.stopsRequested.contains(id) { kill(pid, SIGTERM) }
                    continue
                }
                // A minute without the game, with Steam open and not updating itself: it may be asking something in
                // its own window. Said once, in the run's log and with the game's findings; the wait itself is unchanged.
                if current == 0, !steamItself, !notedWaiting, !self.stopsRequested.contains(id),
                   Date().timeIntervalSince(start) >= SteamHandOff.noteAfter {
                    let updating = self.game(id)?.prefixID.flatMap { self.steamUpdates[$0] } != nil
                    let steamRunning = await Task.detached(priority: .utility) { WineProcesses.steamIsRunning(in: prefix) }.value
                    if SteamHandOff.shouldNoteWaiting(waited: Date().timeIntervalSince(start), gameAppeared: false,
                                                      steamRunning: steamRunning, steamUpdating: updating,
                                                      alreadyNoted: notedWaiting), self.followed[id] == 0 {
                        notedWaiting = true
                        self.sessions[id]?.note(SteamHandOff.waitingNote)
                        self.showLauncherFinding(SteamHandOff.waitingFinding(evidence: "[Alloy] " + SteamHandOff.waitingNote), for: id)
                    }
                }
                // Not there yet: Steam may still be opening, signing in or updating itself (up to 3 minutes), unless
                // the user stopped it meanwhile.
                if current == 0, !self.stopsRequested.contains(id), Date().timeIntervalSince(start) < 180 { continue }
                // Gone for one look isn't closed: a game's launcher ends before its game shows up, and a game
                // restarting itself is away for a few seconds. Called closed after 10 seconds without it. (One empty
                // look ended it before: "Exited normally" while the player still looked at a black screen.)
                missing += 1
                if current != 0, missing < 5, !self.stopsRequested.contains(id) { continue }
                let state: LaunchState = self.stopsRequested.contains(id) ? .terminatedBySignal(SIGTERM) : .exited(code: 0)
                self.followed[id] = nil
                self.stopsRequested.remove(id)
                self.states[id] = state
                self.sessions[id]?.note(steamItself ? (current == 0 ? "Steam didn't open again within 3 minutes of restarting itself" : "Steam closed")
                                                    : current == 0 ? "Steam didn't start the game within 3 minutes" : "The game closed")
                ended(state)
                return
            }
        }
    }

    private func track(_ session: LaunchSession, id: UUID, onExit: @escaping @MainActor (LaunchSession) -> Void) {
        sessions[id] = session
        states[id] = session.state
        if settings.rayTracingOverlay, session.state.isRunning, let game = game(id), offersRayTracing(game) {
            RayTracingOverlay.shared.show()
        }
        logStore.set(session.lines, for: id)
        findings[id] = nil
        Task {
            _ = await session.waitForExit()
            pullSessionOutput()
            onExit(session)
        }
    }

    private func pullSessionOutput() {
        var anyRunning = false
        let quiet = !NSApplication.shared.isActive && sessions.values.contains { $0.state.isRunning }
        for (id, session) in sessions {
            let state = session.state
            anyRunning = anyRunning || state.isRunning || followed[id] != nil
            if followed[id] == nil, states[id] != state { states[id] = state }
            // While a game is in front, Alloy redraws its output every 3 s instead of every 0.3 s, leaving the CPU to the game.
            if quiet && storePollTick % 10 != 0 { continue }
            if logs[id]?.last?.id != session.lines.last?.id { logStore.set(session.lines, for: id) }
        }
        if storePollTick % 10 == 0 {
            let conditions = MacConditions.current
            if macConditions != conditions { macConditions = conditions }
        }
        metricsHotKey.isEnabled = anyRunning && settings.metricsShortcut
        if storePollTick % 10 == 0 { refreshSteamUpdates(); updateSteamBackground() }
        if storePollTick % 30 == 1 { refreshStoresOpenOutside() }
        // Once the welcome steps (if any) are done and Alloy is in front, ask about save backups.
        if storePollTick % 10 == 5, settings.backupSaves == nil, !askedAboutBackups, sheet == nil, alert == nil,
           NSApplication.shared.isActive, ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_DIR"] == nil {
            askedAboutBackups = true
            askAboutSaveBackupsIfNeeded()
        }
        // About every 3 s while a store app runs or a download is shown.
        storePollTick += 1
        if storePollTick % 10 == 1, !storeDownloads.isEmpty || gameInstallStores.contains(where: { store in
            storeEntry(store).map { sessions[$0.id]?.state.isRunning == true } ?? false }) {
            refreshStoreDownloads()
        }
    }

    /// Environments whose Steam is at background priority because a game is running there.
    private var steamBackgrounded: Set<URL> = []

    /// What Steam's own updater is doing, per environment with a Steam that is updating itself (`SteamSelfUpdate`).
    @Published private(set) var steamUpdates: [UUID: SteamSelfUpdate] = [:]
    /// The longest Play waits for Steam's own update before it goes on anyway.
    static let steamUpdateWaitLimit = 2 * 3600
    private var readingSteamUpdates = false

    /// Every 3 s: reads the end of each Steam's update log (a few KB; nothing when the log is older than half an hour).
    func refreshSteamUpdates() {
        guard !readingSteamUpdates else { return }
        let prefixes = ownPrefixes
        guard !prefixes.isEmpty else { return }
        readingSteamUpdates = true
        Task.detached(priority: .utility) {
            var found: [UUID: SteamSelfUpdate] = [:]
            for prefix in prefixes {
                guard let steam = StoreInstaller.executable(of: .steam, in: prefix),
                      let state = SteamSelfUpdate.state(steamFolder: steam.deletingLastPathComponent()) else { continue }
                found[prefix.id] = state
            }
            let read = found
            await MainActor.run {
                self.readingSteamUpdates = false
                if self.steamUpdates != read { self.steamUpdates = read }
            }
        }
    }

    /// Steam's update, when this is Steam or a Steam game in an environment whose Steam is updating itself.
    func steamUpdate(for game: Game) -> SteamSelfUpdate? {
        guard let id = game.prefixID, let update = steamUpdates[id], GameStore.store(for: game) == .steam else { return nil }
        return update
    }

    /// Every 3 s: Steam's processes in an environment with a running game go to background priority (new ones too, as
    /// Steam starts helpers), and get their priority back once no game runs there or the setting is off.
    private func updateSteamBackground() {
        var playing: Set<URL> = []
        if settings.steamInBackground {
            for session in sessions.values where session.state.isRunning {
                guard let path = session.command.environment["WINEPREFIX"], let program = session.command.arguments.first,
                      let name = WindowsProcesses.programName(program), !SteamBackground.programs.contains(name) else { continue }
                playing.insert(URL(fileURLWithPath: path).standardizedFileURL)
            }
        }
        // A Steam that is downloading or unpacking its own update keeps its normal priority: background priority
        // throttles its network and disk.
        for (id, update) in steamUpdates where update.isWorking {
            if let path = prefix(id)?.path.standardizedFileURL { playing.remove(path) }
        }
        let touched = playing.union(steamBackgrounded)
        steamBackgrounded = playing
        guard !touched.isEmpty else { return }
        Task.detached(priority: .utility) {
            for prefix in touched {
                SteamBackground.setBackground(playing.contains(prefix), for: SteamBackground.processes(in: prefix))
            }
        }
    }

    #if DEBUG
    /// For the scroll timing aid: output arriving as it does while Steam or a game runs.
    func debugAppendLog(_ text: String, to id: UUID) {
        var lines = logs[id] ?? []
        lines.append(LogLine(id: lines.count, date: Date(), stream: .stdout, text: text))
        logStore.set(lines, for: id)
    }
    #endif

    func fullLog(for id: UUID) -> String { (logs[id] ?? []).map(\.text).joined(separator: "\n") }

    // MARK: Diagnostics

    /// The game's findings for a report. A game still running gets the stuck-at-start check, which otherwise only
    /// runs once it has ended.
    func reportFindings(for game: Game) -> [DiagnosticFinding] {
        let prefix = prefix(game.prefixID)
        var found = findings[game.id] ?? DiagnosticService.preflight(game: game, runtime: runtime(for: game), prefix: prefix)
        // While the game runs nothing has read its log yet: 29 of 30 reports sent mid-game said "Findings: None",
        // also where the log held lines Alloy knows (a black screen with an engine error above it, 16 Dec).
        if states[game.id]?.isRunning == true {
            var live = DiagnosticService.analyze(log: fullLog(for: game.id), exitState: nil, requestedGraphics: game.graphics.backend)
            if let runtime = runtime(for: game) { live = DiagnosticService.environmentFindings(live, runtime: runtime) }
            if traits[game.id]?.vulkanOnly == true {
                live.removeAll { [.graphicsBackendConfirmed, .graphicsBackendNotConfirmed].contains($0.kind) }
            }
            for finding in live where !found.contains(where: { $0.id == finding.id }) { found.append(finding) }
            found.sort { $0.severity != $1.severity ? $0.severity > $1.severity : $0.title < $1.title }
        }
        if states[game.id]?.isRunning == true, let started = game.lastPlayed,
           let stuck = DiagnosticService.stuckAtStart(log: fullLog(for: game.id), runningFor: Date().timeIntervalSince(started),
                                                      expectsEngineOutput: DiagnosticService.expectsEngineOutput(game, traits: traits[game.id] ?? scans.saved(for: game))),
           !found.contains(where: { $0.subject == stuck.subject }) {
            found.insert(stuck, at: 0)
        }
        return found
    }

    func exportReport(for game: Game, to url: URL) {
        let runtime = runtime(for: game)
        let report = DiagnosticReport(game: game, runtime: runtime, prefix: prefix(game.prefixID), state: states[game.id],
                                      findings: reportFindings(for: game),
                                      log: fullLog(for: game.id))
        do { try report.write(to: url) } catch { self.report(error, title: "Export failed") }
    }

    // MARK: Settings

    /// Writes the settings as they are, without what `saveSettings()` does for the Settings page (reloading the
    /// library and the components list): for one switch changed elsewhere.
    func storeSettingsQuietly() { try? settingsStore.save(settings) }

    func saveSettings() {
        do {
            try settingsStore.save(settings)
            // The components address may have changed: read again at once. (Cleared and left, Setup's engine card said
            // "Checking…" for good and the engine-update banner went away until the next day's check.)
            manifest = nil
            manifestError = nil
            loadManifest()
            library = GameLibrary(fileURL: settings.libraryLocation)
            games = library.games
            noteDamagedLibrary()
            prefixManager = PrefixManager(storageRoot: settings.prefixStorageLocation)
            refreshPrefixes()
            refreshRuntimes()
        } catch { report(error, title: "Could not save settings") }
    }

    // MARK: A damaged library file

    /// The library file was there but couldn't be read (`GameLibrary.damage`): said once, at the bottom of the window
    /// and then under Messages, with a button that shows the copy kept of it. Before, the library just came up empty
    /// and the next change wrote that over the file.
    func noteDamagedLibrary() {
        guard let damage = library.damage else { return }
        let file = damage.copy ?? library.fileURL
        show(Nudge(id: "libraryDamaged:\(file.lastPathComponent)", kind: .libraryDamaged, title: GameLibrary.Damage.title,
                   message: damage.message, action: damage.copy == nil ? "Show File in Finder" : "Show Copy in Finder",
                   filePath: file.path))
    }

    /// The person answered the message: the library as it is now is saved, so the same damage isn't reported again.
    func damagedLibraryWasSeen() {
        try? library.acknowledgeDamage()
    }

    func report(_ error: Error, title: String) {
        alert = AlertItem(title: title, message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
    }

    // MARK: Panels

    static func chooseFolder(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseFile(types: [String], prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = types.compactMap { .init(filenameExtension: $0) }
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseSaveLocation(name: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// Settings › Locations › Environment storage: moving every environment (and the games installed in them) to
/// another folder, such as an external SSD.
struct EnvironmentMoveState: Equatable {
    var destination: URL
    var needed: Int64
    var count: Int
    /// Bytes copied, once the move has started.
    var copied: Int64?
    /// What the drive check said, when the drive would make games slow (`DriveCheck`).
    var warning: String?

    var diskName: String {
        let parts = destination.pathComponents
        return parts.count > 2 && parts[1] == "Volumes" ? parts[2] : "this Mac"
    }
}

extension AppModel {
    /// Works out what would move to the folder the person chose and asks them to confirm, or says why it can't.
    func planEnvironmentMove(to chosen: URL) {
        let destination = EnvironmentStorage.destination(for: chosen)
        let storage = settings.prefixStorageLocation
        let prefixes = prefixManager.allPrefixes
        Task {
            let (needed, problem, report) = await Task.detached { () -> (Int64, EnvironmentStorage.Problem?, DriveCheck.Report?) in
                let needed = EnvironmentStorage.movingFolders(prefixes: prefixes, storage: storage)
                    .reduce(Int64(0)) { $0 + EnvironmentStorage.size(of: $1) }
                let problem = EnvironmentStorage.problem(moving: prefixes, from: storage, to: destination, needed: needed)
                // The drive is looked at too: a hard disk or a slow cable is named before any game goes there.
                return (needed, problem, problem == nil ? DriveCheck.inspect(destination) : nil)
            }.value
            let warning = report.flatMap { $0.verdict.warns
                ? DriveCheck.label($0.verdict) + ". " + DriveCheck.explanation($0.verdict, name: $0.facts.volumeName, what: "your games") : nil }
            if let problem {
                alert = AlertItem(title: "Alloy can't move its environments there", message: problem.localizedDescription)
                return
            }
            if EnvironmentStorage.movingFolders(prefixes: prefixes, storage: storage).isEmpty {
                // Nothing made yet: new environments simply go there.
                settings.prefixStorageLocation = destination
                saveSettings()
                if let warning, let report {
                    alert = AlertItem(title: "\(DriveCheck.label(report.verdict)): “\(report.facts.volumeName)”",
                                      message: String(warning.drop(while: { $0 != "." }).dropFirst(2)) + " Alloy will keep games there as you chose; you can choose another place at any time.")
                }
                return
            }
            environmentMove = EnvironmentMoveState(destination: destination, needed: needed,
                                                   count: prefixes.filter { $0.path.path.hasPrefix(storage.standardizedFileURL.path + "/") }.count,
                                                   copied: nil, warning: warning)
        }
    }

    /// Copies the environments, switches Alloy to the copies, then removes the originals.
    func moveEnvironments() {
        guard var move = environmentMove, move.copied == nil else { return }
        if let busy = prefixes.first(where: { isRunning(in: $0) }) {
            environmentMove = nil
            alert = AlertItem(title: "Close what's running first",
                              message: "Something is still running in “\(busy.name)”. Quit the game, Steam or launcher, then move the environments.")
            return
        }
        move.copied = 0
        environmentMove = move
        let storage = settings.prefixStorageLocation
        let prefixes = prefixManager.allPrefixes
        let games = self.games
        Task {
            let outcome = await Task.detached { () -> Result<EnvironmentStorage.Result, Error> in
                var last = Date.distantPast
                return Result {
                    try EnvironmentStorage.copy(prefixes: prefixes, games: games, from: storage, to: move.destination) { copied in
                        guard Date().timeIntervalSince(last) > 0.25 else { return }
                        last = Date()
                        Task { @MainActor [weak self] in self?.environmentMove?.copied = copied }
                    }
                }
            }.value
            switch outcome {
            case .failure(let error):
                environmentMove = nil
                alert = AlertItem(title: "The environments weren't moved",
                                  message: "Nothing was changed, and everything is still where it was. \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
            case .success(let result):
                for game in result.games where game != games.first(where: { $0.id == game.id }) {
                    try? library.update(game)
                }
                self.games = library.games
                settings.prefixStorageLocation = move.destination
                saveSettings()
                await Task.detached { EnvironmentStorage.removeOriginals(result, storage: storage) }.value
                environmentMove = nil
                alert = AlertItem(title: "Environments moved",
                                  message: "Alloy now keeps game environments, and the games installed in them, on \(move.diskName). Keep it connected while you play.")
            }
        }
    }
}

