import Foundation

/// What Steam's own updater is doing right now, read from the end of `Steam/logs/bootstrap_log.txt`.
///
/// Steam updates itself before it shows anything else, with only its small "Updating Steam…" window on screen, and
/// a new Steam does that twice in a row: Valve's installer still carries a 2024 32-bit Steam, which first updates to
/// the last 32-bit client (328 MB) and then to the 64-bit one (257 MB). Measured 17 Dec 2026 in a fresh environment:
/// 585 MB before the sign-in window, 30 minutes at 0.5 MB a second. Alloy didn't know about any of it: Play gave
/// Steam 90 seconds, then started the game beside a Steam that was still downloading, and (with a game running)
/// moved Steam to background priority, which slows its download and unpacking further.
public enum SteamSelfUpdate: Equatable, Sendable {
    /// Downloading its update; both are 0 until Steam has said how much there is.
    case downloading(doneKB: Int, totalKB: Int)
    /// Unpacking and installing what it downloaded (about a minute, with nothing new in the log meanwhile).
    case installing
    /// Steam gave up: "Steam needs to be online to update". It shows that in a box and closes.
    case offline

    /// What a new Steam downloads before its sign-in window, in MB (328 + 257, 17 Dec 2026).
    public static let firstStartMegabytes = 585

    /// Still at work (not given up).
    public var isWorking: Bool { self != .offline }

    /// One line for a game's page.
    public var summary: String {
        switch self {
        case .downloading(let done, let total) where total > 0:
            return "Steam is updating itself: \(done / 1024) of \(total / 1024) MB downloaded. Its own “Updating Steam…” window shows the same."
        case .downloading:
            return "Steam is checking for its update."
        case .installing:
            return "Steam is installing its update. This takes about a minute."
        case .offline:
            return "Steam couldn’t download its update: it lost its connection. Start it again and it carries on with what it already has."
        }
    }

    /// A few words for the Play button while it waits.
    public var buttonLabel: String {
        switch self {
        case .downloading(let done, let total) where total > 0: return "Steam Updating… \(min(99, done * 100 / total))%"
        case .downloading: return "Steam Updating…"
        case .installing: return "Steam Installing Update…"
        case .offline: return "Steam Update Stopped"
        }
    }

    /// How long a line stays believable with nothing written after it: Steam's own download gives up after a minute
    /// without data, and unpacking writes nothing for 40 seconds.
    static let quietLimit: TimeInterval = 300
    /// "Steam needs to be online" is worth showing for this long after Steam closed.
    static let offlineLimit: TimeInterval = 1800

    /// The updater's state in this Steam folder, or nil when it isn't updating (or the log has gone quiet).
    public static func state(steamFolder: URL, now: Date = Date(), fileManager: FileManager = .default) -> SteamSelfUpdate? {
        let log = steamFolder.appendingPathComponent("logs/bootstrap_log.txt")
        guard let modified = (try? fileManager.attributesOfItem(atPath: log.path))?[.modificationDate] as? Date else { return nil }
        let quiet = now.timeIntervalSince(modified)
        guard quiet < offlineLimit, let handle = try? FileHandle(forReadingFrom: log) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 6000 ? size - 6000 : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        return state(logTail: String(decoding: data, as: UTF8.self), quietFor: quiet)
    }

    /// `logTail` is the end of bootstrap_log.txt; `quietFor` is how long ago Steam last wrote to it.
    static func state(logTail: String, quietFor quiet: TimeInterval) -> SteamSelfUpdate? {
        var closed = false
        for line in logTail.split(whereSeparator: \.isNewline).reversed() {
            // Lines read "[2026-12-17 10:51:32] Downloading update (102,367 of 103,599 KB)...".
            let text = line.drop { $0 != "]" }.dropFirst().trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("Startup - updater built") { return nil }          // this start has said nothing about an update
            if text == "Shutdown" { closed = true; continue }
            if text.contains("Steam needs to be online to update") { return .offline }
            if closed { return nil }                                             // closed for another reason
            if text.hasPrefix("Downloading update (") {
                guard quiet < quietLimit else { return nil }
                let numbers = text.split(whereSeparator: { !$0.isNumber && $0 != "," })
                    .compactMap { Int($0.replacingOccurrences(of: ",", with: "")) }
                return numbers.count >= 2 ? .downloading(doneKB: numbers[0], totalKB: numbers[1]) : .downloading(doneKB: 0, totalKB: 0)
            }
            if text.hasPrefix("Downloading update...") || text.hasPrefix("Checking for available updates") {
                return quiet < 60 ? .downloading(doneKB: 0, totalKB: 0) : nil
            }
            if text.hasPrefix("Extracting package") || text.hasPrefix("Installing update") {
                return quiet < quietLimit ? .installing : nil
            }
            // With Steam already open, a finished download waits for the next start: nothing follows it. On a start
            // that is updating, "Extracting package..." follows within seconds.
            if text.hasPrefix("Download complete") { return quiet < 20 ? .installing : nil }
            if text.hasPrefix("Update complete") || text.hasPrefix("Verification complete") || text.hasPrefix("Nothing to do")
                || text.hasPrefix("Download skipped") || text.hasPrefix("Error:") { return nil }
        }
        return nil
    }
}

