import Foundation
import Testing
@testable import AlloyCore

@Suite struct StoreGameInstallTests {
    @Test func readsSteamLinksAndIDs() {
        for text in ["620", " 620\n", "https://store.steampowered.com/app/620/Portal_2/", "store.steampowered.com/app/620",
                     "https://steamcommunity.com/app/620", "https://steamdb.info/app/620/", "steam://install/620",
                     "steam://rungameid/620", "steam://store/620"] {
            #expect(StoreGameLink.parse(text) == StoreGameLink(store: .steam, id: "620"), "\(text)")
        }
        #expect(StoreGameLink.parse("steam://install/620")?.address == "steam://install/620")
    }

    @Test func readsEpicLinks() {
        for text in ["https://store.epicgames.com/en-US/p/fortnite", "store.epicgames.com/p/fortnite",
                     "https://www.epicgames.com/store/en-US/p/fortnite", "com.epicgames.launcher://store/product/fortnite",
                     "https://store.epicgames.com/p/Fortnite?lang=de"] {
            #expect(StoreGameLink.parse(text) == StoreGameLink(store: .epic, id: "fortnite"), "\(text)")
        }
        #expect(StoreGameLink.parse("https://store.epicgames.com/p/fortnite")?.address == "com.epicgames.launcher://store/product/fortnite")
    }

    @Test func refusesAnythingElse() {
        for text in ["", "0", "12345678901", "-1", "620; rm", "steam://uninstall/620", "steam://install/620&x",
                     "https://evil.example/app/620", "https://store.steampowered.com/app/abc", "https://store.epicgames.com/p/fort%20nite",
                     "https://store.epicgames.com/p/-x", "com.epicgames.launcher://apps/x?action=uninstall", "file:///etc/passwd",
                     "https://store.steampowered.com.evil.example/app/620"] {
            #expect(StoreGameLink.parse(text) == nil, "\(text)")
        }
    }

    @Test func showsSteamAndEpicDownloads() {
        let dir = TempDir()
        let prefix = makeInitializedPrefix(in: dir)
        let steam = "prefix/drive_c/Program Files (x86)/Steam"
        dir.write("\(steam)/steam.exe", PEFixture.make())
        func manifest(_ id: String, _ name: String, flags: Int, done: Int = 0, total: Int = 0) -> Data {
            Data("\"AppState\"\n{\n\t\"appid\"\t\t\"\(id)\"\n\t\"name\"\t\t\"\(name)\"\n\t\"StateFlags\"\t\t\"\(flags)\"\n\t\"BytesToDownload\"\t\t\"\(total)\"\n\t\"BytesDownloaded\"\t\t\"\(done)\"\n}\n".utf8)
        }
        dir.write("\(steam)/steamapps/appmanifest_620.acf", manifest("620", "Portal 2", flags: 1026, done: 2_500, total: 10_000))
        dir.write("\(steam)/steamapps/appmanifest_570.acf", manifest("570", "Dota 2", flags: 1538, done: 1, total: 4))  // paused
        dir.write("\(steam)/steamapps/appmanifest_400.acf", manifest("400", "Portal", flags: 4))  // installed
        let steamDownloads = StoreDownloads.current(of: .steam, in: prefix)
        #expect(steamDownloads.map(\.name) == ["Dota 2", "Portal 2"])
        #expect(steamDownloads.last?.fraction == 0.25 && steamDownloads.last?.paused == false)
        #expect(steamDownloads.first?.paused == true)

        let manifests = "prefix/drive_c/ProgramData/Epic/EpicGamesLauncher/Data/Manifests"
        dir.write("\(manifests)/A.item", try! JSONSerialization.data(withJSONObject: ["DisplayName": "Done", "AppName": "D", "bIsIncompleteInstall": false]))
        dir.write("\(manifests)/B.item", try! JSONSerialization.data(withJSONObject: ["DisplayName": "Coming", "AppName": "C", "bIsIncompleteInstall": true]))
        #expect(StoreDownloads.current(of: .epic, in: prefix).map(\.name) == ["Coming"])
    }

    /// Steam leaves BytesDownloaded at 0 while it downloads, so progress comes from the space its files really use.
    @Test func measuresDownloadsFromTheBytesOnDisk() throws {
        let dir = TempDir()
        let prefix = makeInitializedPrefix(in: dir)
        let steam = "prefix/drive_c/Program Files (x86)/Steam"
        dir.write("\(steam)/steam.exe", PEFixture.make())
        let stage = 4_000_000
        dir.write("\(steam)/steamapps/appmanifest_1091500.acf", Data("""
        "AppState"
        {
        \t"appid"\t\t"1091500"
        \t"name"\t\t"Big Game"
        \t"StateFlags"\t\t"1026"
        \t"installdir"\t\t"Big Game"
        \t"SizeOnDisk"\t\t"0"
        \t"BytesToDownload"\t\t"3000000"
        \t"BytesDownloaded"\t\t"0"
        \t"BytesToStage"\t\t"\(stage)"
        \t"BytesStaged"\t\t"0"
        }
        """.utf8))
        // 1 MB really written, plus a file Steam made at full size that is still empty (takes no space).
        dir.write("\(steam)/steamapps/downloading/1091500/data.archive", Data(repeating: 7, count: 1_000_000))
        let placeholder = dir.url.appendingPathComponent("\(steam)/steamapps/downloading/1091500/big.archive")
        FileManager.default.createFile(atPath: placeholder.path, contents: nil)
        let handle = try FileHandle(forWritingTo: placeholder)
        try handle.truncate(atOffset: 3_000_000)
        try handle.close()
        // 0.5 MB already moved into place.
        dir.write("\(steam)/steamapps/common/Big Game/moved.bin", Data(repeating: 1, count: 500_000))
        let download = try #require(StoreDownloads.current(of: .steam, in: prefix).first)
        let fraction = try #require(download.fraction)
        #expect(fraction > 0.35 && fraction < 0.4, "\(fraction)")
        #expect(download.totalBytes == Int64(stage))

        let manifests = "prefix/drive_c/ProgramData/Epic/EpicGamesLauncher/Data/Manifests"
        dir.write("\(manifests)/E.item", try JSONSerialization.data(withJSONObject: [
            "DisplayName": "Epic Game", "AppName": "E", "bIsIncompleteInstall": true,
            "InstallSize": 2_000_000, "InstallLocation": "C:\\Program Files\\Epic Games\\EpicGame"]))
        dir.write("prefix/drive_c/Program Files/Epic Games/EpicGame/pak0.pak", Data(repeating: 2, count: 1_000_000))
        let epic = try #require(StoreDownloads.current(of: .epic, in: prefix).first)
        #expect(epic.fraction.map { $0 > 0.45 && $0 < 0.55 } == true, "\(String(describing: epic.fraction))")
        #expect(StoreDownloads.driveCFolder("D:\\Games\\X", in: prefix) == nil)
        #expect(StoreDownloads.driveCFolder("C:\\Games\\..\\..\\x", in: prefix) == nil)
    }
}
