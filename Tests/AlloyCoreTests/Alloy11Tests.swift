import Foundation
import Testing
@testable import AlloyCore

@Suite struct OnlineArtworkTests {
    let items = [
        OnlineArtwork.SearchItem(type: "app", name: "Cyberpunk 2077: Phantom Liberty", id: 2138330),
        OnlineArtwork.SearchItem(type: "app", name: "Cyberpunk 2077", id: 1091500),
        OnlineArtwork.SearchItem(type: "app", name: "Risk of Rain 2", id: 632360),
    ]

    @Test func picksTheSameNameNotADLC() {
        #expect(OnlineArtwork.bestMatch(for: "Cyberpunk 2077", in: items)?.id == 1091500)
        #expect(OnlineArtwork.bestMatch(for: "cyberpunk 2077 (D3DMetal)", in: items)?.id == 1091500)
        #expect(OnlineArtwork.bestMatch(for: "Risk of Rain 2", in: items)?.id == 632360)
    }

    @Test func showsNothingRatherThanAnotherGamesArt() {
        #expect(OnlineArtwork.bestMatch(for: "My Own Game", in: items) == nil)
        #expect(OnlineArtwork.bestMatch(for: "", in: items) == nil)
        #expect(OnlineArtwork.bestMatch(for: "Cy", in: items) == nil)
    }

    @Test func sendsOnlyTheName() {
        let url = OnlineArtwork.searchURL(for: "Cyberpunk 2077 Launcher")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(url.host == "store.steampowered.com")
        #expect(query.first { $0.name == "term" }?.value == "Cyberpunk 2077")
        #expect(Set(query.map(\.name)) == ["term", "cc", "l"])
    }

    @Test func readsSteamsSearchAnswer() {
        let json = #"{"total":1,"items":[{"type":"app","name":"Cyberpunk 2077","id":1091500,"price":{"final":1799}}]}"#
        #expect(OnlineArtwork.decodeSearch(Data(json.utf8)) == [.init(type: "app", name: "Cyberpunk 2077", id: 1091500)])
        #expect(OnlineArtwork.decodeSearch(Data("not json".utf8)).isEmpty)
    }

    @Test func keepsImagesPerGame() {
        let dir = TempDir()
        let id = UUID()
        #expect(OnlineArtwork.saved(for: id, supportDirectory: dir.url).isEmpty)
        dir.write("Artwork/\(id.uuidString)/header.jpg", Data([1]))
        #expect(OnlineArtwork.saved(for: id, supportDirectory: dir.url).hero?.lastPathComponent == "header.jpg")
        dir.write("Artwork/\(id.uuidString)/hero.jpg", Data([1]))
        #expect(OnlineArtwork.saved(for: id, supportDirectory: dir.url).hero?.lastPathComponent == "hero.jpg")
        OnlineArtwork.forget(id, supportDirectory: dir.url)
        #expect(OnlineArtwork.saved(for: id, supportDirectory: dir.url).isEmpty)
    }
}

@Suite struct UsageCountTests {
    func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    @Test func countsEachMacOnceADayWithoutAnID() throws {
        var memory = UsageCount.Memory()
        let first = try #require(UsageCount.due(now: date("2026-11-30T10:00:00Z"), memory: memory, version: "1.1"))
        #expect(first == .init(firstToday: true, firstThisWeek: true, firstThisMonth: true, firstEver: true, version: "1.1"))
        UsageCount.record(now: date("2026-11-30T10:00:00Z"), into: &memory)
        #expect(UsageCount.due(now: date("2026-11-30T23:59:00Z"), memory: memory, version: "1.1") == nil)

        // Tuesday of the same ISO week, now in December.
        let next = try #require(UsageCount.due(now: date("2026-12-01T08:00:00Z"), memory: memory, version: "1.1"))
        #expect(!next.firstThisWeek && next.firstThisMonth && !next.firstEver)
        UsageCount.record(now: date("2026-12-01T08:00:00Z"), into: &memory)
        let monday = try #require(UsageCount.due(now: date("2026-12-07T08:00:00Z"), memory: memory, version: "1.1"))
        #expect(monday.firstThisWeek && !monday.firstThisMonth)

        // All that is sent: four yes/no answers and the version.
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(monday)) as! [String: Any]
        #expect(Set(json.keys) == ["firstToday", "firstThisWeek", "firstThisMonth", "firstEver", "version"])
    }

    @Test func goesBesideTheFeedbackAddress() {
        let feedback = URL(string: "https://flake.co.in/api/feedback")!
        #expect(UsageCount.endpoint(from: feedback)?.absoluteString == "https://flake.co.in/api/feedback/usage")
        #expect(SupportReport.endpoint(from: feedback)?.absoluteString == "https://flake.co.in/api/feedback/diagnostics")
        #expect(UsageCount.endpoint(from: nil) == nil)
    }
}

