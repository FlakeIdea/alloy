import Foundation
import Testing
@testable import AlloyCore

struct SteamAppInfoTests {
    typealias Launch = SteamAppInfo.Launch

    /// Writes a format-29 appinfo.vdf: keys are indexes into a string table at the end of the file.
    final class Writer {
        var strings: [String] = []
        var body = Data()
        func index(_ s: String) -> UInt32 {
            if let i = strings.firstIndex(of: s) { return UInt32(i) }
            strings.append(s); return UInt32(strings.count - 1)
        }
        func u32(_ v: UInt32, into d: inout Data) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func section(_ key: String, _ fill: (inout Data) -> Void, into d: inout Data) {
            d.append(0); u32(index(key), into: &d); fill(&d); d.append(8)
        }
        func string(_ key: String, _ value: String, into d: inout Data) {
            d.append(1); u32(index(key), into: &d); d.append(contentsOf: Array(value.utf8)); d.append(0)
        }
        func app(_ id: UInt32, _ fill: (inout Data) -> Void) {
            var kv = Data()
            section("appinfo", fill, into: &kv)
            kv.append(8)
            u32(id, into: &body); u32(UInt32(60 + kv.count), into: &body)
            body.append(Data(count: 60)); body.append(kv)
        }
        func file() -> Data {
            var d = Data()
            u32(0x07564429, into: &d); u32(1, into: &d)
            let tableOffset = UInt64(16 + body.count + 4)
            withUnsafeBytes(of: tableOffset.littleEndian) { d.append(contentsOf: $0) }
            d.append(body); u32(0, into: &d)
            u32(UInt32(strings.count), into: &d)
            for s in strings { d.append(contentsOf: Array(s.utf8)); d.append(0) }
            return d
        }
    }

    func mcosuLike() -> Data {
        let w = Writer()
        w.app(607260) { d in
            w.section("common", { w.string("oslist", "windows,macos,linux", into: &$0) }, into: &d)
            w.section("config", { c in
                w.string("installdir", "McOsu", into: &c)
                w.section("launch", { l in
                    w.section("0", { e in
                        w.string("executable", "McEngine.exe", into: &e); w.string("type", "vr", into: &e)
                        w.section("config", { w.string("oslist", "windows", into: &$0) }, into: &e)
                    }, into: &l)
                    w.section("1", { e in
                        w.string("executable", "McEngine_dx11.exe", into: &e); w.string("arguments", "-novr", into: &e)
                        w.string("type", "option2", into: &e)
                        w.section("config", { w.string("oslist", "windows", into: &$0) }, into: &e)
                    }, into: &l)
                    w.section("3", { e in
                        w.string("executable", "McEngine", into: &e)
                        w.section("config", { w.string("oslist", "macos", into: &$0) }, into: &e)
                    }, into: &l)
                }, into: &c)
            }, into: &d)
        }
        return w.file()
    }

    @Test func readsFormat29() throws {
        let apps = try SteamAppInfoReader.parse(mcosuLike())
        let info = try #require(apps[607260])
        #expect(info.hasMacVersion)
        #expect(info.installDirectory == "McOsu")
        #expect(info.launches.map(\.executable) == ["McEngine.exe", "McEngine_dx11.exe", "McEngine"])
        #expect(info.launches[1].arguments == "-novr")
    }

    @Test func rejectsOtherFiles() {
        #expect(throws: (any Error).self) { try SteamAppInfoReader.parse(Data("not a vdf file".utf8)) }
        #expect(throws: (any Error).self) { try SteamAppInfoReader.parse(Data(mcosuLike().prefix(40))) }
    }

