import Foundation

/// Unity games: UnityPlayer.dll beside the program, or its `<name>_Data` folder (as `GameTraits.isUnity`).
public enum UnityGame {
    public static func isUnity(program: URL, fileManager: FileManager = .default) -> Bool {
        let dir = program.deletingLastPathComponent()
        let stem = program.deletingPathExtension().lastPathComponent
        return fileManager.fileExists(atPath: dir.appendingPathComponent("UnityPlayer.dll").path)
            || fileManager.fileExists(atPath: dir.appendingPathComponent("\(stem)_Data/Managed").path)
            || fileManager.fileExists(atPath: dir.appendingPathComponent("\(stem)_Data/il2cpp_data").path)
    }

    /// Unity's DirectX 12 player asked a Direct3D 11 texture for a shared handle and got none: the picture it
    /// shares between its two devices never arrives (Timberborn: black screen with music).
    public static let sharedHandleLine = "Got null handle from IDXGIResource::GetSharedHandle"

    public static func sharedHandleFinding(_ lines: [String], gameName: String) -> DiagnosticFinding? {
        guard lines.contains(where: { $0.contains(sharedHandleLine) }) else { return nil }
        var finding = DiagnosticFinding(kind: .runtimeLimitation, severity: .error,
                                        title: "The game's DirectX 12 picture can't reach the screen",
                                        detail: "\(gameName) (a Unity game) passes its picture between DirectX 11 and DirectX 12, which Alloy's engine can't do yet, so the screen stays black.",
                                        suggestion: "Use DirectX 11: Unity games then draw everything with DirectX 11, which Alloy's engine runs well. D3DMetal also runs the DirectX 12 version.",
                                        subject: "unity-shared-handle", evidence: sharedHandleLine)
        finding.fixes = [.forceDX11, .addD3DMetal]
        return finding
    }
}
