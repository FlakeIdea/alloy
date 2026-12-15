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
    case prefixRuntimeMismatch(prefix: String, created: String, requested: String)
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
            return "The executable could not be found at \(path). It may have been moved, renamed or deleted."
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
        case .prefixRuntimeMismatch(let prefix, let created, let requested):
            return "\(prefix) was created with \(created). Running it with \(requested) can corrupt it. Create a separate environment for that runtime."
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
}
