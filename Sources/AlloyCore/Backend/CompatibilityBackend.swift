import Foundation

/// A fully resolved process invocation. Executed with `Process` directly, never through a shell.
public struct LaunchCommand: Equatable, Sendable {
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]
    public var workingDirectory: URL?
    /// A game: the session lasts until every process that inherited its output has exited, not just the
    /// launcher. Unreal Engine launchers start the real game and exit at once.
    public var waitsForChildProcesses: Bool
    /// Plain-English notes about how this start differs from the game's settings, written to the session log.
    public var notes: [String] = []
    /// The game's output goes to files that Alloy reads as they grow, instead of pipes, and the end of the session is
    /// seen on a pipe given as its input. Electron's Node.js (Electron 45, Node 24) stops at its first write to a pipe
    /// under Wine ("open EBADF", or a silent hang), but writes to a file normally (`ChromiumGame`).
    public var outputToFiles = false

    public init(executable: URL, arguments: [String], environment: [String: String] = [:], workingDirectory: URL? = nil,
                waitsForChildProcesses: Bool = false) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.workingDirectory = workingDirectory
        self.waitsForChildProcesses = waitsForChildProcesses
    }
}

public enum LogLevel: String, Codable, CaseIterable, Sendable {
    case errors
    case standard
    case verbose

    /// Value for `WINEDEBUG`. Verbose adds DLL-load tracing, useful for missing-DLL diagnosis but slow.
    public var wineDebug: String {
        switch self {
        // trace+msgbox: Wine then writes the text of every message box a program shows, which is how a game says
        // why it won't start ("No compatible graphics device found", "DirectX 12 is not supported on your system").
        // Before, those words never reached the log and such exits stayed unexplained (`DiagnosticService.gameMessage`).
        case .errors: return "-all,err+all,trace+msgbox"
        case .standard: return "fixme-all,trace+msgbox"
        case .verbose: return "fixme-all,trace+msgbox,+loaddll,+seh"
        }
    }

    public var displayName: String {
        switch self {
        case .errors: return "Errors only"
        case .standard: return "Standard"
        case .verbose: return "Verbose (slower)"
        }
    }
}

public struct LaunchOptions: Sendable {
    public var logLevel: LogLevel
    /// Refresh rate of the main display, for `FrameRateCap.displayMaximum`.
    public var displayRefreshRate: Int
    /// The largest display's pixels (`DisplayInfo.largestPixelSize`): the engine's upscaling stops there.
    public var largestDisplayPixels: DisplayInfo.PixelSize? = DisplayInfo.largestPixelSize()
    /// Load the Metal performance HUD in every game, so the metrics shortcut can show it (`MetricsHUD`).
    public var loadMetricsHUD: Bool
    /// Alloy's folder for this game's DXMT shaders (`ShaderCache`), used unless the game sets its own path.
    public var shaderCacheDirectory: URL?
    /// Alloy's Metal guard, loaded into games on D3DMetal (`MetalGuard`); nil to leave it out.
    public var metalGuardLibrary: URL?
    /// Steam's in-game overlay; off unless the person turns it on (`AppSettings.steamOverlay`).
    public var steamOverlay: Bool
    /// Alloy's frame generation loader, for games that have it on (`AlloyFrameGeneration`) and to name the engine in the
    /// Metal HUD wherever the HUD is loaded (`MetricsHUD.engineName`); nil where there is none.
    public var frameGenerationLibrary: URL?
    /// cnc-ddraw for DirectDraw games (`CncDDraw`); nil where there is none.
    public var cncDDrawFolder: URL?
    /// Whether the game ships NVIDIA DLSS (`DLSSUsage`); nil when Alloy hasn't looked. Only such a game is told it has
    /// an NVIDIA GPU: games without DLSS then take NVIDIA-only paths (NVAPI calls, vendor checks) that crash on a Mac.
    public var gameShipsDLSS: Bool?
    /// The game's own program when the entry starts it through a store (the entry's program is then the store's,
    /// `GameScanCache.scanned`); nil when it is the entry's program or isn't known. Rules that go by a game's program
    /// name (`ReportedGraphicsCard`) use it.
    public var gameProgram: URL?
    /// Whether this macOS has what the engine's own Direct3D 12 needs (`DirectX12OnAlloy`).
    public var directX12OnEngine: Bool = DirectX12OnAlloy.systemAllows()
    /// A test run the person asked for with advanced diagnostics on: Apple's graphics checks and extra error logging
    /// (`AdvancedDiagnostics.checkedRunEnvironment`). Slower than normal play.
    public var checkedRun = false
    public init(logLevel: LogLevel = .standard, displayRefreshRate: Int = DisplayInfo.refreshRate(), loadMetricsHUD: Bool = false,
                shaderCacheDirectory: URL? = nil, metalGuardLibrary: URL? = MetalGuard.bundledLibrary, steamOverlay: Bool = false,
                frameGenerationLibrary: URL? = AlloyFrameGeneration.bundledLibrary, cncDDrawFolder: URL? = CncDDraw.bundledFolder,
                gameShipsDLSS: Bool? = nil, checkedRun: Bool = false) {
        self.checkedRun = checkedRun
        self.gameShipsDLSS = gameShipsDLSS
        self.cncDDrawFolder = cncDDrawFolder
        self.frameGenerationLibrary = frameGenerationLibrary
        self.steamOverlay = steamOverlay
        self.logLevel = logLevel
        self.displayRefreshRate = displayRefreshRate
        self.loadMetricsHUD = loadMetricsHUD
        self.shaderCacheDirectory = shaderCacheDirectory
        self.metalGuardLibrary = metalGuardLibrary
    }
}

/// Abstraction over a family of compatibility runtimes, so the UI does not depend on one Wine distribution.
public protocol CompatibilityBackend: Sendable {
    var id: String { get }
    var displayName: String { get }
    func discoverRuntimes() -> [WineRuntime]
    func capabilities(of runtime: WineRuntime) -> BackendCapabilities
    func initializePrefixCommand(prefix: WinePrefix, runtime: WineRuntime) throws -> LaunchCommand
    func updatePrefixCommand(prefix: WinePrefix, runtime: WineRuntime) throws -> LaunchCommand
    func stopPrefixCommand(prefix: WinePrefix, runtime: WineRuntime) -> LaunchCommand
    func launchCommand(for game: Game, prefix: WinePrefix, runtime: WineRuntime, options: LaunchOptions) throws -> LaunchCommand
}
