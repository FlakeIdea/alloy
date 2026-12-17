import Foundation

/// The one choice a person makes about added frames for a game, shown in the game's Graphics panel as "Alloy Frame
/// Generation": off, or on in one of two ways of showing the frames. Which generator makes them is Alloy's to pick
/// (`usesGameData`), and at most one is on: two generators would add frames to added frames.
public enum FrameGenerationChoice: String, CaseIterable, Identifiable, Sendable {
    case off
    /// The made frame goes between two game frames and every picture is shown evenly spaced. Smoothest; the game's
    /// frame waits about half a frame for the made one that comes before it.
    case smooth
    /// Each game frame is shown as early as it can be. Less delay, less even motion.
    case lowDelay

    public static let title = "Alloy Frame Generation"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "Off"
        case .smooth: return "Smooth"
        case .lowDelay: return "Low delay"
        }
    }

    /// Whether this game's frames are made in the engine by Apple MetalFX from the game's own depth and motion data
    /// (Alloy Game Engine DirectX 1–12, for DirectX 12 games that ship AMD FSR 3.1), which knows how things move, instead of by Alloy's
    /// own generator (`AlloyFrameGeneration`), which measures motion in the pictures and works with any game.
    public static func usesGameData(_ graphics: GraphicsConfiguration, capabilities: BackendCapabilities?,
                                    traits: GameTraits?) -> Bool {
        capabilities?.fsrOnMetalFX.contains(graphics.backend) == true && !graphics.forceDX11Applies
            && traits?.dlss.contains(.amdFidelityFX) == true
    }

    /// The choices this game's graphics path can do, Off first.
    public static func available(for graphics: GraphicsConfiguration, capabilities: BackendCapabilities?,
                                 appleSilicon: Bool = SystemCheck.isAppleSilicon) -> [FrameGenerationChoice] {
        guard appleSilicon, AlloyFrameGeneration.applies(to: graphics.backend) else { return [.off] }
        return [.off, .smooth, .lowDelay]
    }

    /// What the game's settings amount to on this engine. A switch the engine can't do counts as off.
    public static func current(of graphics: GraphicsConfiguration, capabilities: BackendCapabilities?) -> FrameGenerationChoice {
        guard available(for: graphics, capabilities: capabilities).count > 1 else { return .off }
        let engineFrames = graphics.metalFXFrameGeneration && !graphics.forceDX11Applies
            && capabilities?.fsrOnMetalFX.contains(graphics.backend) == true
        guard engineFrames || graphics.generatedFrames else { return .off }
        return graphics.generatedFramesLowDelay ? .lowDelay : .smooth
    }

    /// A game set to Alloy Frame Generation that gets nothing from Alloy's generator, because DLSS → MetalFX is on
    /// where D3DMetal turns DLSS Frame Generation into MetalFX frames (`AlloyFrameGeneration.isActive`: two generators
    /// would add frames to added frames). Whether anything adds frames then depends on the game.
    public enum LeftToDLSS: Equatable, Sendable {
        /// The game's files contain DLSS Frame Generation the Mac can run: the game makes the extra pictures, when
        /// its own Frame Generation setting is on.
        case gameHasIt
        /// Alloy found no DLSS Frame Generation the game can use in its files (or hasn't read them): nothing adds
        /// frames. Saying "this game's DLSS Frame Generation is already adding extra pictures" here was untrue.
        case gameHasNone
    }

    /// Nil when Alloy's own generator, or the engine's, makes the frames, and when the setting is off.
    public static func leftToDLSS(_ graphics: GraphicsConfiguration, capabilities: BackendCapabilities?,
                                  traits: GameTraits?) -> LeftToDLSS? {
        guard graphics.generatedFrames, AlloyFrameGeneration.applies(to: graphics.backend),
              graphics.dlss, !graphics.forceDX11Applies,
              capabilities?.metalFXFrameGeneration.contains(graphics.backend) == true else { return nil }
        // A Streamline game won't load the Mac's DLSS files (`DLSSUsage.streamlineNote`), so it has none to use.
        let has = traits.map { $0.dlss.contains(.frameGeneration) && !$0.dlss.contains(.streamline) } ?? false
        return has ? .gameHasIt : .gameHasNone
    }

    public func apply(to graphics: inout GraphicsConfiguration, capabilities: BackendCapabilities?, traits: GameTraits?) {
        let engine = self != .off && Self.usesGameData(graphics, capabilities: capabilities, traits: traits)
        graphics.metalFXFrameGeneration = engine
        graphics.generatedFrames = self != .off && !engine
        graphics.generatedFramesLowDelay = self == .lowDelay
    }

    /// The settings with the right generator for the choice already made, or nil when they have it. A game's files
    /// may be read only after the choice was saved (a store game's are read in the background), and until then the
    /// choice is given to Alloy's own generator. Once the files show the game hands its own data to the engine, that
    /// has to move: with both on, Alloy's generator would add frames between the frames the engine already added.
    public static func reconciled(_ graphics: GraphicsConfiguration, capabilities: BackendCapabilities?,
                                  traits: GameTraits?) -> GraphicsConfiguration? {
        // Nothing is moved before both the game's files and its engine are known: either one missing reads as
        // "no game data", which would hand an engine's frames to Alloy's generator.
        guard traits != nil, capabilities != nil, graphics.generatedFrames || graphics.metalFXFrameGeneration else { return nil }
        var fixed = graphics
        (graphics.generatedFramesLowDelay ? FrameGenerationChoice.lowDelay : .smooth)
            .apply(to: &fixed, capabilities: capabilities, traits: traits)
        return fixed == graphics ? nil : fixed
    }

    /// What the game page shows under the picker, in plain words: what the choice does and who it suits, and for a
    /// game that makes its frames from its own data, what to set in the game's own settings to get it.
    public struct Explanation: Equatable, Sendable {
        /// What the chosen setting does.
        public var summary: String
        /// One line each, for the choices not yet made (shown while the setting is Off).
        public var choices: [String] = []
        /// What to set in the game's own settings menu, in order. Empty when there is nothing to set there.
        public var gameSteps: [String] = []
        /// A closing line on where the extra pictures come from.
        public var source: String?
        /// When no extra pictures are added, or they can look wrong (`FrameGenerationChoice.stops`).
        public var stops: [String] = []

        public static let gameStepsTitle = "To use it, open the game's own settings and:"
        public static let stopsTitle = "When it adds no frames, or they look wrong"

        /// Whether there is anything to show beyond the summary.
        public var hasMore: Bool { !choices.isEmpty || !gameSteps.isEmpty || source != nil || !stops.isEmpty }
    }

    /// When frame generation adds nothing, or what it adds can look wrong, as the engine decides it, so a frame
    /// counter that doesn't double, or a rough picture, has a reason a person can read. Alloy's own generator
    /// (`helpers/frame-gen/AlloyFrameGenCore.m`): only below `AlloyFrameGeneration.highestFrameRate`, and it pauses
    /// itself ("Never making a game worse"). The engine's MetalFX frames (`src/d3d12/d3d12_metalfx.cpp`): only for a
    /// picture the game handed to FSR, and not across a cut.
    public static func stops(usesGameData: Bool, displayRefreshRate: Int) -> [String] {
        if usesGameData {
            return ["In menus, maps and loading screens, and whenever the game's Upscaling isn't set to AMD FSR 3: "
                        + "the extra pictures are made from what the game hands to FSR, and there it hands over nothing.",
                    "For one picture at each scene cut or camera jump: the game says its motion starts afresh, so "
                        + "that picture is shown as it is.",
                    "Below about 40 FPS the game's pictures are far apart, so the extra ones have more to guess and "
                        + "smears around moving things are easier to see."]
        }
        let rate = displayRefreshRate > 0 ? displayRefreshRate : 60
        let highest = AlloyFrameGeneration.highestFrameRate(displayRefreshRate: rate)
        return ["While the game runs faster than about \(highest) FPS (about half of this display's \(rate) Hz). "
                    + "Each picture already gets a refresh of its own, so an extra one would have nowhere to go, and "
                    + "the game is shown as it is. To get extra pictures anyway, set the game's Frame rate cap to "
                    + "\(rate / 2) FPS.",
                "For about 20 seconds when the extra pictures made things worse: the game itself got more than a "
                    + "fifth slower, most extra pictures reached the screen too late, or the GPU reported an error. "
                    + "Then it tries again, and waits longer each time it happens again (up to about 3 minutes).",
                "While another frame generator is already adding pictures (the game's own DLSS Frame Generation), so "
                    + "they aren't added twice.",
                "Where something suddenly appears, at a scene cut, and on see-through effects and on-screen text, "
                    + "the extra picture has no motion to follow: it can look doubled or smeared for a moment."]
    }

    /// `dlssFramesActive`: the game's own DLSS Frame Generation makes the frames (`LeftToDLSS.gameHasIt`).
    /// `unavailableWithDLSS`: nothing makes them in this setup (`LeftToDLSS.gameHasNone`).
    public func explanation(usesGameData: Bool, dlssFramesActive: Bool, unavailableWithDLSS: Bool = false,
                            displayRefreshRate: Int = DisplayInfo.refreshRate()) -> Explanation {
        if self != .off && dlssFramesActive {
            return Explanation(summary: "Off for now: with DLSS on, this game's own DLSS Frame Generation makes the "
                + "extra pictures (turn Frame Generation on in the game's settings), and two at once would look worse.")
        }
        if self != .off && unavailableWithDLSS {
            return Explanation(summary: "Not adding pictures in this setup: with DLSS on, a D3DMetal game gets its "
                + "extra pictures from its own DLSS Frame Generation, and Alloy has found none in this game's files. "
                + "To use Alloy Frame Generation, turn DLSS off above.")
        }
        let source = usesGameData
            ? "In this game the extra pictures are made from the game's own information about how things move "
                + "(by Apple MetalFX), which looks cleaner than guessing from the picture."
            : "Alloy makes the extra pictures by comparing each picture with the one before it. Still experimental."
        let stops = Self.stops(usesGameData: usesGameData, displayRefreshRate: displayRefreshRate)
        // Frames made from the game's own data follow how the game presents: with its VSync setting off its frames
        // go out on the next refresh, as with Low delay. Alloy's Low delay asks for that whatever VSync is set to.
        let upscaling = "Set Upscaling (some games call it Upscale Type) to AMD FSR 3."
        let framesOn = "Turn Frame Generation on, if the game has that setting."
        switch self {
        case .off:
            return Explanation(
                summary: "Makes movement look smoother by showing one extra picture between every two the game "
                    + "draws. Works best when the game already runs at 40 FPS or more.",
                choices: ["Smooth: the smoothest picture. Best for story and exploration games.",
                          "Low delay: the game reacts faster to your mouse and keys. Best for fast action games."],
                stops: stops)
        case .smooth:
            return Explanation(
                summary: "The smoothest picture: every picture is shown evenly, one after another. The game reacts "
                    + "a tiny bit later to your mouse and keys. Best for story and exploration games.",
                gameSteps: usesGameData
                    ? [upscaling, framesOn,
                       "Keep VSync turned On. If VSync is Off, the game shows its pictures the Low delay way instead."]
                    : [],
                source: source, stops: stops)
        case .lowDelay:
            return Explanation(
                summary: "The game reacts faster to your mouse and keys. Movement is a little less even, and quick "
                    + "camera turns can look rough. Best for shooters and fast action games.",
                gameSteps: usesGameData
                    ? [upscaling, framesOn, "Leave the other settings as they are: this choice stays Low delay either way."]
                    : [],
                source: source, stops: stops)
        }
    }

    /// What the app shows each time Frame Generation is switched on.
    public struct Guide: Equatable, Sendable {
        public var howItWorks: String
        public var steps: [String]
        public var pros: [String]
        public var cons: [String]
        public var whenToTurnOff: String
        /// When it adds no frames, or they look wrong (`stops`).
        public var whenItStops: [String] = []
    }

    /// The advice for a game too slow for added frames (also given when the generator paused itself,
    /// `AlloyFrameGeneration.pauseFinding`).
    public static let aimFor40 = "Aim for 40 FPS or more before the extra pictures: lower the game's graphics settings if it runs slower."

    public static func guide(usesGameData: Bool, displayRefreshRate: Int = DisplayInfo.refreshRate()) -> Guide {
        Guide(
            howItWorks: usesGameData
                ? "Your Mac shows one extra picture between every two the game draws, so movement looks about twice "
                    + "as smooth. In this game the extra pictures are built from the game's own information about how "
                    + "everything on screen is moving, which is the cleanest way to make them."
                : "Your Mac shows one extra picture between every two the game draws, so movement looks smoother. "
                    + "Alloy builds the extra pictures by comparing each picture with the one before it, so it works "
                    + "with any game.",
            steps: (usesGameData
                ? ["Start the game and open its own graphics settings.",
                   "Set Upscaling (some games call it Upscale Type) to AMD FSR 3.",
                   "Turn the game's Frame Generation setting on, if it has one."]
                : ["Start the game: there is nothing to set in the game itself."])
                + ["Back here, choose how the pictures are shown: Smooth for story and exploration games, Low delay "
                    + "for shooters and fast action games.",
                   aimFor40],
            pros: ["Much smoother movement and camera turns.",
                   "The frame counter goes up to about double.",
                   "Costs far less than drawing real pictures at that rate."],
            cons: ["The game doesn't react any faster: your mouse and keys still follow the real pictures, and with "
                    + "Smooth they arrive a tiny bit later.",
                   "The game draws slightly fewer real pictures, because making the extra ones takes some work.",
                   "Fast movement can leave smears or shimmer around characters, thin objects and on-screen text.",
                   "Below about 40 FPS the extra pictures are easy to notice and it can feel worse than without."],
            whenToTurnOff: "If the picture looks smeared, shimmers or feels off while you play, switch Frame "
                + "Generation off here. Nothing else changes and you can turn it back on at any time.",
            whenItStops: stops(usesGameData: usesGameData, displayRefreshRate: displayRefreshRate))
    }

    /// The explanation as one paragraph, for places that show a single line of help.
    public func help(usesGameData: Bool, dlssFramesActive: Bool, unavailableWithDLSS: Bool = false) -> String {
        let text = explanation(usesGameData: usesGameData, dlssFramesActive: dlssFramesActive,
                               unavailableWithDLSS: unavailableWithDLSS)
        var parts = [text.summary] + text.choices
        if !text.gameSteps.isEmpty { parts.append(Explanation.gameStepsTitle + " " + text.gameSteps.joined(separator: " ")) }
        if let source = text.source { parts.append(source) }
        if !text.stops.isEmpty { parts.append(Explanation.stopsTitle + ": " + text.stops.joined(separator: " ")) }
        return parts.joined(separator: " ")
    }
}
