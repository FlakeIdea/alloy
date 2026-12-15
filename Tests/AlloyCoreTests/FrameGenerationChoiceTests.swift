import Foundation
import Testing
@testable import AlloyCore

@Suite struct FrameGenerationChoiceTests {
    func caps(fsr: Bool) -> BackendCapabilities {
        var caps = BackendCapabilities(graphics: [:], syncModes: [.default], supportsMetalHUD: true,
                                       supportsAVXAdvertisement: false, notes: [])
        if fsr { caps.fsrOnMetalFX = [.dxmt] }
        return caps
    }

    let fsrGame = GameTraits(usage: [.d3d12], machine: .x64, dlss: [.amdFidelityFX])
    let plainGame = GameTraits(usage: [.d3d12], machine: .x64)

    @Test func smoothAndLowDelayAreOfferedOnMetalPaths() {
        var graphics = GraphicsConfiguration()
        graphics.backend = .dxmt
        #expect(FrameGenerationChoice.available(for: graphics, capabilities: caps(fsr: true), appleSilicon: true) == [.off, .smooth, .lowDelay])
        #expect(FrameGenerationChoice.available(for: graphics, capabilities: caps(fsr: false), appleSilicon: true) == [.off, .smooth, .lowDelay])
        #expect(FrameGenerationChoice.available(for: graphics, capabilities: caps(fsr: true), appleSilicon: false) == [.off])
        graphics.backend = .d3dMetal
        #expect(FrameGenerationChoice.available(for: graphics, capabilities: caps(fsr: false), appleSilicon: true) == [.off, .smooth, .lowDelay])
        // Compatibility mode shows frames through OpenGL: nothing to offer.
        graphics.backend = .wined3dOpenGL
        #expect(FrameGenerationChoice.available(for: graphics, capabilities: caps(fsr: true), appleSilicon: true) == [.off])
        #expect(FrameGenerationChoice.title == "Alloy Frame Generation")
        #expect(FrameGenerationChoice.allCases.map(\.displayName) == ["Off", "Smooth", "Low delay"])
    }

    /// One generator at a time: the engine's (MetalFX, from the game's own data) where the engine runs the game's
    /// FSR 3.1 and the game ships it, Alloy's own everywhere else.
    @Test func theGeneratorFollowsTheGameAndItsEngine() {
        var graphics = GraphicsConfiguration()
        graphics.backend = .dxmt
        FrameGenerationChoice.smooth.apply(to: &graphics, capabilities: caps(fsr: true), traits: fsrGame)
        #expect(graphics.metalFXFrameGeneration && !graphics.generatedFrames && !graphics.generatedFramesLowDelay)
        FrameGenerationChoice.lowDelay.apply(to: &graphics, capabilities: caps(fsr: true), traits: fsrGame)
        #expect(graphics.metalFXFrameGeneration && !graphics.generatedFrames && graphics.generatedFramesLowDelay)
        // A game without FSR 3.1, an engine without the stand-in, a game not looked at yet, DirectX 11 forced: Alloy's own.
        for (capabilities, traits) in [(caps(fsr: true), plainGame), (caps(fsr: false), fsrGame), (caps(fsr: true), GameTraits?.none)] {
            FrameGenerationChoice.smooth.apply(to: &graphics, capabilities: capabilities, traits: traits)
            #expect(!graphics.metalFXFrameGeneration && graphics.generatedFrames && !graphics.generatedFramesLowDelay)
        }
        graphics.forceDX11 = true
        FrameGenerationChoice.lowDelay.apply(to: &graphics, capabilities: caps(fsr: true), traits: fsrGame)
        #expect(!graphics.metalFXFrameGeneration && graphics.generatedFrames && graphics.generatedFramesLowDelay)
        FrameGenerationChoice.off.apply(to: &graphics, capabilities: caps(fsr: true), traits: fsrGame)
        #expect(!graphics.generatedFrames && !graphics.metalFXFrameGeneration && !graphics.generatedFramesLowDelay)
    }

