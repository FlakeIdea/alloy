import Foundation
import Testing
@testable import AlloyCore

/// The Witcher 3 added by CD Projekt's REDprelauncher: Alloy found no DirectX (a bigger REDlauncher installer in the
/// folder was taken for the game) and chose OpenGL, and the launcher, a web view, crashed.
@Suite struct RedLauncherTests {
    @Test func aBundledInstallerBiggerThanTheGameIsNotTakenForIt() {
        let dir = TempDir()
        dir.write("W3/REDprelauncher.exe", PEFixture.make())
        var game = PEFixture.make(); game.append(Data(count: 6_000_000)); game.append(Data("d3d11.dll dxgi.dll".utf8))
        dir.write("W3/bin/x64/witcher3.exe", game)
        var setup = PEFixture.make(); setup.append(Data(count: 9_000_000))
        dir.write("W3/redlauncher/REDlauncherSetup.exe", setup)
        let entry = Game(name: "The Witcher 3", folder: dir.url.appendingPathComponent("W3"), executableRelativePath: "REDprelauncher.exe")
        #expect(DirectXUsage.detect(game: entry) == [.d3d11])
    }

    @Test func aBigProgramNamingNoDirect3DIsPassedOver() {
        let dir = TempDir()
        dir.write("G/Start.exe", PEFixture.make())
        var game = PEFixture.make(); game.append(Data(count: 6_000_000)); game.append(Data("d3d11.dll".utf8))
        dir.write("G/bin/Game.exe", game)
        var tool = PEFixture.make(); tool.append(Data(count: 9_000_000))
        dir.write("G/tools/Editor.exe", tool)
        let entry = Game(name: "G", folder: dir.url.appendingPathComponent("G"), executableRelativePath: "Start.exe")
        #expect(DirectXUsage.detect(game: entry) == [.d3d11])
    }

    @Test func theRedPrelauncherSkipsTheLauncher() {
        let pre = URL(fileURLWithPath: "/G/The Witcher 3/REDprelauncher.exe")
        #expect(LauncherSkip.arguments(forProgram: pre, current: []) == ["--launcher-skip"])
        #expect(LauncherSkip.arguments(forProgram: pre, current: ["--Launcher-Skip"]).isEmpty)
        #expect(LauncherSkip.arguments(forProgram: URL(fileURLWithPath: "/G/bin/x64/witcher3.exe"), current: []).isEmpty)
        #expect(LauncherSkip.arguments(forSteamApp: 292030) == ["--launcher-skip"])
        #expect(LauncherSkip.steamStartArguments(["-silent", "steam://rungameid/292030"]) == ["-silent", "-applaunch", "292030", "--launcher-skip"])
    }

    /// A player's report: StarRupture with "Use DirectX 11" started as `steam.exe steam://rungameid/1631270 -dx11`, and Steam
    /// ignores what follows the address, so the game ran on DirectX 12. Anything after the address goes to the game.
    @Test func argumentsAfterSteamsAddressGoToTheGame() {
        #expect(LauncherSkip.steamGameArguments(["steam://rungameid/1631270", "-dx11"]) == ["-applaunch", "1631270", "-dx11"])
        #expect(LauncherSkip.steamGameArguments(["-silent", "steam://rungameid/1631270", "-dx11", "-log"])
                == ["-silent", "-applaunch", "1631270", "-dx11", "-log"])
        // Nothing after the address: unchanged, so games keep starting the way they did.
        #expect(LauncherSkip.steamGameArguments(["-silent", "steam://rungameid/620"]) == ["-silent", "steam://rungameid/620"])
        // Already -applaunch (a launcher skip): what follows already goes to the game.
        #expect(LauncherSkip.steamGameArguments(["-applaunch", "292030", "--launcher-skip", "-dx11"])
                == ["-applaunch", "292030", "--launcher-skip", "-dx11"])
        // An address that isn't just a number is left alone.
        #expect(LauncherSkip.steamGameArguments(["steam://rungameid/620/extra", "-dx11"]) == ["steam://rungameid/620/extra", "-dx11"])
    }
}
