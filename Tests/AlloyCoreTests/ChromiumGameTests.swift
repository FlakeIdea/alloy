import Foundation
import Testing
@testable import AlloyCore

@Suite struct ChromiumGameTests {
    let backend = WineBackend(applicationDirectories: [], installRoots: [], versionProbe: { _ in nil })

    @Test func recognisesNWjsAndElectronByTheirFiles() {
        let nw = TempDir()
        let nwGame = makeGame(in: nw)
        #expect(ChromiumGame.runtime(of: nwGame.executableURL) == nil)
        nw.write("Game/nw.dll", Data())
        #expect(ChromiumGame.runtime(of: nwGame.executableURL) == .nwjs)

        let electron = TempDir()
        let electronGame = makeGame(in: electron, exe: "Some Game.exe")
        electron.write("Game/resources/app.asar", Data())
        electron.write("Game/icudtl.dat", Data())
        #expect(ChromiumGame.runtime(of: electronGame.executableURL) == nil)
        electron.write("Game/v8_context_snapshot.bin", Data())
        #expect(ChromiumGame.runtime(of: electronGame.executableURL) == .electron)

        // A game that only embeds Chromium for its menus draws its own frames.
        let cef = TempDir()
        let cefGame = makeGame(in: cef)
        cef.write("Game/libcef.dll", Data())
        cef.write("Game/icudtl.dat", Data())
        cef.write("Game/v8_context_snapshot.bin", Data())
        #expect(ChromiumGame.runtime(of: cefGame.executableURL) == nil)
    }

    @Test func nwjsGameStartsWithInProcessGPU() throws {
        let dir = TempDir()
        var game = makeGame(in: dir)
        dir.write("Game/nw.dll", Data())
        game.arguments = ["-test"]
        let cmd = try backend.launchCommand(for: game, prefix: makeInitializedPrefix(in: dir),
                                            runtime: makeFakeRuntime(in: dir), options: LaunchOptions())
        #expect(cmd.arguments == [game.executableURL.path, "-test", "--in-process-gpu"])
        #expect(cmd.notes.contains { $0.contains("NW.js") && $0.contains("--in-process-gpu") })
    }

    @Test func gameThatChoosesItsOwnGPUSwitchKeepsIt() throws {
        let dir = TempDir()
        var game = makeGame(in: dir)
        dir.write("Game/nw_elf.dll", Data())
        for own in [["--in-process-gpu"], ["--disable-gpu"], ["--IN-PROCESS-GPU"], ["--single-process"]] {
            game.arguments = own
            let cmd = try backend.launchCommand(for: game, prefix: makeInitializedPrefix(in: dir),
                                                runtime: makeFakeRuntime(in: dir), options: LaunchOptions())
            #expect(cmd.arguments == [game.executableURL.path] + own)
        }
    }

    @Test func otherGamesAreUnchanged() throws {
        let dir = TempDir()
        let game = makeGame(in: dir)
        let cmd = try backend.launchCommand(for: game, prefix: makeInitializedPrefix(in: dir),
                                            runtime: makeFakeRuntime(in: dir), options: LaunchOptions())
        #expect(cmd.arguments == [game.executableURL.path])
        #expect(!cmd.notes.contains { $0.contains("--in-process-gpu") })
    }

    @Test func diagnosticsExplainTheEmptyWindow() {
        let log = """
        info:  Maximum supported feature level: D3D_FEATURE_LEVEL_11_1
        err:   CreateSwapChain: cross-process swapchain not supported yet
        [1804:1788:1204/082745.514:ERROR:gl_surface_egl.cc(1443)] eglCreateWindowSurface failed with error EGL_BAD_ALLOC
        """
        let findings = DiagnosticService.analyze(log: log)
        let finding = findings.first { $0.subject == "cross-process-swapchain" }
        #expect(finding?.severity == .warning)
        #expect(finding?.suggestion.contains("--in-process-gpu") == true)
    }
}