    @Test func theChoiceIsReadBackFromTheSettings() {
        guard SystemCheck.isAppleSilicon else { return }
        var graphics = GraphicsConfiguration()
        graphics.backend = .dxmt
        for choice in FrameGenerationChoice.allCases {
            for traits in [fsrGame, plainGame] {
                choice.apply(to: &graphics, capabilities: caps(fsr: true), traits: traits)
                #expect(FrameGenerationChoice.current(of: graphics, capabilities: caps(fsr: true)) == choice)
            }
        }
        // A switch the engine can't do counts as off.
        graphics = GraphicsConfiguration(backend: .dxmt, metalFXFrameGeneration: true)
        #expect(FrameGenerationChoice.current(of: graphics, capabilities: caps(fsr: true)) == .smooth)
        #expect(FrameGenerationChoice.current(of: graphics, capabilities: caps(fsr: false)) == .off)
        // Alloy's own frames stay off while the engine's are on.
        graphics.generatedFrames = true
        #expect(!AlloyFrameGeneration.isActive(graphics, capabilities: caps(fsr: true)))
        #expect(AlloyFrameGeneration.isActive(graphics, capabilities: caps(fsr: false)))
    }

    /// A store game's files are read after its settings were saved: the choice then moves to the right generator.
    @Test func aSavedChoiceMovesToTheGeneratorTheGameCallsFor() throws {
        var graphics = GraphicsConfiguration()
        graphics.backend = .dxmt
        // Saved before the files were read: Alloy's own generator, Smooth.
        FrameGenerationChoice.smooth.apply(to: &graphics, capabilities: caps(fsr: true), traits: nil)
        #expect(graphics.generatedFrames && !graphics.metalFXFrameGeneration)
        // Not moved while the files or the engine are unknown.
        #expect(FrameGenerationChoice.reconciled(graphics, capabilities: caps(fsr: true), traits: nil) == nil)
        #expect(FrameGenerationChoice.reconciled(graphics, capabilities: nil, traits: fsrGame) == nil)
        // The game hands its own data to the engine: the engine makes the frames, and Alloy's generator is off.
        let fixed = try #require(FrameGenerationChoice.reconciled(graphics, capabilities: caps(fsr: true), traits: fsrGame))
        #expect(fixed.metalFXFrameGeneration && !fixed.generatedFrames && !fixed.generatedFramesLowDelay)
        #expect(!AlloyFrameGeneration.isActive(fixed, capabilities: caps(fsr: true)))
        #expect(FrameGenerationChoice.current(of: fixed, capabilities: caps(fsr: true)) == .smooth)
        // Already right, a game without that data, or Off: left as they are.
        #expect(FrameGenerationChoice.reconciled(fixed, capabilities: caps(fsr: true), traits: fsrGame) == nil)
        #expect(FrameGenerationChoice.reconciled(graphics, capabilities: caps(fsr: true), traits: plainGame) == nil)
        #expect(FrameGenerationChoice.reconciled(GraphicsConfiguration(), capabilities: caps(fsr: true), traits: fsrGame) == nil)
        // Low delay stays Low delay.
        var low = graphics
        low.generatedFramesLowDelay = true
        let fixedLow = try #require(FrameGenerationChoice.reconciled(low, capabilities: caps(fsr: true), traits: fsrGame))
        #expect(fixedLow.metalFXFrameGeneration && fixedLow.generatedFramesLowDelay)
    }

    @Test func theHelpSaysWhoMakesTheFrames() {
        #expect(FrameGenerationChoice.smooth.help(usesGameData: true, dlssFramesActive: false).contains("MetalFX"))
        #expect(!FrameGenerationChoice.smooth.help(usesGameData: false, dlssFramesActive: false).contains("MetalFX"))
        #expect(FrameGenerationChoice.lowDelay.help(usesGameData: false, dlssFramesActive: false).contains("reacts faster"))
        #expect(FrameGenerationChoice.lowDelay.help(usesGameData: false, dlssFramesActive: true).hasPrefix("Off for now"))
    }

