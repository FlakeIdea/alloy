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
        #expect(cmd.outputToFiles)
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
        #expect(!cmd.outputToFiles)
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

    /// Bytes laid out as in nw.dll or an Electron program: the Chromium version among other strings.
    func chromiumBinary(_ version: String, times: Int = 3) -> Data {
        var data = Data("MZ\0\0CFGMGR32.dll\0SETUPAPI.dll\0".utf8)
        for _ in 0..<times { data += Data("\0\0\(version)\0n\0w\0.\0e\0x\0e\0Chrome/\0".utf8) }
        return data + Data("\0node v8.1.4\0 1.0.2 \0".utf8)
    }

    @Test func readsChromiumVersionFromItsString() {
        #expect(ChromiumGame.chromiumMajor(in: chromiumBinary("59.0.3071.115")) == 59)
        #expect(ChromiumGame.chromiumMajor(in: chromiumBinary("158.0.8127.90", times: 2) + chromiumBinary("153.0.8010.0", times: 1)) == 158)
        // Not a version: part of a longer number, or too few digits in a part.
        #expect(ChromiumGame.chromiumMajor(in: Data("\01.59.0.3071.115\0 59.0.3071.1150 \059.0.307.1\0 5.0.3071.1 ".utf8)) == nil)
        #expect(ChromiumGame.chromiumMajor(in: Data()) == nil)
    }

    @Test func oldNWjsAlsoGetsDisableDirectComposition() throws {
        let dir = TempDir()
        let game = makeGame(in: dir)
        dir.write("Game/nw.dll", chromiumBinary("59.0.3071.115"))
        dir.write("Game/snapshot_blob.bin", Data())
        let cmd = try backend.launchCommand(for: game, prefix: makeInitializedPrefix(in: dir),
                                            runtime: makeFakeRuntime(in: dir), options: LaunchOptions())
        #expect(cmd.arguments == [game.executableURL.path, "--in-process-gpu", "--disable-direct-composition"])
        #expect(cmd.notes.contains { $0.contains("Chromium 59") && $0.contains("--disable-direct-composition") })
    }

    @Test func chromium64AndNewerKeepDirectComposition() throws {
        // 64 to 69 show wrong colours with the switch; builds with v8_context_snapshot.bin aren't even read.
        for (version, snapshot) in [("64.0.3282.186", "snapshot_blob.bin"), ("65.0.3325.181", "snapshot_blob.bin"),
                                    ("59.0.3071.115", "v8_context_snapshot.bin")] {
            let dir = TempDir()
            let game = makeGame(in: dir)
            dir.write("Game/nw.dll", chromiumBinary(version))
            dir.write("Game/\(snapshot)", Data())
            let cmd = try backend.launchCommand(for: game, prefix: makeInitializedPrefix(in: dir),
                                                runtime: makeFakeRuntime(in: dir), options: LaunchOptions())
            #expect(cmd.arguments == [game.executableURL.path, "--in-process-gpu"], "\(version) \(snapshot)")
        }
    }

    @Test func oldElectronIsReadFromItsProgram() throws {
        let dir = TempDir()
        let game = makeGame(in: dir, exe: "Some Game.exe", data: PEFixture.make() + chromiumBinary("61.0.3163.100"))
        dir.write("Game/resources/app/package.json", Data("{}".utf8))
        dir.write("Game/icudtl.dat", Data())
        dir.write("Game/snapshot_blob.bin", Data())
        let launch = ChromiumGame.extraArguments(for: game.executableURL, arguments: [])
        #expect(launch == ChromiumGame.Launch(runtime: .electron, arguments: ["--in-process-gpu", "--disable-direct-composition"], chromiumMajor: 61))
    }

    @Test func gameThatTurnsOffDirectCompositionItselfKeepsIt() throws {
        let dir = TempDir()
        var game = makeGame(in: dir)
        dir.write("Game/nw.dll", chromiumBinary("62.0.3202.94"))
        game.arguments = ["--Disable-Direct-Composition"]
        let cmd = try backend.launchCommand(for: game, prefix: makeInitializedPrefix(in: dir),
                                            runtime: makeFakeRuntime(in: dir), options: LaunchOptions())
        #expect(cmd.arguments == [game.executableURL.path, "--Disable-Direct-Composition", "--in-process-gpu"])
        game.arguments = ["--in-process-gpu"]
        let own = try backend.launchCommand(for: game, prefix: makeInitializedPrefix(in: dir),
                                            runtime: makeFakeRuntime(in: dir), options: LaunchOptions())
        #expect(own.arguments == [game.executableURL.path, "--in-process-gpu", "--disable-direct-composition"])
    }

    @Test func diagnosticsExplainTheOldChromiumBlackWindow() {
        let log = """
        [32:436:1206/111429.153:ERROR:angle_platform_impl.cc(36)] rx::SwapChain11::reset(566): Could not create additional swap chains or offscreen surfaces, HRESULT: 0x80004001
        [32:436:1206/111429.154:ERROR:gl_surface_egl.cc(785)] eglCreateWindowSurface failed with error EGL_BAD_ALLOC
        """
        let finding = DiagnosticService.analyze(log: log).first { $0.subject == "direct-composition" }
        #expect(finding?.severity == .warning)
        #expect(finding?.suggestion.contains("--disable-direct-composition") == true)
    }
}
