import AppKit
import AlloyCore

/// A game opened from its shortcut in Applications ("Show in Applications" on) starts with Alloy kept out of sight:
/// the game opens, Alloy's window doesn't. Alloy comes forward by itself when the start needs the person or goes
/// wrong: a question or alert before or after Play (the file check, a newer engine, terms), Steam updating itself, the
/// start failing, or the game closing again within moments. Only for a start from the shortcut, and only when Alloy
/// wasn't already open on screen: Play in Alloy, store links and an Alloy in use are never hidden.
struct QuietStart {
    let gameID: UUID
    let requested = Date()
    /// When the game was first seen starting or running.
    var startedAt: Date?
    /// How long in a row it has been seen neither starting nor running.
    var stoppedFor = 0
}

extension AppModel {
    /// When Alloy opened: a shortcut opened in its first seconds is what launched Alloy. (Asked of the system, not a
    /// static set on first use, which would be the moment the shortcut was opened.)
    static var openedAt: Date { NSRunningApplication.current.launchDate ?? .distantPast }

    /// From `open(link:)`, for a game whose shortcut exists. False when Alloy shows as usual instead.
    func startQuietly(_ game: Game) -> Bool {
        guard shortcut(for: game) != nil else { return false }
        // Alloy already open in a window on screen: it stays as it is, and the game just starts.
        let launchedByShortcut = Date().timeIntervalSince(Self.openedAt) < 15
        let onScreen = !NSApp.isHidden && NSApp.windows.contains { $0.isVisible && $0.canBecomeMain && !$0.isMiniaturized }
        guard launchedByShortcut || !onScreen else { return false }
        quietStart = QuietStart(gameID: game.id)
        requestLaunch(game)
        if quietStartNeedsPerson() != nil { showAlloyAfterQuietStart(); return true }
        NSApp.hide(nil)
        // SwiftUI can bring the window back while it hands over the link, and Alloy activates itself when it opens.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.quietStart?.gameID == game.id, self.quietStartNeedsPerson() == nil else { return }
            NSApp.hide(nil)
        }
        watchQuietStart()
        return true
    }

    /// What needs the person now, in a word for the log, or nil.
    func quietStartNeedsPerson() -> String? {
        guard let quiet = quietStart else { return nil }
        if pendingLaunch != nil { return "the file check before the first start" }
        if alert != nil { return "an alert" }
        if sheet != nil { return "a window of Alloy's" }
        if showingTestersThanks { return "the thank-you" }
        if nudges.contains(where: { $0.beforePlay == true || ($0.gameID == quiet.gameID && $0.kind != .done) }) { return "a question about the game" }
        if let game = game(quiet.gameID) {
            if let prefixID = game.prefixID, steamUpdates[prefixID] != nil { return "Steam updating itself" }
            if case .failed = state(of: game.id) { return "the start failing" }
            if findings[game.id]?.contains(where: { $0.kind == .steamWaiting }) == true { return "Steam waiting for the person" }
        }
        return nil
    }

    private func quietStartIsUnderWay(_ id: UUID) -> Bool {
        state(of: id).isRunning || isFollowed(id) || preparing.contains(id) || launchWaiting.contains(id)
    }

    /// Checked every second while Alloy is hidden for the start. Ends when the person shows Alloy themselves, or once
    /// the game has run a while and closed.
    private func watchQuietStart() {
        quietWatch?.cancel()
        quietWatch = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, var quiet = self.quietStart else { return }
                // Shown by the person (the Dock icon, ⌘-Tab): Alloy is theirs again.
                if !NSApp.isHidden { self.quietStart = nil; return }
                if let reason = self.quietStartNeedsPerson() {
                    NSLog("Alloy: %@", "Shortcut start of a game: showing Alloy for \(reason)")
                    self.showAlloyAfterQuietStart(); return
                }
                let now = Date()
                if self.quietStartIsUnderWay(quiet.gameID) {
                    if quiet.startedAt == nil { quiet.startedAt = now }
                    quiet.stoppedFor = 0
                } else {
                    quiet.stoppedFor += 1
                }
                self.quietStart = quiet
                // A few seconds in a row, so a store handing over to a new copy of itself isn't taken for an end.
                guard quiet.stoppedFor >= 4 else {
                    // Nothing has begun at all after a minute and a half (and nothing above asked): it didn't start.
                    if quiet.startedAt == nil, now.timeIntervalSince(quiet.requested) > 90 {
                        NSLog("Alloy: %@", "Shortcut start of a game: showing Alloy, the game didn't start")
                        self.showAlloyAfterQuietStart()
                        return
                    }
                    continue
                }
                let ran = quiet.startedAt.map { now.timeIntervalSince($0) - Double(quiet.stoppedFor) } ?? 0
                if ran < 20 {
                    // Never started, or closed again within moments: Alloy shows the game's page and what it found.
                    NSLog("Alloy: %@", "Shortcut start of a game: showing Alloy, the game closed after \(Int(max(0, ran))) s")
                    self.showAlloyAfterQuietStart()
                } else {
                    // Played and closed: Alloy stays hidden; "Did the game work well?" waits in it.
                    self.quietStart = nil
                }
                return
            }
        }
    }

    /// Brings Alloy's window forward on the game's page.
    func showAlloyAfterQuietStart() {
        quietWatch?.cancel()
        quietWatch = nil
        if let id = quietStart?.gameID { selection = .library; selectedGameID = id }
        quietStart = nil
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.canBecomeMain && $0.title == "Alloy" }) ?? NSApp.windows.first(where: { $0.canBecomeMain }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
    }
}
