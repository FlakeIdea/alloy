import Foundation
import Testing
@testable import AlloyCore

/// 21 Dec: Steam open but signed out ("Session Replaced", then "No connection") handed Hogwarts Legacy to Steam with
/// only a line in the log to say why.
@Suite struct SteamSignedOutTests {
    @Test func notSignedInIsAStatedFinding() {
        let finding = SteamHandOff.notSignedInFinding()
        #expect(finding.kind == .steamWaiting)
        #expect(finding.title == "Steam isn't signed in")
        #expect(finding.id != SteamHandOff.waitingFinding().id)
        #expect(!finding.detail.contains("/Users/"))
    }

    @Test func signedOutLogIsNotSignedIn() {
        let log = """
        [2026-12-21 17:11:52] [Logged On, 4, 3] [U:1:1] Logged on
        [2026-12-21 17:12:44] [Logged Off, 0, 0] [U:1:1] Session Replaced
        """
        let since = ISO8601DateFormatter().date(from: "2026-12-21T00:00:00Z")!
        #expect(!SteamDirectLaunch.signedIn(connectionLog: log, since: since, timeZone: .gmt))
    }
}
