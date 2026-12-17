import Foundation
import Testing
@testable import AlloyCore

/// Reports, 16 Dec: games named "x64_dx12", "Win64" and "PC Games".
struct GameNamingTests {
    let home = URL(fileURLWithPath: "/Users/someone")

    @Test func aProgramFolderIsNeverTheName() {
        let witcher = URL(fileURLWithPath: "/Volumes/T1Drive/SteamLibrary/steamapps/common/The Witcher 3/bin/x64_dx12")
        #expect(GameNaming.suggestedName(folder: witcher, executable: "witcher3.exe", home: home) == "The Witcher 3")
        let deadlock = URL(fileURLWithPath: "/Users/someone/Bottles/Steam/drive_c/Steam/steamapps/common/Deadlock/game/bin/win64")
        #expect(GameNaming.suggestedName(folder: deadlock, executable: "deadlock.exe", home: home) == "Deadlock")
        let beam = URL(fileURLWithPath: "/Games/BeamNG.drive/Bin64")
        #expect(GameNaming.suggestedName(folder: beam, executable: "BeamNG.drive.x64.exe", home: home) == "BeamNG.drive")
        // A normal game folder keeps its name, also when the person chose the folder.
        let plain = URL(fileURLWithPath: "/Games/Hades")
        #expect(GameNaming.suggestedName(folder: plain, executable: "Hades.exe", home: home) == "Hades")
        #expect(GameNaming.suggestedName(folder: plain, home: home) == "Hades")
    }

    @Test func anUnrealGameIsNamedAfterTheFolderThatHoldsEngine() throws {
        let dir = TempDir()
        dir.write("Hogwarts Legacy/Engine/Binaries/Win64/CrashReportClient.exe", Data())
        dir.write("Hogwarts Legacy/Phoenix/Binaries/Win64/HogwartsLegacy.exe", Data())
        let folder = dir.url.appendingPathComponent("Hogwarts Legacy/Phoenix/Binaries/Win64")
        #expect(GameNaming.suggestedName(folder: folder, executable: "HogwartsLegacy.exe", home: home) == "Hogwarts Legacy")
    }

    @Test func aSharedFolderGivesTheProgramsName() {
        let shared = URL(fileURLWithPath: "/Users/someone/Applications/PC Games")
        #expect(GameNaming.suggestedName(folder: shared, executable: "world_of_warships_ww_install_na.exe", home: home) == "World Of Warships Ww Na")
        #expect(GameNaming.suggestedName(folder: URL(fileURLWithPath: "/Users/someone/Downloads"), executable: "Celeste.exe", home: home) == "Celeste")
        #expect(GameNaming.suggestedName(folder: home, executable: "Marvel-Win64-Shipping.exe", home: home) == "Marvel")
        // Nothing better to go on: the folder's name.
        #expect(GameNaming.suggestedName(folder: shared, home: home) == "PC Games")
    }

    @Test func tellsSetupProgramsFromGames() {
        for name in ["setup.exe", "Setup_Game_1.2.exe", "world_of_warships_ww_install_na_dn98.exe", "EAappInstaller.exe", "game.msi", "install.exe"] {
            #expect(GameNaming.looksLikeInstaller(name), "\(name)")
        }
        for name in ["witcher3.exe", "Fallout4.exe", "deadlock.exe", "Reinstalled.exe", "InstallationSimulator.exe.txt", "Uninstalled Heroes.exe"] {
            #expect(!GameNaming.looksLikeInstaller(name), "\(name)")
        }
    }
}
