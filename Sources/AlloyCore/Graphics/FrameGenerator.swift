import Foundation

/// What makes the frames the engine adds between a game's own, for a game that hands the engine its motion data
/// (`FrameGenerationChoice.usesGameData`) on an engine with its own Direct3D 12 (`RuntimeInfo.hasDXMTD3D12`).
/// Both use the same data from the game; they differ in who draws the in-between picture.
public enum FrameGenerator: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The engine's own pass over the game's motion data. The default: it costs less of the game's own frame rate
    /// (about 56 against 44 rendered FPS in Hogwarts Legacy on an M4).
    case alloy
    /// Apple's MetalFX frame interpolator, part of macOS.
    case metalFX

    public var id: String { rawValue }
    public static let title = "Frames made by"
    public static let automatic = FrameGenerator.alloy

    public var displayName: String {
        switch self {
        case .alloy: return "Alloy"
        case .metalFX: return "Apple MetalFX"
        }
    }

    public static let help = "Who draws the added frames. Alloy: the engine draws them itself, which takes less away "
        + "from the game's own frame rate, so it is the usual choice. Apple MetalFX: the frame maker built into macOS "
        + "draws them; it costs more of the game's frame rate, and some people prefer how it handles fast motion. "
        + "Try both in a busy scene and keep the one that looks better to you. Takes effect the next time the game starts."

    /// Whether the engine is told to draw the frames itself.
    public static func engineDrawsItsOwn(_ chosen: FrameGenerator?) -> Bool { (chosen ?? automatic) == .alloy }
}
