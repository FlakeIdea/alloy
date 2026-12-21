import Foundation

/// The engine's settings for one game, as a file, for when they don't fit in `DXMT_CONFIG`.
///
/// The engine reads `DXMT_CONFIG` into a 260-character buffer, and a longer value comes back empty: every setting in it
/// (video memory, shader model, frame generation, the frame-rate cap…) was then dropped without a word. A game with
/// several options on is past 260. The engine also reads a settings file named by `DXMT_CONFIG_FILE`, one setting per
/// line, with no such limit, so long settings go there.
public enum EngineSettingsFile {
    /// Longest `DXMT_CONFIG` the released engines read whole (their buffer is 260 characters, with the end mark).
    public static let longestLine = 250
    public static let variable = "DXMT_CONFIG_FILE"

    public static func fileName(gameID: UUID) -> String { "alloy-engine-\(gameID.uuidString).conf" }

    /// Writes the settings into the environment's Windows temp folder and returns the file's Windows path; nil when it
    /// can't be written (the caller then passes the line as before).
    public static func write(_ settings: [String], gameID: UUID, prefix: URL, fileManager: FileManager = .default) -> String? {
        let temp = prefix.appendingPathComponent("drive_c/windows/temp", isDirectory: true)
        // Not through a link, which could lead out of the environment.
        if (try? fileManager.attributesOfItem(atPath: temp.path))?[.type] as? FileAttributeType == .typeSymbolicLink { return nil }
        do {
            try fileManager.createDirectory(at: temp, withIntermediateDirectories: true)
            let name = fileName(gameID: gameID)
            let text = settings.map { $0.replacingOccurrences(of: "=", with: " = ", options: [], range: $0.range(of: "=")) }
                .joined(separator: "\n") + "\n"
            try Data(text.utf8).write(to: temp.appendingPathComponent(name), options: .atomic)
            return #"C:\windows\temp\"# + name
        } catch { return nil }
    }
}
