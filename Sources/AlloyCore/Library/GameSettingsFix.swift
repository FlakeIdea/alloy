import Foundation

/// Settings a game needs in its own files before it starts on a Mac. Only the one setting is changed; the rest of the
/// file is left as the game wrote it.
public enum GameSettingsFix {
    /// Dune: Spice Wars (D4X.exe) uses OpenGL unless its options.ini says otherwise, and on a Mac its OpenGL fails at
    /// once: "unable to create an OpenGL context for your Apple M5 Pro video card. OpenGL 3.2+ is required" (macOS's
    /// OpenGL lacks what the game asks for). The file only exists after a run that got as far as the menu, so a first
    /// start can't be fixed in the game. Its DirectX driver runs on Alloy's engine; the fix players use on Steam is
    /// `Driver = DirectX` in options.ini next to D4X.exe.
    static let duneProgram = "d4x.exe"
    static let duneNote = "Dune: Spice Wars is set to DirectX in its options.ini: its OpenGL needs features macOS doesn't have."

    /// Applies the fix the program needs, if any. Returns a line for the run's log when a file was written.
    public static func apply(program: URL, fileManager: FileManager = .default) -> String? {
        guard program.lastPathComponent.lowercased() == duneProgram else { return nil }
        let file = program.deletingLastPathComponent().appendingPathComponent("options.ini")
        let old = fileManager.fileExists(atPath: file.path) ? (try? String(contentsOf: file, encoding: .utf8)) : nil
        guard let new = withDirectX(old) else { return nil }
        do { try new.write(to: file, atomically: true, encoding: .utf8) } catch { return nil }
        return duneNote
    }

    /// The options file with `Driver = DirectX`, or nil when it already says so. A missing file gets only that line.
    static func withDirectX(_ text: String?) -> String? {
        guard let text else {
            return "# Written by Alloy: on a Mac, Dune: Spice Wars runs with DirectX. Delete this file to go back to the game's defaults.\n\n# Graphics\nDriver = DirectX\n"
        }
        var lines = text.components(separatedBy: "\n")
        if let i = lines.firstIndex(where: { key(of: $0) == "driver" }) {
            let value = lines[i].split(separator: "=", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard value != "DirectX" else { return nil }
            lines[i] = "Driver = DirectX" + (lines[i].hasSuffix("\r") ? "\r" : "")
            return lines.joined(separator: "\n")
        }
        return text + (text.hasSuffix("\n") || text.isEmpty ? "" : "\n") + "Driver = DirectX\n"
    }

    private static func key(of line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.hasPrefix("#"), let eq = trimmed.firstIndex(of: "=") else { return nil }
        return trimmed[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
    }
}
