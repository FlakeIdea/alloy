import Foundation
import Testing
@testable import AlloyCore

/// Second batch of 16 Dec 2026 reports: Elden Ring's report blamed Steam's own helper for a missing SDL2.dll, Far Cry 5
/// started without Ubisoft Connect, and a report sent after a setting change named the new graphics for the old run.
@Suite struct ReportsDec16bTests {
    @Test func steamsOwnHelpersMissingDLLsAreNotReported() {
        let helper = #"03f0:err:module:import_dll Library SDL2.dll (which is needed by L"C:\\Program Files (x86)\\Steam\\bin\\gldriverquery.exe") not found"#
        #expect(DiagnosticService.analyze(log: helper).allSatisfy { $0.kind != .missingDLL })
        let game = #"0120:err:module:import_dll Library MSVCP140.dll (which is needed by L"C:\\Games\\Foo\\foo.exe") not found"#
        #expect(DiagnosticService.analyze(log: game).contains { $0.kind == .missingDLL })
        // A game's own folder that merely has "steam" in it still counts.
        let named = #"0120:err:module:import_dll Library x.dll (which is needed by L"C:\\Program Files (x86)\\Steam\\steamapps\\common\\Bin\\bin\\g.exe") not found"#
        #expect(DiagnosticService.analyze(log: named).contains { $0.kind == .missingDLL })
    }

    func ubisoftGame(in dir: TempDir) -> Game {
        dir.write("Far Cry 5/bin/FarCry5.exe", PEFixture.make())
        dir.write("Far Cry 5/bin/uplay_r1_loader64.dll", Data([0]))
        return Game(name: "Far Cry 5", folder: dir.url.appendingPathComponent("Far Cry 5"),
                    executableRelativePath: "bin/FarCry5.exe")
    }

    @Test func battleNetGameStartedDirectlyNamesBattleNet() {
        let dir = TempDir()
        dir.write("Diablo IV/.build.info", Data("Branch!STRING:0".utf8))
        dir.write("Diablo IV/Diablo IV.exe", PEFixture.make())
        let game = Game(name: "Diablo IV", folder: dir.url.appendingPathComponent("Diablo IV"), executableRelativePath: "Diablo IV.exe")
        let found = DiagnosticService.preflight(game: game, runtime: nil, prefix: nil).first { $0.subject == "battlenet" }
        #expect(found?.title == "This Battle.net game starts without Battle.net")
        let other = ubisoftGame(in: dir)
        #expect(!DiagnosticService.preflight(game: other, runtime: nil, prefix: nil).contains { $0.subject == "battlenet" })
    }

    /// Hogwarts Legacy added from CrossOver's Epic bottle (17 December): "epic should be installed it said", code 255.
    @Test func epicGameStartedDirectlyNamesEpic() {
        let dir = TempDir()
        dir.write("Bottle/drive_c/Program Files/Epic Games/HogwartsLegacy/.egstore/1.manifest", Data([0]))
        dir.write("Bottle/drive_c/Program Files/Epic Games/HogwartsLegacy/Phoenix/Binaries/Win64/HogwartsLegacy.exe", PEFixture.make())
        let folder = dir.url.appendingPathComponent("Bottle/drive_c/Program Files/Epic Games/HogwartsLegacy")
        let game = Game(name: "Hogwarts Legacy", folder: folder, executableRelativePath: "Phoenix/Binaries/Win64/HogwartsLegacy.exe")
        let found = DiagnosticService.preflight(game: game, runtime: nil, prefix: nil).first { $0.subject == "epicgames" }
        #expect(found?.title == "This Epic game starts without the Epic Games Launcher")
        #expect(found?.severity == .warning)
        #expect(found?.suggestion.contains("Install the Epic Games Launcher in Alloy") == true)
        // A game with no Epic folder, and a file (not a folder) by that name, are left alone.
        #expect(!DiagnosticService.preflight(game: ubisoftGame(in: dir), runtime: nil, prefix: nil).contains { $0.subject == "epicgames" })
        dir.write("Plain/.egstore", Data([0]))
        dir.write("Plain/Game.exe", PEFixture.make())
        #expect(!EpicGame.needsLauncher(executable: dir.url.appendingPathComponent("Plain/Game.exe")))
        // The look stops at the Windows drive: Epic's own folder two levels up from a game that has none isn't read as the game's.
        dir.write("Bottle2/.egstore/x", Data([0]))
        dir.write("Bottle2/drive_c/Games/Game.exe", PEFixture.make())
        #expect(!EpicGame.needsLauncher(executable: dir.url.appendingPathComponent("Bottle2/drive_c/Games/Game.exe")))
    }

    @Test func ubisoftGameStartedDirectlyNamesUbisoftConnect() {
        let dir = TempDir()
        let game = ubisoftGame(in: dir)
        let before = DiagnosticService.preflight(game: game, runtime: nil, prefix: nil).first { $0.subject == "ubisoftconnect" }
        #expect(before?.title == "This Ubisoft game starts without Ubisoft Connect")
        let quick = DiagnosticService.afterRun(game: game, log: "", state: .exited(code: 3), ranFor: 21, requestedGraphics: .dxmt)
        #expect(quick.first?.title == "Probably needs Ubisoft Connect running")
        let fine = DiagnosticService.afterRun(game: game, log: "", state: .exited(code: 0), ranFor: 21, requestedGraphics: .dxmt)
        #expect(fine.allSatisfy { $0.subject != "ubisoftconnect" })
        #expect(DiagnosticService.preflight(game: makeGame(in: dir), runtime: nil, prefix: nil).allSatisfy { $0.subject != "ubisoftconnect" })
    }

    @Test func reportNamesTheGraphicsTheLoggedRunUsed() {
        let dir = TempDir()
        var game = makeGame(in: dir)
        game.graphics.backend = .d3dMetal
        let log = "[Alloy] \(DiagnosticReport.graphicsNote(.dxmt))\n[Alloy] Starting wine FarCry5.exe -dx11\n"
        let report = DiagnosticReport(game: game, runtime: nil, prefix: nil, state: .exited(code: 3), findings: [], log: log)
        #expect(report.graphicsOfLoggedRun == GraphicsBackendKind.dxmt.displayName)
        #expect(report.markdown().contains("- Graphics of the run in this log: \(GraphicsBackendKind.dxmt.displayName) (the setting was changed after it)"))
        game.graphics.backend = .dxmt
        let same = DiagnosticReport(game: game, runtime: nil, prefix: nil, state: .exited(code: 3), findings: [], log: log)
        #expect(!same.markdown().contains("Graphics of the run in this log"))
    }
}