/// A game Alloy asked Steam to start (`steam://rungameid/…`) that hasn't appeared. Steam often stops at a question in
/// its own window first: which way to start the game (DirectX 11 or 12, a launcher), or what to do about cloud saves
/// that differ. Its window can be behind Alloy's, and Alloy only showed the game as starting.
public enum SteamHandOff {
    /// How long Steam gets before Alloy says anything.
    public static let noteAfter: TimeInterval = 60

    public static let waitingNote = "Steam hasn't started the game yet. It may be waiting for an answer in its own window "
        + "(which way to start the game, or a cloud-sync question). Open Steam's window to check."

    /// Why Steam starts the game, in the run's log, when Steam is open and not signed in.
    public static let notSignedInReason = "Steam is open but hasn't signed in yet"

    /// Steam open and not signed in (signed out because the account signed in elsewhere, or offline: "No connection").
    /// Alloy can't start the game itself then, so Steam starts it with Steam's settings, and Steam may ask about cloud
    /// saves first. Before, this was only a line in the log (21 Dec, Hogwarts Legacy after a "Session Replaced").
    public static func notSignedInFinding() -> DiagnosticFinding {
        DiagnosticFinding(
            kind: .steamWaiting, severity: .warning,
            title: "Steam isn't signed in",
            detail: "Steam is open but not connected to your account, so Alloy couldn't start the game itself with "
                + "its own settings. Steam starts it instead, with the settings Steam was opened with, and may first "
                + "ask about cloud saves in its own window.",
            suggestion: "Sign in to Steam, or quit Steam and press Play again so Alloy opens it for you.",
            subject: "steam-not-signed-in")
    }

    /// Added to the run's log when the game appears after `waitingNote`: whatever Steam was waiting for is answered.
    public static let startedNote = "Steam started the game"

    /// What `waitingNote` means for the player, shown with the game's findings (on its page and under Diagnostics)
    /// from the moment the line is written: before, it was only a line in the log.
    public static func waitingFinding(evidence: String? = nil) -> DiagnosticFinding {
        DiagnosticFinding(
            kind: .steamWaiting, severity: .warning,
            title: "Steam may be waiting for you",
            detail: "Alloy asked Steam to start the game, and no game appeared within a minute. Steam may be showing "
                + "a question in its own window: which way to start the game, a cloud-save conflict, an update or a "
                + "first-time setup. Its window can be behind Alloy's.",
            suggestion: "Bring Steam's window to the front and answer it.",
            subject: "steam-waiting", evidence: evidence)
    }

    /// The finding for a run's log: `waitingNote` was written and the game didn't appear after it (`startedNote`).
    public static func waitingFinding<Lines: Sequence>(in lines: Lines) -> DiagnosticFinding? where Lines.Element: StringProtocol {
        var waiting: String?
        for line in lines {
            if line.contains("[Alloy] " + waitingNote) { waiting = String(line) }
            else if line.contains("[Alloy] " + startedNote) { waiting = nil }
        }
        return waiting.map { waitingFinding(evidence: $0) }
    }

    /// Whether to add `waitingNote` to the run's log now: once, after a minute without the game, while Steam is
    /// running and not updating itself (an update is said elsewhere, and takes as long as it takes).
    public static func shouldNoteWaiting(waited: TimeInterval, gameAppeared: Bool, steamRunning: Bool,
                                         steamUpdating: Bool, alreadyNoted: Bool) -> Bool {
        !alreadyNoted && !gameAppeared && steamRunning && !steamUpdating && waited >= noteAfter
    }
}

/// The end of Steam's updater log for a report: what the updater did, and when Steam restarted itself or shut down.
/// Players' reports (3.0.2): Steam restarted itself after its update (code 42), and the new copy closed 30 to 60
/// seconds later with nothing in Wine's output to say why. Only this log goes into a report: Steam's other logs hold
/// the account and the store pages visited.
public enum SteamUpdaterLog {
    public static let sectionTitle = "Steam's updater log (bootstrap_log.txt, end, redacted)"

    /// Whether a report about this entry gets the log: Steam itself, or a game started through Steam whose run saw
    /// Steam restart itself.
    public static func belongsInReport(executable: URL, arguments: [String], log: String) -> Bool {
        guard executable.lastPathComponent.lowercased() == "steam.exe" else { return false }
        let startsAGame = arguments.contains { $0.lowercased().hasPrefix("steam://rungameid/") || $0.lowercased() == "-applaunch" }
        return !startsAGame || log.contains("exited with code 42")
    }

