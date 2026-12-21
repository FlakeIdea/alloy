import Foundation
import Testing
@testable import AlloyCore

/// "Send advanced diagnostics" (off unless turned on), the checked test run, and the thank-you after the update.
@Suite struct AdvancedDiagnosticsTests {
    let backend = WineBackend(applicationDirectories: [], installRoots: [], versionProbe: { _ in nil })

    @Test func itIsOffUntilSomeoneTurnsItOn() throws {
        #expect(!AppSettings(supportDirectory: URL(fileURLWithPath: "/tmp/alloy-advanced-test")).sendAdvancedDiagnostics)
        // Settings saved by an Alloy that didn't know the switch: still off, and nobody thanked yet.
        var saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            AppSettings(supportDirectory: URL(fileURLWithPath: "/tmp/alloy-advanced-test")))) as! [String: Any]
        saved.removeValue(forKey: "sendAdvancedDiagnostics")
        saved.removeValue(forKey: "thankedForVersion")
        let loaded = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: saved))
        #expect(!loaded.sendAdvancedDiagnostics)
        #expect(loaded.thankedForVersion == nil)
    }

    /// The owner's rule: nobody turns it on by accident, and everyone is told how it works and warned first.
    @Test func whoeverTurnsItOnIsWarnedAndToldHowItWorks() {
        #expect(AdvancedDiagnostics.warning.contains("far more") && AdvancedDiagnostics.warning.contains("Most people never need it"))
        #expect(AdvancedDiagnostics.howItWorks.first == "Turning it on sends nothing by itself.")
        #expect(AdvancedDiagnostics.howItWorks.contains { $0.contains("Run Once With Checks") })
        #expect(AdvancedDiagnostics.howItWorks.contains { $0.contains("Turn the switch off") })
        #expect(AdvancedDiagnostics.whatItSends.count == 5)
        #expect(AdvancedDiagnostics.confirmTick.hasPrefix("I have read this"))
        #expect(AdvancedDiagnostics.summary.hasPrefix("Off unless you turn it on"))
    }

    @Test func theUsualReportIsSentAsBefore() throws {
        let usual = SupportReport(game: "Game", alloyVersion: "3.0.2", note: "", body: "short")
        let json = try #require(String(data: JSONEncoder().encode(usual), encoding: .utf8))
        #expect(!json.contains("advanced"))
        // Its size limit is unchanged.
        let long = SupportReport(game: "Game", alloyVersion: "3.0.2", note: "", body: String(repeating: "x", count: 900_000))
        #expect(long.body.utf8.count <= SupportReport.maxBytes)
    }

    @Test func anAdvancedReportSaysSoAndIsLonger() throws {
        let body = "START " + String(repeating: "é", count: 1_200_000) + " END"   // 2.4 MB in UTF-8
        let report = SupportReport(game: "Game", alloyVersion: "3.0.2", note: "", body: body, advanced: true)
        #expect(report.advanced == true)
        #expect(report.body.utf8.count > SupportReport.maxBytes)
        #expect(report.body.utf8.count <= AdvancedDiagnostics.maxBytes)
        #expect(report.body.hasPrefix("START ") && report.body.hasSuffix(" END"))
        let json = try #require(String(data: JSONEncoder().encode(report), encoding: .utf8))
        #expect(json.contains(#""advanced":true"#))
        // One that fits is sent whole.
        #expect(SupportReport(game: "G", alloyVersion: "3", note: "", body: String(repeating: "x", count: 700_000), advanced: true).body.count == 700_000)
    }

    @Test func theFileListHoldsNamesAndSizesButNoContents() throws {
        let dir = TempDir()
        dir.write("Game/Game.exe", Data(count: 1234))
        dir.write("Game/.DS_Store", Data(count: 3))
        dir.write("Game/readme.txt", Data("SECRET-CONTENTS".utf8))
        dir.write("Game/data/level1.pak", Data(count: 10))
        dir.write("Game/data/deep/more/texture.dds", Data(count: 99))      // deep, and not a type that is always listed
        dir.write("Game/data/deep/more/plugin.dll", Data(count: 7))        // deep, but a library
        dir.write("Elsewhere/private.txt", Data("PRIVATE".utf8))
        try FileManager.default.createSymbolicLink(at: dir.url.appendingPathComponent("Game/link"),
                                                   withDestinationURL: dir.url.appendingPathComponent("Elsewhere"))
        let list = AdvancedDiagnostics.fileList(of: dir.url.appendingPathComponent("Game"))
        #expect(list.contains("Game.exe\t1234"))
        #expect(list.contains("data/level1.pak\t10"))
        #expect(list.contains("data/deep/more/plugin.dll\t7"))
        #expect(!list.contains("texture.dds"))
        #expect(list.hasPrefix("5 files") && !list.contains(".DS_Store"))
        // A link out of the folder is not followed, and nothing of any file's contents is in the list.
        #expect(!list.contains("private.txt"))
        #expect(!list.contains("SECRET-CONTENTS") && !list.contains("PRIVATE"))
        // The folder's own place on the Mac isn't in it either: paths start at the game's folder.
        #expect(!list.contains(dir.url.path))
    }

    @Test func aVeryLargeFolderIsCut() {
        let dir = TempDir()
        for i in 0..<30 { dir.write("Game/file\(i).dll", Data(count: 1)) }
        let list = AdvancedDiagnostics.fileList(of: dir.url.appendingPathComponent("Game"), limit: 10)
        #expect(list.contains("… and 20 more"))
        #expect(list.hasPrefix("30 files"))
    }

    @Test func theGamesOwnLogsAreReadFromTheirEndAndDumpsOnlyNamed() throws {
        let dir = TempDir()
        let lines = (1...500).map { "line \($0)" }.joined(separator: "\n")
        dir.write("Game/Saved/Logs/Game.log", Data(lines.utf8))
        dir.write("Game/Saved/Crashes/crash.dmp", Data("BINARY-DUMP-BYTES".utf8))
        dir.write("Game/notes.txt", Data("just notes".utf8))               // not a log
        let text = try #require(AdvancedDiagnostics.ownFiles(in: dir.url.appendingPathComponent("Game"), lines: 50))
        #expect(text.contains("Saved/Logs/Game.log") && text.contains("line 500") && text.contains("line 451"))
        #expect(!text.contains("line 450\n"))
        #expect(text.contains("Saved/Crashes/crash.dmp") && !text.contains("BINARY-DUMP-BYTES"))
        #expect(!text.contains("just notes"))
        // A game that wrote nothing has no such section.
        let empty = TempDir()
        empty.write("Game/Game.exe", Data(count: 1))
        #expect(AdvancedDiagnostics.ownFiles(in: empty.url.appendingPathComponent("Game")) == nil)
    }

    @Test func onlyThisGamesRunLogsAreTakenNewestFirst() {
        let dir = TempDir()
        for stamp in ["20261215-100000", "20261216-100000", "20261217-100000", "20261217-120000"] {
            dir.write("Logs/half-life-\(stamp).log", Data("half-life \(stamp)".utf8))
        }
        dir.write("Logs/half-life-2-20261217-130000.log", Data("the other game".utf8))
        dir.write("Logs/half-life-notes.log", Data("not a run".utf8))
        let logs = AdvancedDiagnostics.recentLogs(in: dir.url.appendingPathComponent("Logs"), gameName: "Half-Life")
        #expect(logs.map(\.name) == ["half-life-20261217-120000.log", "half-life-20261217-100000.log", "half-life-20261216-100000.log"])
        #expect(logs.allSatisfy { $0.text.hasPrefix("half-life 2026") })
        // A long log keeps its start and its end.
        dir.write("Logs/big-20261217-100000.log", Data(("THE-START" + String(repeating: "a", count: 5000) + "THE-END").utf8))
        let big = AdvancedDiagnostics.recentLogs(in: dir.url.appendingPathComponent("Logs"), gameName: "Big", bytesEach: 100)
        #expect(big.first?.text.hasPrefix("THE-START") == true && big.first?.text.hasSuffix("THE-END") == true)
        #expect(big.first?.text.contains("left out") == true && (big.first?.text.utf8.count ?? 0) < 200)
    }

    @Test func onlyWinesOwnSettingsComeFromTheRegistry() throws {
        let dir = TempDir()
        dir.write("prefix/user.reg", Data(#"""
        WINE REGISTRY Version 2

        [Software\\Wine\\DllOverrides] 1700000000
        "version"="native,builtin"

        [Software\\SomeGame\\Account] 1700000000
        "email"="someone@example.com"

        [Software\\Wine\\Mac Driver] 1700000000
        "RetinaMode"="n"
        """#.utf8))
        let text = try #require(AdvancedDiagnostics.wineSettings(inPrefix: dir.url.appendingPathComponent("prefix")))
        #expect(text.contains("DllOverrides") && text.contains(#""version"="native,builtin""#) && text.contains("RetinaMode"))
        #expect(!text.contains("SomeGame") && !text.contains("someone@example.com"))
        #expect(AdvancedDiagnostics.wineSettings(inPrefix: dir.url.appendingPathComponent("nowhere")) == nil)
    }

    @Test func aCheckedRunTurnsOnTheChecksAndTheGamesOwnVariablesStillWin() throws {
        let dir = TempDir()
        var game = makeGame(in: dir)
        let prefix = makeInitializedPrefix(in: dir)
        let runtime = makeFakeRuntime(in: dir)
        let usual = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions()).environment
        #expect(usual["MTL_DEBUG_LAYER"] == nil)
        #expect(usual["WINEDEBUG"]?.contains("+seh") == false)
        let checked = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions(checkedRun: true)).environment
        #expect(checked["MTL_DEBUG_LAYER"] == "1")
        // Errors are reported in the log, never by ending the game; the checks' warnings would bury them.
        #expect(checked["MTL_DEBUG_LAYER_ERROR_MODE"] == "nslog")
        #expect(checked["MTL_DEBUG_LAYER_WARNING_MODE"] == "ignore")
        #expect(checked["DXMT_LOG_LEVEL"] == "debug")
        #expect(checked["WINEDEBUG"]?.contains("+seh") == true && checked["WINEDEBUG"]?.contains("+loaddll") == true)
        #expect(checked["WINEDEBUG"]?.contains("trace+msgbox") == true)
        game.environment = ["MTL_DEBUG_LAYER": "0"]
        #expect(try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions(checkedRun: true)).environment["MTL_DEBUG_LAYER"] == "0")
        // Verbose logging already has both channels: they aren't added twice.
        #expect(AdvancedDiagnostics.wineDebug(adding: LogLevel.verbose.wineDebug) == LogLevel.verbose.wineDebug + ",+plugplay,warn+hid")
    }

    @Test func theSectionsOfAnAdvancedReport() {
        let dir = TempDir()
        var game = makeGame(in: dir)
        game.name = "Test Game"
        dir.write("Logs/test-game-20261217-100000.log", Data("[Alloy] Starting wine".utf8))
        let settings = AppSettings(supportDirectory: dir.url)
        let sections = AdvancedDiagnostics.sections(game: game, prefix: nil, logsDirectory: dir.url.appendingPathComponent("Logs"),
                                                    appSettings: settings, display: "1800×1169 points at 2×, 120 Hz", checkedRun: true)
        let titles = sections.map(\.title)
        #expect(titles.contains("Every setting of the game") && titles.contains("Alloy's settings") && titles.contains("Files in the game's folder"))
        #expect(titles.contains("Complete log: test-game-20261217-100000.log"))
        #expect(sections.first?.text.contains("checked test run") == true)
        #expect(sections.first { $0.title == "Mac, more" }?.text.contains("120 Hz") == true)
        // The home folder's path is not in any of it.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(!sections.contains { $0.text.contains(home) })
    }

    @Test func thanksAreForPeopleWhoUsedAlloyBeforeAndOnlyOnce() {
        #expect(TestersThanks.isDue(thankedFor: nil, usedAlloyBefore: true))
        #expect(!TestersThanks.isDue(thankedFor: nil, usedAlloyBefore: false))
        #expect(!TestersThanks.isDue(thankedFor: TestersThanks.version, usedAlloyBefore: true))
        #expect(TestersThanks.switchButton(1) == "Try Alloy's Engine for 1 Game")
        #expect(TestersThanks.switchButton(3) == "Try Alloy's Engine for 3 Games")
        #expect(TestersThanks.noticeBoard.absoluteString == "https://flake.co.in/#notices")
        // What the owner asked it to say (3.1): thanks for staying, check your report on the notice board, switch back.
        let text = TestersThanks.paragraphs.joined(separator: " ")
        #expect(text.contains("grateful") && text.contains("notice board") && text.contains("diagnostics") && TestersThanks.title.contains("staying with Alloy"))
        #expect(TestersThanks.trialText.contains("switch back") && TestersThanks.trialText.contains("Tick the games")
                && TestersThanks.trialTitle.contains("switch back"))
        // 21 Dec: games are picked one by one, and it says Alloy's engine is the one for maximum performance.
        #expect(TestersThanks.performanceTitle == "For maximum performance, use Alloy's engine")
        #expect(TestersThanks.noTrialText.contains("already on it") && TestersThanks.onAlloyEngine == "On Alloy's engine")
    }

    @Test func aGameRemembersWhereItWasBeforeTryingAlloysEngineAgain() throws {
        let dir = TempDir()
        var game = makeGame(in: dir)
        #expect(game.backendBeforeAlloyEngineTrial == nil)
        game.backendBeforeAlloyEngineTrial = .d3dMetal
        let back = try JSONDecoder().decode(Game.self, from: JSONEncoder().encode(game))
        #expect(back.backendBeforeAlloyEngineTrial == .d3dMetal)
    }
}
