import Foundation

/// Per-game macOS window mode, read by Wine's Mac driver (`winemac.drv`, patches/wine/0022) when the game process starts.
public enum NativeGameWindowMode: String, Codable, CaseIterable, Hashable, Sendable {
    /// Wine's default behavior.
    case standard = "n"
    /// Give borderless/custom-chrome game windows a native macOS AppKit frame and green-button Fullscreen Space.
    case native = "y"
    /// Native macOS window frame plus an unconstrained cursor while windowed (cursor clipping resumes in fullscreen).
    case freeCursor = "free"

    public var label: String {
        switch self {
        case .standard: "Off (game default)"
        case .native: "Native macOS window"
        case .freeCursor: "Native window, free cursor"
        }
    }

    public var shortDescription: String {
        switch self {
        case .standard: "Let the game manage its own window frame and cursor."
        case .native: "Adds a standard macOS frame and green-button fullscreen Space for Mission Control and window managers."
        case .freeCursor: "Adds a native macOS frame and keeps the pointer free to leave the window until you enter fullscreen."
        }
    }
}

/// Reads and writes `HKCU\Software\Wine\AppDefaults\<exe>\Mac Driver\NativeGameWindow`.
///
/// Storing the setting per executable in the prefix registry means it applies when the game process starts, even when
/// launched by an already-running Steam or Epic client.
public enum NativeGameWindow {
    /// Registry value name and binary capability marker in `winemac.so`.
    public static let valueName = "NativeGameWindow"

    public static func registryKey(for executableName: String) -> String {
        #"HKCU\Software\Wine\AppDefaults\\#(executableName)\Mac Driver"#
    }

    static func userRegistrySection(for executableName: String) -> String {
        let escaped = executableName.replacingOccurrences(of: "\\", with: "\\\\")
        return "[software\\\\wine\\\\appdefaults\\\\\(escaped.lowercased())\\\\mac driver]"
    }

    /// The executable name Wine checks under `AppDefaults` for this library entry. For store games (Steam/Epic),
    /// resolves the actual game `.exe` rather than `steam.exe` when installed.
    public static func targetExecutableName(for game: Game, in prefix: WinePrefix,
                                            fileManager: FileManager = .default) -> String {
        let resolved = StoreGameProgram.game(for: game, in: prefix, fileManager: fileManager) ?? game
        return resolved.executableURL.lastPathComponent
    }

    /// True when the prefix's `user.reg` already stores `mode` for `executableName` (absent counts as `.standard`).
    public static func isSet(_ mode: NativeGameWindowMode, for executableName: String, in prefix: WinePrefix) -> Bool {
        guard let text = try? String(contentsOf: prefix.path.appendingPathComponent("user.reg"), encoding: .utf8) else {
            return mode == .standard
        }
        return isSet(mode, for: executableName, userRegistry: text)
    }

    static func isSet(_ mode: NativeGameWindowMode, for executableName: String, userRegistry text: String) -> Bool {
        read(for: executableName, userRegistry: text) == mode
    }

    static func read(for executableName: String, userRegistry text: String) -> NativeGameWindowMode {
        let section = userRegistrySection(for: executableName)
        let prefix = "\"\(valueName.lowercased())\"="
        var inKey = false
        var found: NativeGameWindowMode = .standard
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") {
                inKey = trimmed.lowercased().hasPrefix(section)
            } else if inKey && trimmed.lowercased().hasPrefix(prefix) {
                let raw = trimmed.dropFirst(prefix.count).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                found = NativeGameWindowMode(rawValue: raw.lowercased()) ?? .standard
            }
        }
        return found
    }

    /// `wine reg add` in the game's environment, with the game's own environment variables.
    public static func command(mode: NativeGameWindowMode, for executableName: String,
                               like launch: LaunchCommand) -> LaunchCommand {
        LaunchCommand(executable: launch.executable,
                      arguments: ["reg", "add", registryKey(for: executableName),
                                  "/v", valueName, "/t", "REG_SZ", "/d", mode.rawValue, "/f"],
                      environment: launch.environment)
    }
}
