import Foundation
import Testing
@testable import AlloyCore

@Suite struct AlloyFrameGenerationTests {
    let library = URL(fileURLWithPath: "/Applications/Alloy.app/Contents/Frameworks/libAlloyFrameGen.dylib")
    let guardLibrary = URL(fileURLWithPath: "/Applications/Alloy.app/Contents/Frameworks/libAlloyMetalGuard.dylib")

    func launch(_ backend: GraphicsBackendKind, on: Bool = true, dlss: Bool = false, lowDelay: Bool = false,
                environment: [String: String] = [:], library: URL?, metalGuard: URL? = nil) throws -> LaunchCommand {
        let dir = TempDir()
        var game = makeGame(in: dir)
        game.graphics.backend = backend
        game.graphics.generatedFrames = on
        game.graphics.generatedFramesLowDelay = lowDelay
        game.graphics.dlss = dlss
        game.environment = environment
        var runtime = makeFakeRuntime(in: dir, moltenVK: true, d3dMetal: true)
        runtime.hasDXMT = true
        return try WineBackend(applicationDirectories: [], installRoots: [], versionProbe: { _ in nil })
            .launchCommand(for: game, prefix: makeInitializedPrefix(in: dir), runtime: runtime,
                           options: LaunchOptions(metalGuardLibrary: metalGuard, frameGenerationLibrary: library))
    }

    @Test func lowDelayIsPassedToTheGenerator() throws {
        #expect(try launch(.dxmt, library: library).environment[AlloyFrameGeneration.lowDelayVariable] == nil)
        #expect(try launch(.dxmt, lowDelay: true, library: library).environment[AlloyFrameGeneration.lowDelayVariable] == "1")
        // Not without the generator itself.
        #expect(try launch(.dxmt, on: false, lowDelay: true, library: library).environment[AlloyFrameGeneration.lowDelayVariable] == nil)
    }

    @Test func offUnlessTheGameHasItOn() throws {
        let off = try launch(.dxmt, on: false, library: library)
        #expect(off.environment["DYLD_INSERT_LIBRARIES"] == nil)
        #expect(off.environment[AlloyFrameGeneration.switchVariable] == nil)
        #expect(GraphicsConfiguration().generatedFrames == false)
    }

    @Test func loadedForMetalGraphicsPaths() throws {
        #expect(AlloyFrameGeneration.applies(to: .dxvk))  // MoltenVK presents through Metal too
        for backend in [GraphicsBackendKind.dxmt, .d3dMetal] {
            let cmd = try launch(backend, library: library)
            #expect(cmd.environment["DYLD_INSERT_LIBRARIES"]?.split(separator: ":").contains(Substring(library.path)) == true,
                    "\(backend)")
            #expect(cmd.environment[AlloyFrameGeneration.switchVariable] == "1")
            #expect(cmd.notes.contains { $0.contains("Alloy frame generation is on") })
        }
        // WineD3D's OpenGL path doesn't present through Metal's command buffers.
        #expect(try launch(.wined3dOpenGL, library: library).environment["DYLD_INSERT_LIBRARIES"] == nil)
        #expect(try launch(.dxmt, library: nil).environment["DYLD_INSERT_LIBRARIES"] == nil)
    }

    @Test func sitsBesideTheMetalGuard() throws {
        let env = try launch(.d3dMetal, library: library, metalGuard: guardLibrary).environment
        #expect(env["DYLD_INSERT_LIBRARIES"] == guardLibrary.path + ":" + library.path)
    }

    @Test func aGameCanTurnItOff() throws {
        let env = try launch(.dxmt, environment: [AlloyFrameGeneration.switchVariable: "0"], library: library).environment
        #expect(env["DYLD_INSERT_LIBRARIES"] == nil)
        #expect(env[AlloyFrameGeneration.switchVariable] == "0")
    }

    @Test func notWithDLSSFrameGenerationOnMetalFX() {
        var g = GraphicsConfiguration(backend: .d3dMetal, dlss: true, generatedFrames: true)
        var caps = BackendCapabilities(graphics: [:], syncModes: [.default], supportsMetalHUD: true,
                                       supportsAVXAdvertisement: true, notes: [])
        caps.metalFXFrameGeneration = [.d3dMetal]
        #expect(!AlloyFrameGeneration.isActive(g, capabilities: caps))
        g.dlss = false
        #expect(AlloyFrameGeneration.isActive(g, capabilities: caps))
    }

    @Test func settingIsSavedAndOlderSettingsReadAsOff() throws {
        let saved = try JSONEncoder().encode(GraphicsConfiguration(backend: .dxmt, generatedFrames: true))
        #expect(try JSONDecoder().decode(GraphicsConfiguration.self, from: saved).generatedFrames)
        let older = Data(#"{"backend":"dxmt"}"#.utf8)
        #expect(try JSONDecoder().decode(GraphicsConfiguration.self, from: older).generatedFrames == false)
    }
}
