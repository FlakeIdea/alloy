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
