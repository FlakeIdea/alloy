import Foundation
import Testing
@testable import AlloyCore

@Suite struct CompatDatabaseTests {
    static let json = Data(#"""
    {"version":1,"protonThrough":"2026-11-02","proton":{"381210":[429,387],"99":[4,4],"7":[3,9],"1091500":[816,751,"Cyberpunk 2077"]},
     "anticheat":[{"n":"Dead By Daylight","st":"Supported","ac":["Easy Anti-Cheat"],"s":381210},
                  {"n":"Counter-Strike 2","st":"Supported","ac":["VAC"],"s":730},
                  {"n":"Valorant","st":"Denied","ac":["Vanguard"]},
                  {"n":"Some Planned Game","st":"Planned","ac":["BattlEye"]},
                  {"n":"Odd","st":"Nonsense","ac":[]}]}
    """#.utf8)

    @Test func easyAntiCheatThatLinuxAllowsStillFailsOnAMac() throws {
        let db = try #require(CompatDatabase(json: Self.json))
        let hint = db.hint(steamID: 381210, name: "whatever")
        let entry = try #require(hint.antiCheat)
        #expect(CompatDatabase.onAMac(entry) == .linuxOnly)
        #expect(CompatDatabase.antiCheatText(entry).title == "Online play won’t work on a Mac: Easy Anti-Cheat")
        #expect(hint.proton == .init(reports: 429, working: 387))
        #expect(CompatDatabase.protonText(hint.proton!)!.contains("90% of 429"))
    }

    @Test func otherVerdicts() throws {
        let db = try #require(CompatDatabase(json: Self.json))
        #expect(CompatDatabase.onAMac(db.hint(steamID: 730, name: "").antiCheat!) == .works)
        #expect(CompatDatabase.onAMac(db.hint(steamID: nil, name: "VALORANT™").antiCheat!) == .refused)
        #expect(CompatDatabase.onAMac(db.hint(steamID: nil, name: "Some Planned Game Deluxe Edition").antiCheat!) == .planned)
        #expect(db.hint(steamID: nil, name: "Odd").isEmpty)
    }

    @Test func aNameNeverOverridesAnotherSteamGame() throws {
        let db = try #require(CompatDatabase(json: Self.json))
        // Steam id 5 isn't Dead by Daylight (381210), whatever the entry is called.
        #expect(db.hint(steamID: 5, name: "Dead by Daylight").antiCheat == nil)
        #expect(db.hint(steamID: nil, name: "Dead by Daylight").antiCheat?.steamID == 381210)
        #expect(db.hint(steamID: nil, name: "Dead by Daylight").proton?.reports == 429)
    }

    @Test func aGameNotFromSteamIsFoundByItsTitle() throws {
        let db = try #require(CompatDatabase(json: Self.json))
        #expect(db.hint(steamID: nil, name: "Cyberpunk 2077").proton?.reports == 816)
        #expect(db.hint(steamID: 12, name: "Cyberpunk 2077").proton == nil)
    }

    @Test func fewOrBrokenCountsSayNothing() throws {
        let db = try #require(CompatDatabase(json: Self.json))
        #expect(CompatDatabase.protonText(db.hint(steamID: 99, name: "").proton!) == nil)
        #expect(db.hint(steamID: 7, name: "").proton == nil)
        #expect(CompatDatabase(json: Data("nope".utf8)) == nil)
    }

    @Test func theShippedTableLoads() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/compat/compat.json")
        let db = try #require(CompatDatabase(json: try Data(contentsOf: url)))
        #expect(db.hint(steamID: 1245620, name: "").antiCheat?.antiCheats == ["Easy Anti-Cheat"])
        // Linux reports are not shipped, and no Mac reports exist yet: nothing to show for a game without anti-cheat.
        #expect(db.hint(steamID: 1091500, name: "Cyberpunk 2077").isEmpty)
    }
}

@Suite struct Reports1220GameFixTests {
    @Test func aCrashAtStartWithAFolderModFileTriesWithoutIt() {
        let note = ModLoaderDLLs.note(gameName: "MISE", found: ["winmm.dll"])
        let crash = note + "\nwine: Unhandled page fault on read access to 00000000 at address 00481C8C"
        #expect(ModLoaderDLLs.stoppedTheStart(log: crash, ranFor: 6) == ["winmm.dll"])
        #expect(ModLoaderDLLs.stoppedTheStart(log: crash, ranFor: 45).isEmpty)
        #expect(ModLoaderDLLs.stoppedTheStart(log: crash + "\nMaximum supported feature level", ranFor: 6).isEmpty)
        #expect(ModLoaderDLLs.stoppedTheStart(log: "wine: Unhandled page fault", ranFor: 6).isEmpty)
    }

    @Test func riseOfTheTriadIsAskedForDirect3D11() {
        let program = URL(fileURLWithPath: "/g/RottEX.exe")
        #expect(LauncherSkip.arguments(forProgram: program, current: []) == ["+r_rhirenderfamily", "d3d11"])
        #expect(LauncherSkip.arguments(forProgram: program, current: ["+r_rhirenderfamily", "vulkan"]).isEmpty)
        #expect(LauncherSkip.arguments(forProgram: URL(fileURLWithPath: "/g/Other.exe"), current: []).isEmpty)
    }

    @Test func rockstarGamesAreKnownByTheirPrograms() {
        #expect(RockstarLauncher.isRockstarGame(URL(fileURLWithPath: "/g/RDR2.exe")))
        #expect(!RockstarLauncher.isRockstarGame(URL(fileURLWithPath: "/g/Cyberpunk2077.exe")))
        #expect(RockstarLauncher.launcher(in: URL(fileURLWithPath: "/nonexistent-prefix")) == nil)
    }
}
