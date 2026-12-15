import Foundation

/// Alloy's own frame generation (`helpers/frame-gen`, built into `Alloy.app/Contents/Frameworks`): for any game, an
/// extra frame between every two the game shows, made from motion Alloy measures in the pictures themselves. It needs
/// nothing from the game, unlike DLSS Frame Generation (`FrameGeneration`), which uses the game's own motion data.
///
/// The loader (`libAlloyFrameGen.dylib`) goes into the game's Wine processes like the Metal guard and wakes only when
/// a process opens Apple's GPU driver; it then loads `libAlloyFrameGenCore.dylib` from the same folder, which wraps
/// Metal's present calls. So it works on every graphics path that ends in Metal: DXMT, D3DMetal and DXVK (MoltenVK).
/// It adds frames only while the game runs at about half the display's refresh rate or less (`highestFrameRate`),
/// where the screen has room to show them, and adds about half a frame of input delay. Off unless the person turns it
/// on for a game.
public enum AlloyFrameGeneration {
    public static let libraryName = "libAlloyFrameGen.dylib"
    public static let coreLibraryName = "libAlloyFrameGenCore.dylib"
    public static let switchVariable = "ALLOY_FRAMEGEN"
    /// Low delay (`FrameGenerationChoice.lowDelay`): each game frame shown as soon as it is drawn and the made frame
    /// predicted past it, instead of between two game frames.
    public static let lowDelayVariable = "ALLOY_FRAMEGEN_LOW_DELAY"
    /// The line the generator writes to the game's log when it starts on a game's picture.
    public static let logMarker = "[Alloy] Frame generation: on for a"

    /// The loader inside Alloy.app when the core is next to it, or nil (tests, a plain `swift build`).
    public static var bundledLibrary: URL? {
        guard let frameworks = Bundle.main.privateFrameworksURL else { return nil }
        let url = frameworks.appendingPathComponent(libraryName)
        let core = frameworks.appendingPathComponent(coreLibraryName)
        return FileManager.default.fileExists(atPath: url.path) && FileManager.default.fileExists(atPath: core.path) ? url : nil
    }

    /// Graphics paths that show their frames through Metal's present calls.
    public static func applies(to backend: GraphicsBackendKind) -> Bool { [.dxmt, .d3dMetal, .dxvk].contains(backend) }

    /// Whether a game with these settings gets Alloy's frames: turned on, a Metal graphics path, and not already
    /// getting frames from DLSS Frame Generation on MetalFX (two generators would add frames to added frames).
    public static func isActive(_ graphics: GraphicsConfiguration, capabilities: BackendCapabilities?) -> Bool {
        guard graphics.generatedFrames, applies(to: graphics.backend) else { return false }
        let dlssFrames = graphics.dlss && !graphics.forceDX11
            && capabilities?.metalFXFrameGeneration.contains(graphics.backend) == true
        // The engine's own MetalFX frames (`FrameGenerationChoice.usesGameData`): the same rule.
        let engineFrames = graphics.metalFXFrameGeneration && capabilities?.fsrOnMetalFX.contains(graphics.backend) == true
        return !dlssFrames && !engineFrames
    }

    static func insert(_ library: URL, into env: inout [String: String], lowDelay: Bool = false) {
        MetalGuard.insert(library, into: &env)
        env[switchVariable] = "1"
        if lowDelay { env[lowDelayVariable] = "1" }
    }

    /// The fastest a game can run and still get made frames: the generator adds them only while a game frame lasts
    /// more than 1.9 refreshes (`AlloyFrameGenCore.m`, "It only adds frames when the screen can show every picture
    /// for a whole refresh"). 31 FPS on 60 Hz, 63 on 120 Hz.
    public static func highestFrameRate(displayRefreshRate rate: Int) -> Int {
        max(Int(Double(rate > 0 ? rate : 60) / 1.9), 1)
    }

    public static func help(displayRefreshRate rate: Int = DisplayInfo.refreshRate()) -> String {
        "Alloy makes an extra frame between every two the game shows, from the motion it sees in the picture, so "
            + "movement looks smoother. It only adds frames while the game runs at about "
            + "\(highestFrameRate(displayRefreshRate: rate)) FPS or less on this display, and adds about half a frame "
            + "of input delay. Fast motion and see-through effects can smear a little. Experimental."
    }

    public static func note(gameName: String, displayRefreshRate rate: Int = DisplayInfo.refreshRate()) -> String {
        "Alloy frame generation is on for \(gameName): it adds a frame between every two the game shows while the "
            + "game runs at about \(highestFrameRate(displayRefreshRate: rate)) FPS or less."
    }
}