    @Test func aGameThatMakesItsOwnFramesGetsStepsForItsOwnSettings() {
        let smooth = FrameGenerationChoice.smooth.explanation(usesGameData: true, dlssFramesActive: false)
        // Frames from the game's own data follow the game's VSync setting, so Smooth says to keep it on.
        #expect(smooth.gameSteps.count == 3)
        #expect(smooth.gameSteps[0].contains("AMD FSR 3"))
        #expect(smooth.gameSteps[2].contains("VSync turned On"))
        // Low delay holds whatever VSync is, so it does not send anyone to that setting.
        let low = FrameGenerationChoice.lowDelay.explanation(usesGameData: true, dlssFramesActive: false)
        #expect(low.gameSteps.count == 3 && !low.gameSteps.joined().contains("VSync"))
        // Alloy's own frames need nothing set in the game.
        #expect(FrameGenerationChoice.smooth.explanation(usesGameData: false, dlssFramesActive: false).gameSteps.isEmpty)
        #expect(FrameGenerationChoice.lowDelay.explanation(usesGameData: false, dlssFramesActive: false).gameSteps.isEmpty)
        // Off explains both choices in a line each and asks for nothing in the game.
        let off = FrameGenerationChoice.off.explanation(usesGameData: true, dlssFramesActive: false)
        #expect(off.choices.count == 2 && off.gameSteps.isEmpty && off.source == nil)
    }

    @Test func theSettingsSurviveSavingAndOlderFilesReadAsOff() throws {
        var graphics = GraphicsConfiguration()
        graphics.metalFXFrameGeneration = true
        graphics.generatedFramesLowDelay = true
        let saved = try JSONEncoder().encode(graphics)
        let read = try JSONDecoder().decode(GraphicsConfiguration.self, from: saved)
        #expect(read.metalFXFrameGeneration && read.generatedFramesLowDelay)
        var object = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        object.removeValue(forKey: "metalFXFrameGeneration")
        object.removeValue(forKey: "generatedFramesLowDelay")
        let older = try JSONDecoder().decode(GraphicsConfiguration.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(!older.metalFXFrameGeneration && !older.generatedFramesLowDelay)
    }

    /// The figure people read is the generator's own limit (a frame longer than 1.9 refreshes), for this display.
    @Test func framesAreAddedOnlyBelowAboutHalfTheRefreshRate() {
        #expect(AlloyFrameGeneration.highestFrameRate(displayRefreshRate: 60) == 31)
        #expect(AlloyFrameGeneration.highestFrameRate(displayRefreshRate: 120) == 63)
        #expect(AlloyFrameGeneration.highestFrameRate(displayRefreshRate: 0) == 31)
        let at120 = FrameGenerationChoice.stops(usesGameData: false, displayRefreshRate: 120)
        #expect(at120.first?.contains("63 FPS") == true && at120.first?.contains("120 Hz") == true)
        #expect(at120.first?.contains("60 FPS") == true)
        let at60 = FrameGenerationChoice.stops(usesGameData: false, displayRefreshRate: 60)
        #expect(at60.first?.contains("31 FPS") == true && at60.first?.contains("30 FPS") == true)
        #expect(!AlloyFrameGeneration.note(gameName: "A", displayRefreshRate: 60).contains("60%"))
    }

    /// Both the sheet and the "How it works" fold say when no frames are added, for the generator the game uses.
    @Test func explanationSaysWhenFramesStop() {
        for choice in FrameGenerationChoice.allCases {
            #expect(!choice.explanation(usesGameData: false, dlssFramesActive: false, displayRefreshRate: 120).stops.isEmpty)
        }
        let data = FrameGenerationChoice.smooth.explanation(usesGameData: true, dlssFramesActive: false, displayRefreshRate: 120)
        #expect(data.stops.contains { $0.contains("FSR 3") })
        #expect(!data.stops.contains { $0.contains("Hz") })
        #expect(FrameGenerationChoice.guide(usesGameData: false, displayRefreshRate: 120).whenItStops.contains { $0.contains("20 seconds") })
        #expect(!FrameGenerationChoice.guide(usesGameData: false, displayRefreshRate: 120).howItWorks.contains("60%"))
    }
}
