import Foundation

/// Errors surfaced to the user. Every case carries enough context to explain what to do next.
public enum AlloyError: Error, LocalizedError, Equatable, Sendable {
    case executableNotFound(path: String)
    case executableOutsideGameFolder(path: String)
    case notAWindowsExecutable(path: String)
    case unsupportedExecutableArchitecture(String)
    case runtimeUnavailable(String)
    /// The environment is on the game engine that came before Alloy 3.0 (`EngineRequirement`).
    case oldEngine
    case prefixNotFound
    case prefixNotInitialized(name: String)
    /// Only the environment's and the engine's names: the engine it was made with is known here only by its folder,
    /// which held the person's home folder path. Play asks first (`EngineChange`); this is the check behind it.
    case prefixRuntimeMismatch(prefix: String, requested: String)
    case invalidEnvironmentKey(String)
    case blockedEnvironmentKey(String)
    case graphicsBackendUnavailable(backend: String, reason: String)
    case launchFailed(String)
    /// A download or its check failed; the text is a whole sentence.
    case downloadFailed(String)
    case alreadyRunning
    case persistenceFailed(String)

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let path):
            return Self.missingExecutableText(path: path)
        case .executableOutsideGameFolder(let path):
            return "The executable \(path) is outside the game folder. Choose an executable inside the selected folder."
        case .notAWindowsExecutable(let path):
            return "\(path) is not a Windows executable (no valid PE header)."
        case .unsupportedExecutableArchitecture(let arch):
            return "This executable targets \(arch), which Wine on macOS cannot run."
        case .oldEngine:
            return "This environment is on Alloy's older game engine, which Alloy 3.0 doesn't use. Install the new game engine (Alloy Game Engine DirectX 1–12) in Setup, then press Play: Alloy moves the environment to it with its games and saves."
        case .runtimeUnavailable(let detail):
            return "No usable Wine runtime: \(detail)"
        case .prefixNotFound:
            return "The compatibility environment (prefix) for this game no longer exists."
        case .prefixNotInitialized(let name):
            return "The environment \(name) isn’t set up yet. Alloy sets it up when a game starts in it."
        case .prefixRuntimeMismatch(let prefix, let requested):
            return "\(prefix) was made with another game engine, and running it with \(requested) can break it, so Alloy didn't. Press Play on the game to choose whether to move the environment to \(requested) anyway."
        case .invalidEnvironmentKey(let key):
            return "“\(key)” is not a valid environment variable name."
        case .blockedEnvironmentKey(let key):
            return "“\(key)” is blocked for security reasons."
        case .graphicsBackendUnavailable(let backend, let reason):
            return "\(backend) cannot be used: \(reason)"
        case .launchFailed(let detail):
            return "Launch failed: \(detail)"
        case .downloadFailed(let detail):
            return detail
        case .alreadyRunning:
            return "This game is already running."
        case .persistenceFailed(let detail):
            return "Could not save data: \(detail)"
        }
    }

    /// "Moved, renamed or deleted" was said for a game on an external drive that just wasn't plugged in, and for one
    /// on a drive macOS doesn't let Alloy read (a God of War report on 17 December: the file was on a drive under
    /// /Volumes). Those are said as what they are.
    public static func missingExecutableText(path: String, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                                             canList: (String) -> Bool = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) != nil }) -> String {
        let parts = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        if parts.count > 3, parts[1] == "Volumes" {
            let drive = "/Volumes/\(parts[2])"
            if !exists(drive) {
                return "The drive “\(parts[2])” isn't connected, so \(parts[parts.count - 1]) can't be found. Connect the drive and press Play again."
            }
            if !canList(drive) {
                return "macOS isn't letting Alloy read the drive “\(parts[2])”, so \(parts[parts.count - 1]) can't be found. Allow it in System Settings > Privacy & Security > Files and Folders > Alloy > Removable Volumes, then press Play again."
            }
        }
        // A store's app that its own update removed (Epic's new launcher can replace the old one, GitHub issue 4).
        if let store = GameStore.allCases.first(where: { $0.executableNames.contains(URL(fileURLWithPath: path).lastPathComponent.lowercased()) }) {
            return "\(store.displayName) isn't where it was installed any more: its own update may have moved or removed it. Install it again from its tile under Stores."
        }
        return "The executable could not be found at \(path). It may have been moved, renamed or deleted."
    }
}
