import Foundation
import Testing
@testable import AlloyCore

@Suite struct MetalGuardTests {
    let library = URL(fileURLWithPath: "/Applications/Alloy.app/Contents/Frameworks/libAlloyMetalGuard.dylib")

    func launch(_ backend: GraphicsBackendKind, environment: [String: String] = [:], library: URL?) throws -> [String: String] {
        let dir = TempDir()
        var game = makeGame(in: dir)
        game.graphics.backend = backend
        game.environment = environment
        return try WineBackend(applicationDirectories: [], installRoots: [], versionProbe: { _ in nil })
            .launchCommand(for: game, prefix: makeInitializedPrefix(in: dir), runtime: makeFakeRuntime(in: dir, d3dMetal: true),
                           options: LaunchOptions(metalGuardLibrary: library))
            .environment
    }

    @Test func loadedIntoD3DMetalGamesOnly() throws {
        #expect(try launch(.d3dMetal, library: library)["DYLD_INSERT_LIBRARIES"] == library.path)
        #expect(try launch(.wined3dOpenGL, library: library)["DYLD_INSERT_LIBRARIES"] == nil)
        #expect(try launch(.d3dMetal, library: nil)["DYLD_INSERT_LIBRARIES"] == nil)
    }

    @Test func aGameCanTurnItOff() throws {
        let env = try launch(.d3dMetal, environment: [MetalGuard.switchVariable: "0"], library: library)
        #expect(env["DYLD_INSERT_LIBRARIES"] == nil)
        #expect(env[MetalGuard.switchVariable] == "0")
    }

    @Test func gamesStillCantSetDYLDThemselves() {
        #expect(throws: (any Error).self) {
            try launch(.d3dMetal, environment: ["DYLD_INSERT_LIBRARIES": "/tmp/other.dylib"], library: library)
        }
    }

    @Test func pathsDyldWouldSplitAreLeftOut() {
        var env: [String: String] = [:]
        MetalGuard.insert(URL(fileURLWithPath: "/Volumes/a:b/Alloy.app/Contents/Frameworks/x.dylib"), into: &env)
        #expect(env.isEmpty)
        MetalGuard.insert(library, into: &env)
        MetalGuard.insert(library, into: &env)
        #expect(env["DYLD_INSERT_LIBRARIES"] == library.path)
        env["DYLD_INSERT_LIBRARIES"] = "/usr/lib/first.dylib"
        MetalGuard.insert(library, into: &env)
        #expect(env["DYLD_INSERT_LIBRARIES"] == "/usr/lib/first.dylib:" + library.path)
    }

    @Test func noLibraryOutsideTheApp() {
        // The test runner isn't Alloy.app, so there is no bundled copy, and launches leave the guard out.
        #expect(MetalGuard.bundledLibrary == nil)
    }
}
