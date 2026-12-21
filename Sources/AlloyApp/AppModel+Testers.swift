import AppKit
import AlloyCore
import Foundation

/// The thank-you people who used Alloy before this update see once (`TestersThanks`), with its invitation to try
/// Alloy's engine again, and advanced diagnostics (`AdvancedDiagnostics`): the longer report and the checked run.
extension AppModel {
    // MARK: Thanks, once after the update

    /// At launch. Someone installing Alloy for the first time hasn't tested anything: they are not shown it, now or later.
    func offerTestersThanksIfDue(usedAlloyBefore: Bool) {
        guard settings.thankedForVersion != TestersThanks.version else { return }
        if TestersThanks.isDue(thankedFor: settings.thankedForVersion, usedAlloyBefore: usedAlloyBefore) {
            showingTestersThanks = true
        } else {
            settings.thankedForVersion = TestersThanks.version
            saveSettings()
        }
    }

    /// Closed with either button: not shown again.
    func closeTestersThanks() {
        showingTestersThanks = false
        guard settings.thankedForVersion != TestersThanks.version else { return }
        settings.thankedForVersion = TestersThanks.version
        saveSettings()
    }

    // MARK: Alloy's engine, tried again

    /// Games on another engine (D3DMetal, DXVK, WineD3D, Compatibility mode) that Alloy's engine can run where they
    /// are: the ones a person moved off it (or that started elsewhere) and can be asked to try on it again. A DirectX
    /// 12-only game needs the engine's own DirectX 12, which needs macOS 15.
    var alloyEngineTrialCandidates: [Game] {
        thanksGames.filter { game in
            guard game.graphics.backend != .dxmt,
                  backendOptions(for: game).contains(where: { $0.kind == .dxmt && $0.option == .here }) else { return false }
            if needsDirectX12(game) {
                return runtime(for: game)?.hasDXMTD3D12 == true && DirectX12OnAlloy.systemAllows()
            }
            return true
        }
    }

    /// The games the thank-you lists: games, not apps or store launchers.
    var thanksGames: [Game] {
        games.filter { !$0.isApp && !$0.isCustomStore && (GameStore.store(for: $0) == nil || StoreLibraryScanner.startsAGame($0)) }
    }

    /// Puts the chosen games on Alloy's engine and remembers where each was, so its page can put it back. A game that
    /// failed on the engine before starts with a clean count: two bad runs offer D3DMetal again, as for any game.
    @discardableResult
    func tryAlloyEngineAgain(_ ids: Set<UUID>) -> Int {
        var moved = 0
        for game in alloyEngineTrialCandidates where ids.contains(game.id) {
            var g = game
            g.backendBeforeAlloyEngineTrial = game.graphics.backend
            g.graphics.backend = .dxmt
            g.alloyEngineFailures = 0
            g.declinedAlloyEngine = false
            save(g)
            moved += 1
        }
        return moved
    }

    /// The path a game was on before its try on Alloy's engine, while that try is under way.
    func alloyEngineTrialPrevious(_ game: Game) -> GraphicsBackendKind? {
        guard game.graphics.backend == .dxmt, let previous = game.backendBeforeAlloyEngineTrial, previous != .dxmt,
              backendOptions(for: game).contains(where: { $0.kind == previous }) else { return nil }
        return previous
    }

    /// "Switch back" on the game's page.
    func endAlloyEngineTrial(_ game: Game) {
        guard let previous = alloyEngineTrialPrevious(game) else { return }
        var g = game
        g.backendBeforeAlloyEngineTrial = nil
        save(g)
        guard chooseBackend(previous, for: g) != nil else { return }
        showDone("\(game.name) is back on \(previous.shortName)", "Thank you for trying Alloy's engine. Start the game again to play.")
    }

    // MARK: Advanced diagnostics

    /// The Mac's main display, for an advanced report: size, scale, refresh rate, and how far above normal white it can go.
    static func displayDescription() -> String? {
        guard let screen = NSScreen.main else { return nil }
        let size = screen.frame.size
        var text = "\(Int(size.width))×\(Int(size.height)) points at \(String(format: "%g", screen.backingScaleFactor))×, \(DisplayInfo.refreshRate()) Hz"
        let headroom = screen.maximumPotentialExtendedDynamicRangeColorComponentValue
        if headroom > 1 { text += String(format: ", HDR up to %.1f× normal white", headroom) }
        if NSScreen.screens.count > 1 { text += ", \(NSScreen.screens.count) displays connected" }
        return text
    }

    /// The report that is sent while "Send advanced diagnostics" is on: the usual one, then everything
    /// `AdvancedDiagnostics` adds. Read off the main thread: a game's folder can hold tens of thousands of files.
    func advancedSupportReport(for game: Game, note: String, checkedRun: Bool) async -> SupportReport {
        let usual = supportReport(for: game, note: note)
        let prefix = prefix(game.prefixID)
        let logs = logsDirectory
        let appSettings = settings
        let display = Self.displayDescription()
        let extra = await Task.detached(priority: .utility) {
            AdvancedDiagnostics.sections(game: game, prefix: prefix, logsDirectory: logs, appSettings: appSettings,
                                         display: display, checkedRun: checkedRun)
        }.value
        var body = usual.body
        for section in extra { body += "\n## \(section.title)\n\(section.text)\n" }
        return SupportReport(game: game.name, alloyVersion: Flake.displayVersion, note: note, body: body, advanced: true)
    }

    /// From Diagnostics, with advanced diagnostics on: starts the game once with the checks; its report is sent when
    /// it closes (`checkedRunEnded`).
    func runWithChecks(_ game: Game) {
        guard settings.sendAdvancedDiagnostics, !state(of: game.id).isRunning else { return }
        checkedRuns.insert(game.id)
        requestLaunch(game)
    }

    /// When any run of the game ends. True when it was a checked run, whose report is then on its way.
    @discardableResult
    func checkedRunEnded(_ gameID: UUID) -> Bool {
        guard checkedRuns.remove(gameID) != nil, let game = game(gameID) else { return false }
        guard settings.sendAdvancedDiagnostics else { return true }
        sendDiagnostics(for: game, note: "Sent by itself after a checked test run (advanced diagnostics).", sentBy: .automatic, emailIfOffline: false,
                        checkedRun: true)
        showDone("The test run's report is on its way", "Thank you. \(game.name)'s report, with what the graphics checks found, is being sent to Flake. If Flake replies, you'll find it under Messages.")
        return true
    }
}
