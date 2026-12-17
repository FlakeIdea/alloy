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
        let dlssFrames = graphics.dlss && !graphics.forceDX11Applies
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

    /// The generator pausing itself during a run, as it writes it to the game's log ("Never making a game worse",
    /// `helpers/frame-gen/AlloyFrameGenCore.m`): "[Alloy] Frame generation: paused for 20 s: " and one of three
    /// reasons. Nothing told the person; the line was only in the log.
    public struct Pauses: Equatable, Sendable {
        /// "the game ran slower with it (41.3 fps, 55.2 without)"
        public var slower = 0
        /// "only 38% of the made frames reached the screen"
        public var lost = 0
        /// "the GPU reported an error in its work"
        public var gpuError = 0
        /// The last such line, for the finding's evidence.
        public var last = ""

        public var count: Int { slower + lost + gpuError }
    }

    static let pauseMarker = "[Alloy] Frame generation: paused for "

    /// How often, and why, the generator paused itself in a log; nil when it never did.
    public static func pauses<Lines: Sequence>(in lines: Lines) -> Pauses? where Lines.Element: StringProtocol {
        var found = Pauses()
        for line in lines {
            guard let marker = line.range(of: pauseMarker) else { continue }
            let reason = line[marker.upperBound...]
            if reason.contains("the game ran slower with it") { found.slower += 1 }
            else if reason.contains("of the made frames reached the screen") { found.lost += 1 }
            else if reason.contains("the GPU reported an error in its work") { found.gpuError += 1 }
            else { continue }
            found.last = String(line)
        }
        return found.count > 0 ? found : nil
    }

    /// The pauses as a note for the game's page and its diagnostic report: what happened, in the generator's own
    /// words, and the advice the Frame Generation help already gives.
    public static func pauseFinding(_ pauses: Pauses) -> DiagnosticFinding {
        func times(_ n: Int) -> String { n == 1 ? "1 time" : "\(n) times" }
        var reasons: [String] = []
        if pauses.slower > 0 { reasons.append("\(times(pauses.slower)) the game ran slower with it") }
        if pauses.lost > 0 { reasons.append("\(times(pauses.lost)) only some of the made frames reached the screen") }
        if pauses.gpuError > 0 { reasons.append("\(times(pauses.gpuError)) the GPU reported an error in its work") }
        return DiagnosticFinding(
            kind: .frameGenerationPaused, severity: .info,
            title: "Alloy Frame Generation paused itself \(times(pauses.count))",
            detail: "It stopped adding pictures for a while because it would have slowed the game: "
                + reasons.joined(separator: "; ") + ". Each time it rests, tries again, and waits longer when it "
                + "happens again (up to about 3 minutes). While it rests, the game is shown as it is.",
            suggestion: FrameGenerationChoice.aimFor40 + " If it keeps pausing, switch Alloy Frame Generation off on "
                + "the game's page: nothing else changes and you can turn it back on at any time.",
            subject: "framegen-paused", evidence: pauses.last)
    }

    public static func note(gameName: String, displayRefreshRate rate: Int = DisplayInfo.refreshRate()) -> String {
        "Alloy frame generation is on for \(gameName): it adds a frame between every two the game shows while the "
            + "game runs at about \(highestFrameRate(displayRefreshRate: rate)) FPS or less."
    }
}