    @Test func choosesTheDesktopWindowsLaunch() throws {
        let launches = try #require(SteamAppInfoReader.parse(mcosuLike())[607260]).launches
        #expect(SteamDirectLaunch.choose(launches)?.executable == "McEngine_dx11.exe")

        func launch(_ exe: String, type: String = "", os: [String] = ["windows"], beta: String = "") -> Launch {
            Launch(executable: exe, arguments: "", type: type, oslist: os, workingDirectory: "", betaKey: beta, needsDLC: false)
        }
        #expect(SteamDirectLaunch.choose([launch("Editor.exe", type: "editor"), launch("Game.exe", type: "option1"),
                                          launch("Main.exe", type: "default")])?.executable == "Main.exe")
        #expect(SteamDirectLaunch.choose([launch("Beta.exe", beta: "beta"), launch("Game.app", os: ["macos"])]) == nil)
        #expect(SteamDirectLaunch.choose([launch("bin\\win64\\Game.exe", os: [])])?.executable == "bin\\win64\\Game.exe")
        // A 32-bit entry listed first gives way to the 64-bit one, as on 64-bit Windows.
        var old = launch("Game32.exe"); old.osarch = "32"
        var new = launch("Game64.exe"); new.osarch = "64"
        #expect(SteamDirectLaunch.choose([old, new])?.executable == "Game64.exe")
        #expect(SteamDirectLaunch.choose([old])?.executable == "Game32.exe")
    }

    @Test func splitsArguments() {
        #expect(SteamDirectLaunch.splitArguments("-novr") == ["-novr"])
        #expect(SteamDirectLaunch.splitArguments(" -a  \"two words\" -b ") == ["-a", "two words", "-b"])
        #expect(SteamDirectLaunch.splitArguments("") == [])
    }

    /// Lines as Steam writes them; only a sign-in after Alloy opened Steam counts, and the latest state wins.
    @Test func readsSteamSignInFromItsConnectionLog() {
        let utc = TimeZone(identifier: "UTC")!
        let log = """
        [2026-11-07 19:40:00] [Logged On, 4, 7] [U:1:1] RecvMsgClientLogOnResponse() : processing complete
        [2026-11-07 19:45:46] [Connected, 4, 7] [U:1:1] Logging on [U:1:1]
        [2026-11-07 19:45:47] [Logging On, 4, 7] [U:1:1] RecvMsgClientLogOnResponse() : [U:1:1] 'OK'
        [2026-11-07 19:45:47] [Logged On, 4, 7] [U:1:1] RecvMsgClientLogOnResponse() : processing complete
        [2026-11-07 19:45:47] CClientJobGetClientUpdateHosts: cached version not expired
        """
        func at(_ time: String) -> Date {
            let f = DateFormatter(); f.timeZone = utc; f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f.date(from: time)!
        }
        #expect(SteamDirectLaunch.signedIn(connectionLog: log, since: at("2026-11-07 19:45:40"), timeZone: utc))
        // The earlier sign-in, before Steam was opened this time, doesn't count.
        let starting = log.components(separatedBy: "\n").prefix(2).joined(separator: "\n")
        #expect(!SteamDirectLaunch.signedIn(connectionLog: starting, since: at("2026-11-07 19:45:40"), timeZone: utc))
        #expect(!SteamDirectLaunch.signedIn(connectionLog: log, since: at("2026-11-07 19:50:00"), timeZone: utc))
        #expect(!SteamDirectLaunch.signedIn(connectionLog: log + "\n[2026-11-07 19:46:00] [Logged Off, 4, 7] [U:1:1] Log off",
                                            since: at("2026-11-07 19:45:40"), timeZone: utc))
    }

    @Test func startsTheGameProgramInsideItsFolder() throws {
        let steam = FileManager.default.temporaryDirectory.appendingPathComponent("steam-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: steam) }
        let game = steam.appendingPathComponent("steamapps/common/McOsu")
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        try Data().write(to: game.appendingPathComponent("McEngine_dx11.exe"))
        try "\"AppState\"\n{\n\t\"appid\"\t\t\"607260\"\n\t\"installdir\"\t\t\"McOsu\"\n}\n"
            .write(to: steam.appendingPathComponent("steamapps/appmanifest_607260.acf"), atomically: true, encoding: .utf8)
        let entry = Game(name: "McOsu", folder: steam, executableRelativePath: "steam.exe", prefixID: UUID(),
                         arguments: ["-cef-disable-gpu", "steam://rungameid/607260"])
        let apps = try SteamAppInfoReader.parse(mcosuLike())

        let direct = try #require(SteamDirectLaunch.directGame(for: entry, steamFolder: steam, apps: apps))
        #expect(direct.game.executableURL.standardizedFileURL == game.appendingPathComponent("McEngine_dx11.exe").standardizedFileURL)
        #expect(direct.game.arguments == ["-novr"])
        #expect(direct.game.environment["SteamAppId"] == "607260")
        #expect(direct.game.id == entry.id)

        // A launch path that climbs out of the game's folder is not used.
        var escaping = apps
        escaping[607260]?.launches[1].executable = "..\\..\\..\\steam.exe"
        #expect(SteamDirectLaunch.directGame(for: entry, steamFolder: steam, apps: escaping) == nil)
        // Nor one that isn't installed.
        try FileManager.default.removeItem(at: game.appendingPathComponent("McEngine_dx11.exe"))
        #expect(SteamDirectLaunch.directGame(for: entry, steamFolder: steam, apps: apps) == nil)
    }

    /// Hogwarts Legacy's list starts with a test program only the developer's branches have; the game comes later.
    @Test func passesOverALaunchWhoseProgramIsNotInstalled() throws {
        let steam = FileManager.default.temporaryDirectory.appendingPathComponent("steam-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: steam) }
        let folder = steam.appendingPathComponent("steamapps/common/Some Game")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("Game.exe"))
        try "\"AppState\"\n{\n\t\"appid\"\t\t\"990080\"\n\t\"installdir\"\t\t\"Some Game\"\n}\n"
            .write(to: steam.appendingPathComponent("steamapps/appmanifest_990080.acf"), atomically: true, encoding: .utf8)
        let entry = Game(name: "Some Game", folder: steam, executableRelativePath: "steam.exe", prefixID: UUID(),
                         arguments: ["-cef-disable-gpu", "steam://rungameid/990080"])
        func launch(_ executable: String, _ arguments: String, _ type: String) -> SteamAppInfo.Launch {
            SteamAppInfo.Launch(executable: executable, arguments: arguments, type: type, oslist: ["windows"],
                                workingDirectory: "", betaKey: "", needsDLC: false)
        }
        let launches = [launch("Game-Test.exe", "-test", ""), launch("Game.exe", "-other", "option1"),
                        launch("Game.exe", "-play", "default"), launch("Game-Test.exe", "", "")]
        let apps: [UInt32: SteamAppInfo] = [990080: SteamAppInfo(appID: 990080, oslist: ["windows"], installDirectory: "Some Game",
                                                                 launches: launches)]
        #expect(SteamDirectLaunch.ranked(launches).map(\.executable) == ["Game-Test.exe", "Game.exe", "Game-Test.exe", "Game.exe"])
        let direct = try #require(SteamDirectLaunch.directGame(for: entry, steamFolder: steam, apps: apps))
        #expect(direct.game.executableURL.lastPathComponent == "Game.exe")
        #expect(direct.launch.arguments == "-play")
    }

    /// A Steam library with one game folder and its manifest.
    private func library(appID: UInt32, folder: String, files: [String], manifestExtra: String = "") throws -> (steam: URL, entry: Game) {
        let steam = FileManager.default.temporaryDirectory.appendingPathComponent("steam-\(UUID().uuidString)")
        let game = steam.appendingPathComponent("steamapps/common/\(folder)")
        for file in files {
            let url = game.appendingPathComponent(file)
            // A name ending in "/" is a folder.
            try FileManager.default.createDirectory(at: file.hasSuffix("/") ? url : url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !file.hasSuffix("/") { try Data().write(to: url) }
        }
        try "\"AppState\"\n{\n\t\"appid\"\t\t\"\(appID)\"\n\t\"installdir\"\t\t\"\(folder)\"\n\(manifestExtra)}\n"
            .write(to: steam.appendingPathComponent("steamapps/appmanifest_\(appID).acf"), atomically: true, encoding: .utf8)
        return (steam, Game(name: folder, folder: steam, executableRelativePath: "steam.exe", prefixID: UUID(),
                            arguments: ["steam://rungameid/\(appID)"]))
    }

    private func entry(_ executable: String, arguments: String = "", type: String = "", workingDirectory: String = "",
                       betaKey: String = "") -> SteamAppInfo.Launch {
        SteamAppInfo.Launch(executable: executable, arguments: arguments, type: type, oslist: ["windows"],
                            workingDirectory: workingDirectory, betaKey: betaKey, needsDLC: false)
    }

    /// Half-Life 2 in Steam's cache on 17 December: every Windows entry names a branch, the ordinary one as "default".
    /// Read as a beta, that left the game with no entry, so Steam started it without the game's settings.
    @Test func theOrdinaryBranchIsNotABeta() throws {
        let (steam, game) = try library(appID: 220, folder: "Half-Life 2", files: ["hl2.exe", "bin/"])
        defer { try? FileManager.default.removeItem(at: steam) }
        let launches = [entry("hl2.exe", arguments: "-steam -game hl2_complete", workingDirectory: "bin", betaKey: "default"),
                        entry("hl2.exe", arguments: "-steam -game hl2", workingDirectory: "bin", betaKey: "steam_legacy")]
        let apps: [UInt32: SteamAppInfo] = [220: SteamAppInfo(appID: 220, oslist: ["windows"], installDirectory: "Half-Life 2", launches: launches)]
        let direct = try #require(SteamDirectLaunch.directGame(for: game, steamFolder: steam, apps: apps))
        #expect(direct.launch.arguments == "-steam -game hl2_complete")
        #expect(SteamDirectLaunch.ranked(launches).count == 1)
        #expect(SteamDirectLaunch.ranked(launches, activeBeta: "public").map(\.arguments) == ["-steam -game hl2_complete"])
        // A real beta's entry is still left alone, unless the game is installed from that beta.
        #expect(SteamDirectLaunch.ranked([entry("a.exe", betaKey: "experimental")]).isEmpty)
        #expect(SteamDirectLaunch.ranked(launches, activeBeta: "steam_legacy").map(\.arguments) == ["-steam -game hl2"])
    }

    @Test func theBranchTheGameIsInstalledFromIsReadFromItsManifest() throws {
        let (steam, game) = try library(appID: 220, folder: "Half-Life 2", files: ["hl2.exe"],
                                        manifestExtra: "\t\"UserConfig\"\n\t{\n\t\t\"BetaKey\"\t\t\"steam_legacy\"\n\t}\n")
        defer { try? FileManager.default.removeItem(at: steam) }
        let launches = [entry("hl2.exe", arguments: "-new", betaKey: "default"), entry("hl2.exe", arguments: "-old", betaKey: "steam_legacy")]
        let apps: [UInt32: SteamAppInfo] = [220: SteamAppInfo(appID: 220, oslist: ["windows"], installDirectory: "Half-Life 2", launches: launches)]
        #expect(try #require(SteamDirectLaunch.directGame(for: game, steamFolder: steam, apps: apps)).launch.arguments == "-old")
    }

    /// Portal in Steam's cache: `hl2.exe` started in `bin`. An entry with a folder to start in was refused outright.
    @Test func aLaunchThatNamesAFolderToStartInIsUsedWhenTheFolderIsThere() throws {
        let (steam, game) = try library(appID: 400, folder: "Portal", files: ["hl2.exe", "bin/"])
        defer { try? FileManager.default.removeItem(at: steam) }
        let folder = steam.appendingPathComponent("steamapps/common/Portal")
        let launch = entry("hl2.exe", arguments: "-game portal -steam", workingDirectory: "bin")
        let apps: [UInt32: SteamAppInfo] = [400: SteamAppInfo(appID: 400, oslist: ["windows"], installDirectory: "Portal", launches: [launch])]
        let direct = try #require(SteamDirectLaunch.directGame(for: game, steamFolder: steam, apps: apps))
        #expect(direct.game.executableURL.lastPathComponent == "hl2.exe")
        #expect(SteamDirectLaunch.workingFolder(of: direct.launch, gameFolder: folder)?.standardizedFileURL
                == folder.appendingPathComponent("bin").standardizedFileURL)
        // Windows separators, as Steam writes them.
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Binaries/Win32"), withIntermediateDirectories: true)
        #expect(SteamDirectLaunch.workingFolder(of: entry("a.exe", workingDirectory: "Binaries\\Win32"), gameFolder: folder)?.lastPathComponent == "Win32")
        // No folder named: the program's own folder is used, as before.
        #expect(SteamDirectLaunch.workingFolder(of: entry("hl2.exe"), gameFolder: folder) == nil)
        // A folder that isn't there, one outside the game's folder and a file are not used, and the game is left to Steam.
        for bad in ["missing", "..", "../..", "bin/../../..", "/tmp", "C:\\Windows", "hl2.exe"] {
            let named = entry("hl2.exe", workingDirectory: bad)
            #expect(SteamDirectLaunch.workingFolder(of: named, gameFolder: folder) == nil, "\(bad)")
            let refused: [UInt32: SteamAppInfo] = [400: SteamAppInfo(appID: 400, oslist: ["windows"], installDirectory: "Portal", launches: [named])]
            #expect(SteamDirectLaunch.directGame(for: game, steamFolder: steam, apps: refused) == nil, "\(bad)")
        }
    }

    @Test func theLogCanSayWhyAlloyLeavesAGameToSteam() throws {
        let (steam, game) = try library(appID: 400, folder: "Portal", files: ["hl2.exe"])
        defer { try? FileManager.default.removeItem(at: steam) }
        func refusal(_ apps: [UInt32: SteamAppInfo], _ entry: Game = game) -> SteamDirectLaunch.Refusal? {
            if case .failure(let r) = SteamDirectLaunch.directGameOrRefusal(for: entry, steamFolder: steam, apps: apps) { return r }
            return nil
        }
        func app(_ launches: [SteamAppInfo.Launch], id: UInt32 = 400, folder: String = "Portal") -> [UInt32: SteamAppInfo] {
            [id: SteamAppInfo(appID: id, oslist: ["windows"], installDirectory: folder, launches: launches)]
        }
        #expect(refusal(app([entry("hl2.exe")])) == nil)
        #expect(refusal([:]) == .cacheUnreadable)
        #expect(refusal(app([entry("x.exe")], id: 7)) == .notInCache)
        #expect(refusal(app([])) == .noWindowsLaunch)
        #expect(refusal(app([entry("hl2.exe", type: "vr"), entry("hl2.sh")])) == .noWindowsLaunch)
        #expect(refusal(app([entry("other.exe")])) == .programNotInstalled)
        var plain = game
        plain.arguments = []
        #expect(refusal(app([entry("hl2.exe")]), plain) == .notASteamGame)
        // A game Steam's cache knows but whose folder nothing names.
        var noManifest = game
        noManifest.arguments = ["steam://rungameid/9"]
        #expect(refusal(app([entry("hl2.exe")], id: 9, folder: ""), noManifest) == .noFolder)
        // Each reason finishes the log's sentence in plain words.
        for r in [SteamDirectLaunch.Refusal.notASteamGame, .cacheUnreadable, .notInCache, .noFolder, .noWindowsLaunch, .programNotInstalled] {
            #expect(!r.reason.isEmpty && !r.reason.hasSuffix("."))
        }
    }
}
