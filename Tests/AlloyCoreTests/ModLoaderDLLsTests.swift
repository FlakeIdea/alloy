import Foundation
import Testing
@testable import AlloyCore

@Suite struct ModLoaderDLLsTests {
    private static let microsoft = Data("Microsoft Corporation".utf16.flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8)] })

    @Test func findsOnlyModLoaderNamesMadeForTheGameAndNotByMicrosoft() {
        let dir = TempDir()
        let game = makeGame(in: dir)
        #expect(ModLoaderDLLs.found(beside: game.executableURL, machine: .x64).isEmpty)
        dir.write("Game/VERSION.dll", PEFixture.make(dll: true))                       // Cyber Engine Tweaks' name, any case
        dir.write("Game/winmm.dll", PEFixture.make(dll: true) + Self.microsoft)        // a genuine Windows copy
        dir.write("Game/dinput8.dll", PEFixture.make(machine: 0x14c, pe32Plus: false, dll: true))  // 32-bit beside a 64-bit game
        dir.write("Game/winhttp.dll", Data("not a Windows file".utf8))
        dir.write("Game/dxgi.dll", PEFixture.make(dll: true))                          // the engine's, never touched
        dir.write("Game/d3d11.dll", PEFixture.make(dll: true))
        dir.write("Game/steam_api64.dll", PEFixture.make(dll: true))
        #expect(ModLoaderDLLs.found(beside: game.executableURL, machine: .x64) == ["version.dll"])
        #expect(ModLoaderDLLs.found(beside: game.executableURL, machine: .x86) == ["dinput8.dll"])
        #expect(!ModLoaderDLLs.names.contains { CustomDLLs.protected.contains($0) })
    }

    @Test func theOverridePutsTheGamesCopyFirstAndKeepsWinesBehindIt() {
        #expect(ModLoaderDLLs.override(for: []) == nil)
        #expect(ModLoaderDLLs.override(for: ["version.dll"]) == "version=n,b")
        #expect(ModLoaderDLLs.override(for: ["version.dll", "winmm.dll"]) == "version,winmm=n,b")
        #expect(ModLoaderDLLs.note(gameName: "Cyberpunk 2077", found: ["version.dll"])
                == "Cyberpunk 2077's folder has version.dll, a name mod loaders use: the game loads it from its folder, as it would on Windows, instead of Wine's own.")
        #expect(ModLoaderDLLs.note(gameName: "G", found: ["version.dll", "winmm.dll", "dsound.dll"]).contains("version.dll, winmm.dll and dsound.dll, names mod loaders use: the game loads them"))
    }

    @Test func aGameWithAModLoaderIsStartedWithTheOverrideAndTheLogSaysSo() throws {
        let dir = TempDir()
        let backend = WineBackend()
        let runtime = makeFakeRuntime(in: dir)
        let prefix = makeInitializedPrefix(in: dir)
        var game = makeGame(in: dir)
        let plain = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions())
        #expect(plain.environment["WINEDLLOVERRIDES"]?.contains("=n,b") != true)
        #expect(!plain.notes.contains { $0.contains("mod loaders") })

        dir.write("Game/version.dll", PEFixture.make(dll: true))
        dir.write("Game/winmm.dll", PEFixture.make(dll: true))
        let modded = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions())
        let overrides = try #require(modded.environment["WINEDLLOVERRIDES"]).split(separator: ";").map(String.init)
        #expect(overrides.contains("version,winmm=n,b"))
        #expect(modded.notes.contains { $0.contains("version.dll and winmm.dll") })

        // What the person sets for the game comes after, so it still has the last word.
        game.environment["WINEDLLOVERRIDES"] = "version=b"
        let own = try #require(try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions())
            .environment["WINEDLLOVERRIDES"]).split(separator: ";").map(String.init)
        #expect(try #require(own.firstIndex(of: "version=b")) > (try #require(own.firstIndex(of: "version,winmm=n,b"))))
    }

    /// Turned off for a game (after such a file stopped it at start): Wine's own copies again, and the log says why.
    @Test func withTheSwitchOffTheFilesAreLeftOutAndTheLogSaysSo() throws {
        let dir = TempDir()
        let backend = WineBackend()
        var game = makeGame(in: dir)
        dir.write("Game/winmm.dll", PEFixture.make(dll: true))
        game.loadsFolderModFiles = false
        let command = try backend.launchCommand(for: game, prefix: makeInitializedPrefix(in: dir), runtime: makeFakeRuntime(in: dir), options: LaunchOptions())
        #expect(command.environment["WINEDLLOVERRIDES"]?.contains("winmm=n,b") != true)
        #expect(command.notes.contains { $0.contains("winmm.dll: not loaded") })
        #expect(ModLoaderDLLs.loaded(in: command.notes.joined(separator: "\n")).isEmpty)
        #expect(ModLoaderDLLs.present(beside: game.executableURL) == ["winmm.dll"])
    }
}
