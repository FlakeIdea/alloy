import Foundation

/// DirectX 12 on Alloy's engine needs macOS 15: the engine keeps every resource a game's shaders may touch resident
/// through a Metal residency set, which macOS 14 doesn't have. There the game ended at once (Elden Ring on macOS
/// 14.7, 16 Dec: "-[AGXG15SDevice newResidencySetWithDescriptor:error:]: unrecognized selector"). DirectX 10 and 11
/// on the engine run on macOS 14 as before. On macOS 14 Alloy turns the engine's Direct3D 12 off for the game, so a
/// game that also has DirectX 11 uses that, and one that has only DirectX 12 shows its own message instead of
/// vanishing; and Alloy doesn't choose the engine for DirectX 12 there.
public enum DirectX12OnAlloy {
    public static let minimumMacOS = 15

    public static func systemAllows(_ version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
        version.majorVersion >= minimumMacOS
    }

    /// Wine's override that leaves a program without Direct3D 12.
    public static let offOverride = "d3d12,d3d12core="

    /// The line Metal prints when the engine asks macOS 14 for a residency set.
    static let crashPattern = #"newResidencySetWithDescriptor:error:\]: unrecognized selector"#

    public static let needsNewerMacOS = "DirectX 12 on Alloy’s engine needs macOS \(minimumMacOS) or later"
}