@Suite struct SupportReportTests {
    @Test func removesHomeFoldersAndKeepsLongLogsShort() {
        let home = NSHomeDirectory()
        let note = "It crashed in \(home)/Games token=abcdef0123456789abcdef"
        let report = SupportReport(game: "Game", alloyVersion: "1.1", note: note, body: String(repeating: "line\n", count: 200_000))
        #expect(!report.note.contains(home))
        #expect(report.body.utf8.count < SupportReport.maxBytes)
        #expect(report.body.contains("middle of the log left out"))
    }

    @Test func composesWhatADeveloperNeeds() {
        let dir = TempDir()
        let game = makeGame(in: dir)
        let traits = GameTraits(usage: [.d3d12], machine: .x64, dlss: [.upscaling, .streamline])
        let report = DiagnosticReport(game: game, runtime: nil, prefix: nil, state: nil, findings: [], log: "err: something\n")
        let text = SupportReport.compose(report: report, alloyVersion: "1.1 (Test)", traits: traits, runtime: nil, prefix: nil,
                                         graphics: game.graphics)
        for part in ["## Alloy", "1.1 (Test)", "## Mac", "Mac model", "Chip", "NVIDIA Streamline", "## Graphics settings", "err: something"] {
            #expect(text.contains(part), "missing \(part)")
        }
        #expect(!text.contains(NSHomeDirectory()))
    }
}

@Suite struct CrashStreakTests {
    @Test func suggestsSendingOnceAfterThreeFailedStartsInARow() {
        var count = 0
        var suggested: [Bool] = []
        for state in [LaunchState.exited(code: 1), .terminatedBySignal(11), .failed("no"), .exited(code: 3), .terminatedBySignal(6)] {
            let r = CrashStreak.record(state, ranFor: 5, count: count)
            count = r.count
            suggested.append(r.suggest)
        }
        #expect(suggested == [false, false, true, false, false])
    }

    @Test func aGoodRunOrStoppingItResetsTheCount() {
        #expect(CrashStreak.record(.exited(code: 0), ranFor: 5, count: 1) == (0, false))
        #expect(CrashStreak.record(.exited(code: 1), ranFor: 600, count: 1) == (0, false))
        // Stopped by the person (SIGTERM, SIGKILL) isn't a crash.
        #expect(CrashStreak.record(.terminatedBySignal(15), ranFor: 5, count: 1) == (0, false))
        #expect(CrashStreak.record(.terminatedBySignal(9), ranFor: 5, count: 1) == (0, false))
    }

    @Test func saysWhenProblemsAreUsuallyFixed() {
        #expect(CrashStreak.message.contains("Usually problems are fixed within a week"))
    }
}

@Suite struct SteamOverlayTests {
    @Test func readsAProcessArgumentsAndEnvironment() {
        let me = WineProcesses.commandLine(of: getpid())
        #expect(me.arguments.first == CommandLine.arguments.first)
        #expect(me.environment["HOME"] == ProcessInfo.processInfo.environment["HOME"])
    }

    @Test func noSteamInAnEmptyFolder() {
        #expect(!WineProcesses.steamIsRunning(in: URL(fileURLWithPath: "/nonexistent-prefix")))
    }

    @Test func overlayIsLeftOutUnlessTurnedOn() throws {
        let dir = TempDir()
        let game = makeGame(in: dir)
        let prefix = makeInitializedPrefix(in: dir)
        let runtime = makeFakeRuntime(in: dir)
        let backend = WineBackend(installRoots: [], managedRuntimesDirectory: dir.url)
        let off = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions(metalGuardLibrary: nil))
        #expect(off.environment["WINEDLLOVERRIDES"]?.contains(SteamOverlay.disabled) == true)
        #expect(off.environment["MVK_CONFIG_LOG_LEVEL"] == "1")
        let on = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime,
                                           options: LaunchOptions(logLevel: .verbose, metalGuardLibrary: nil, steamOverlay: true))
        #expect(on.environment["WINEDLLOVERRIDES"]?.contains("gameoverlayrenderer") != true)
        #expect(on.environment["MVK_CONFIG_LOG_LEVEL"] == nil)
    }
}