    /// The last `lines` lines of `<Steam>/logs/bootstrap_log.txt`, redacted; nil when it is missing, empty, or last
    /// written more than a minute before `since` (the run's start: an older log is about another run).
    public static func tail(steamFolder: URL, since: Date?, lines: Int = 60) -> [String]? {
        let log = steamFolder.appendingPathComponent("logs/bootstrap_log.txt")
        guard let modified = (try? FileManager.default.attributesOfItem(atPath: log.path))?[.modificationDate] as? Date,
              since.map({ modified >= $0.addingTimeInterval(-60) }) ?? true,
              let handle = try? FileHandle(forReadingFrom: log) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let window: UInt64 = 32_000
        try? handle.seek(toOffset: size > window ? size - window : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        var all = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        if size > window, !all.isEmpty { all.removeFirst() }          // read from the middle of a line
        let kept = all.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(lines)
        return kept.isEmpty ? nil : kept.map { LogRedactor.redact($0) }
    }
}

/// The end of Steam's connection log for a report about Steam that never signed in ("can't reach Steam's servers"):
/// which servers Steam tried and what each attempt ended with. Without it such a report shows only that Steam opened.
/// The log names the account's number and network addresses, so those are taken out: only the states, the
/// connection kinds and the result codes stay. Not added once Steam has signed in during the run.
public enum SteamConnectionLog {
    public static let sectionTitle = "Steam's connection log (connection_log.txt, end, account and addresses removed)"

    public static func belongsInReport(executable: URL, arguments: [String], connectionLog: String, since: Date?) -> Bool {
        guard executable.lastPathComponent.lowercased() == "steam.exe" else { return false }
        return !SteamDirectLaunch.signedIn(connectionLog: connectionLog, since: since ?? .distantPast)
    }

    /// One line with every account number and network address replaced.
    public static func scrub(_ line: String) -> String {
        var out = LogRedactor.redact(line)
        for (pattern, with) in [(#"\[[A-Za-z]:\d+:\d+(:\d+)?\]"#, "[account]"),
                                (#"\b7656\d{13}\b"#, "<account>"),
                                (#"\b\d{1,3}(\.\d{1,3}){3}(:\d+)?\b"#, "<address>"),
                                (#"\[?[0-9A-Fa-f]{0,4}(:[0-9A-Fa-f]{0,4}){3,7}\]?(:\d+)?"#, "<address>"),
                                (#"(?i)\b[a-z0-9.-]+\.(steamserver\.net|valve\.net|steampowered\.com|steamcontent\.com)(:\d+)?\b"#, "<steam server>")] {
            out = out.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        return out
    }

    /// The last `lines` lines of `<Steam>/logs/connection_log.txt`, scrubbed, when the log was written during the run
    /// and Steam has not signed in since `since`; nil otherwise.
    public static func tail(steamFolder: URL, executable: URL, arguments: [String], since: Date?, lines: Int = 40) -> [String]? {
        let log = steamFolder.appendingPathComponent("logs/connection_log.txt")
        guard let modified = (try? FileManager.default.attributesOfItem(atPath: log.path))?[.modificationDate] as? Date,
              since.map({ modified >= $0.addingTimeInterval(-60) }) ?? true,
              let handle = try? FileHandle(forReadingFrom: log) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let window: UInt64 = 32_000
        try? handle.seek(toOffset: size > window ? size - window : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        guard belongsInReport(executable: executable, arguments: arguments, connectionLog: text, since: since) else { return nil }
        var all = text.split(whereSeparator: \.isNewline).map(String.init)
        if size > window, !all.isEmpty { all.removeFirst() }
        let kept = all.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(lines)
        return kept.isEmpty ? nil : kept.map(scrub)
    }
}

/// Follows a game Steam started when Alloy had to open Steam for it. Steam is then the run's own process and stays
/// open after the game, so the run used to end only when Steam was closed: the game looked as if it were still running
/// and had to be stopped from Alloy ("the game remains open even after you quit", The Witcher 3, a player's report). Alloy
/// looks at the game's own programs every two seconds; once they have run and then been gone for ten seconds, the game
/// has closed. Gone for a moment isn't closed: a game's launcher ends before the game shows up, and a game restarting
/// itself is away for a few seconds.
public struct GameBehindSteam: Sendable {
    public static let looksBeforeClosed = 5
    public private(set) var seen = false
    private var missing = 0

    public init() {}

    /// One look: whether any of the game's own programs runs. True once the game has run and then been gone for
    /// `looksBeforeClosed` looks in a row.
    public mutating func closed(afterLook running: Bool) -> Bool {
        if running { seen = true; missing = 0; return false }
        guard seen else { return false }
        missing += 1
        return missing >= Self.looksBeforeClosed
    }

    public static let closedNote = "The game closed. Steam, opened for it, stays open."
}
