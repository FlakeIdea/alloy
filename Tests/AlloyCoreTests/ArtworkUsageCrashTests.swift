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
        #expect(me?.arguments.first == CommandLine.arguments.first)
        #expect(me?.environment["HOME"] == ProcessInfo.processInfo.environment["HOME"])
    }

    /// As read from a Windows program Wine started (2026-11-29): Wine had rewritten the arguments and cleared the rest
    /// of their space, so the reader stopped there and never saw WINEPREFIX, and Alloy thought Steam wasn't open.
    @Test func readsAWindowsProgramWhoseArgumentsWineCleared() {
        func bytes(_ s: String) -> [UInt8] { Array(s.utf8) + [0] }
        var buffer = withUnsafeBytes(of: Int32(2)) { Array($0) }
        buffer += bytes("/var/folders/x/T/winetemp-1/steam.exe.app/Contents/MacOS/steam.exe") + [0, 0, 0]
        buffer += bytes("/Users/a/Prefixes/steam-1/drive_c/Program Files (x86)/Steam/steam.exe")
        buffer += [UInt8](repeating: 0, count: 40)
        buffer += bytes("WINEPREFIX=/Users/a/Prefixes/steam-1") + bytes("HOME=/Users/a")
        let line = WineProcesses.parse(buffer)
        #expect(line?.programName == "steam.exe")
        #expect(line?.environment["WINEPREFIX"] == "/Users/a/Prefixes/steam-1")
        #expect(line?.environment["HOME"] == "/Users/a")
        let found = WineProcesses.steamIsRunning(in: URL(fileURLWithPath: "/Users/a/Prefixes/steam-1"), among: [line!])
        #expect(found)
        #expect(!WineProcesses.steamIsRunning(in: URL(fileURLWithPath: "/Users/a/Prefixes/other"), among: [line!]))
    }

    /// Steam half closed after a game: steam.exe gone, its web helper and service still running.
    @Test func findsSteamLeftOverWithoutItsMainProgram() {
        func process(_ program: String, _ prefix: String = "/p/steam") -> ProcessCommandLine {
            ProcessCommandLine(pid: 1, executable: program, arguments: ["C:\\Steam\\\(program)"], environment: ["WINEPREFIX": prefix])
        }
        let wine = [process("explorer.exe"), process("services.exe"), process("winedevice.exe")]
        let leftovers = wine + [process("steamwebhelper.exe"), process("steamservice.exe")]
        let steam = URL(fileURLWithPath: "/p/steam")
        #expect(WineProcesses.onlySteamLeftovers(in: steam, among: leftovers))
        // Steam itself still open, a game still running, or nothing of Steam's: not leftovers.
        #expect(!WineProcesses.onlySteamLeftovers(in: steam, among: leftovers + [process("steam.exe")]))
        #expect(!WineProcesses.onlySteamLeftovers(in: steam, among: leftovers + [process("game.exe")]))
        #expect(!WineProcesses.onlySteamLeftovers(in: steam, among: wine))
        // Only this environment's processes count.
        #expect(!WineProcesses.onlySteamLeftovers(in: URL(fileURLWithPath: "/p/other"), among: leftovers))
    }

    /// steam.exe steam://rungameid/… handed the game to Steam and exited: Alloy follows the game's own process.
    @Test func findsTheGameSteamStartedAfterTheHandOff() {
        func process(_ pid: pid_t, _ program: String, _ prefix: String = "/p/steam") -> ProcessCommandLine {
            ProcessCommandLine(pid: pid, executable: program, arguments: ["C:\\Games\\\(program)"], environment: ["WINEPREFIX": prefix])
        }
        let steam = URL(fileURLWithPath: "/p/steam")
        let background = [process(1, "explorer.exe"), process(2, "steam.exe"), process(3, "steamwebhelper.exe"),
                          process(4, "services.exe"), process(5, "wineserver")]
        // Not started yet.
        #expect(WineProcesses.handedOffGame(in: steam, expected: "GeometryDash.exe", among: background) == nil)
        // The named program, even beside another Windows program.
        let running = background + [process(8, "crashpad.exe"), process(9, "geometrydash.exe")]
        #expect(WineProcesses.handedOffGame(in: steam, expected: "GeometryDash.exe", among: running) == 9)
        // Steam's files didn't name it: the one program that isn't Steam's or Wine's.
        #expect(WineProcesses.handedOffGame(in: steam, expected: nil, among: background + [process(7, "game.exe")]) == 7)
        // Another environment's game doesn't count.
        #expect(WineProcesses.handedOffGame(in: steam, expected: nil, among: background + [process(6, "game.exe", "/p/other")]) == nil)
    }

    /// The flood seen on 2026-11-29: thousands of explorer.exe in one environment.
    @Test func stopsAnEnvironmentThatKeepsStartingItsDesktop() {
        func process(_ pid: pid_t, _ program: String, _ prefix: String) -> ProcessCommandLine {
            ProcessCommandLine(pid: pid, executable: program, arguments: ["C:\\windows\\system32\\\(program)"],
                               environment: ["WINEPREFIX": prefix])
        }
        let flooding = (1...40).map { process(pid_t(100 + $0), "explorer.exe", "/p/flood") } + [process(99, "game.exe", "/p/flood")]
        let normal = [process(10, "explorer.exe", "/p/steam"), process(11, "steam.exe", "/p/steam"),
                      process(12, "explorer.exe", "/p/steam")]
        let notAlloys = (1...40).map { process(pid_t(500 + $0), "explorer.exe", "/p/bottle") }
        let found = WineRunawayGuard.runaways(in: flooding + normal + notAlloys, watched: ["/p/flood", "/p/steam"])
        #expect(found.count == 1)
        #expect(found.first?.prefix == "/p/flood")
        #expect(found.first?.desktops == 40)
        #expect(found.first?.pids.count == 41)
        #expect(found.first?.reason.contains("explorer.exe") == true)
        let many = (1...301).map { process(pid_t(1000 + $0), "worker.exe", "/p/steam") }
        #expect(WineRunawayGuard.runaways(in: many, watched: ["/p/steam"]).first?.processes == 301)
        #expect(WineRunawayGuard.runaways(in: Array(many.prefix(300)), watched: ["/p/steam"]).isEmpty)
    }

    @Test func refusesEnginesInFoldersWithTooLongAPath() {
        #expect(EnginePath.problem(with: URL(fileURLWithPath: "/Users/a/Library/Application Support/Alloy/Runtimes/alloy-dxmt-0.80-cx26.3-10/wine")) == nil)
        let deep = URL(fileURLWithPath: "/Users/a/" + String(repeating: "x", count: 230) + "/wine")
        #expect(EnginePath.problem(with: deep)?.contains("200 characters") == true)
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
