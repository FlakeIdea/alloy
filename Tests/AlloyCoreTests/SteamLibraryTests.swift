import Foundation
import Testing
@testable import AlloyCore

@Suite struct SteamLibraryTests {
    func steamGame(in dir: TempDir) -> Game {
        dir.write("Bottle/drive_c/Program Files (x86)/Steam/steamapps/common/Enshrouded/enshrouded.exe", PEFixture.make())
        return Game(name: "Enshrouded",
                    folder: dir.url.appendingPathComponent("Bottle/drive_c/Program Files (x86)/Steam/steamapps/common/Enshrouded"),
                    executableRelativePath: "enshrouded.exe")
    }

    @Test func recognisesSteamLibraries() {
        #expect(SteamLibrary.isInSteamLibrary(URL(fileURLWithPath: "/V/Bottles/NWN2/drive_c/Program Files (x86)/Steam/steamapps/common/Enshrouded/enshrouded.exe")))
        #expect(SteamLibrary.isInSteamLibrary(URL(fileURLWithPath: "/x/SteamApps/Common/Game/Bin/game.exe")))
        #expect(!SteamLibrary.isInSteamLibrary(URL(fileURLWithPath: "/x/steamapps/common")))
        #expect(!SteamLibrary.isInSteamLibrary(URL(fileURLWithPath: "/Games/Monster Hunter World/MonsterHunterWorld.exe")))
    }

    @Test func gamePageWarnsBeforeTheFirstStart() {
        let dir = TempDir()
        let f = DiagnosticService.preflight(game: steamGame(in: dir), runtime: nil, prefix: nil).first { $0.subject == "steamlibrary" }
        #expect(f?.severity == .warning)
        #expect(f?.title == "This Steam game starts without Steam")
        #expect(DiagnosticService.preflight(game: makeGame(in: dir), runtime: nil, prefix: nil).allSatisfy { $0.subject != "steamlibrary" })
    }

    @Test func quickFailedStartNamesSteamFirst() {
        let dir = TempDir()
        let game = steamGame(in: dir)
        let quick = DiagnosticService.afterRun(game: game, log: "[Alloy] Exited with code 1", state: .exited(code: 1), ranFor: 9, requestedGraphics: .dxmt)
        #expect(quick.first?.title == "Probably needs Steam running")
        #expect(quick.first?.severity == .error)
        let long = DiagnosticService.afterRun(game: game, log: "", state: .exited(code: 1), ranFor: 600, requestedGraphics: .dxmt)
        #expect(long.allSatisfy { $0.subject != "steamlibrary" })
        // A game that hands itself to Steam quits with code 0 within seconds (17 Dec); one played and quit doesn't count.
        let handedOver = DiagnosticService.afterRun(game: game, log: "", state: .exited(code: 0), ranFor: 9, requestedGraphics: .dxmt)
        #expect(handedOver.first?.title == "Probably needs Steam running")
        let fine = DiagnosticService.afterRun(game: game, log: "", state: .exited(code: 0), ranFor: 40, requestedGraphics: .dxmt)
        #expect(fine.allSatisfy { $0.subject != "steamlibrary" })
        let other = DiagnosticService.afterRun(game: makeGame(in: dir), log: "", state: .exited(code: 1), ranFor: 9, requestedGraphics: .dxmt)
        #expect(other.allSatisfy { $0.subject != "steamlibrary" })
    }
}
