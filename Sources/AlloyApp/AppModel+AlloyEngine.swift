import AppKit
import AlloyCore
import Foundation

/// Alloy Engine (DXMT) and D3DMetal, each offered where it helps: a game that keeps failing on Alloy Engine is offered
/// D3DMetal (added first from Apple's toolkit when this Mac doesn't have it), and a game on another engine that Alloy
/// Engine can run is offered Alloy Engine. Nothing changes unless the person clicks the button.
extension AppModel {
    static func alloyEngineFailedNudgeID(_ id: UUID) -> String { "alloyEngineFailed:\(id.uuidString)" }
    static func alloyEngineNudgeID(_ id: UUID) -> String { "alloyEngine:\(id.uuidString)" }

    /// After a run on Alloy Engine: counts it if it didn't start or crashed, and from the second such run offers D3DMetal.
    func recordAlloyEngineRun(of gameID: UUID, failed: Bool) {
        guard var game = game(gameID) else { return }
        let result = AlloyEngineFailures.record(failed: failed, count: game.alloyEngineFailures)
        if result.count != game.alloyEngineFailures {
            game.alloyEngineFailures = result.count
            save(game)
        }
        if result.offer { offerD3DMetalAfterAlloyEngineFailures(game, fresh: result.count == AlloyEngineFailures.offerAt) }
    }

    /// The offer, at the bottom of the window with Alloy brought to the front (the game has just closed).
    func offerD3DMetalAfterAlloyEngineFailures(_ game: Game, fresh: Bool) {
        // A Vulkan game runs through MoltenVK either way: D3DMetal can't change it.
        guard game.graphics.backend == .dxmt, !((traits[game.id] ?? scans.saved(for: game))?.vulkanOnly ?? false),
              let option = backendOptions(for: game).first(where: { $0.kind == .d3dMetal })?.option else { return }
        let id = Self.alloyEngineFailedNudgeID(game.id)
        // A new streak (after a good run, or after switching back) asks again.
        if fresh {
            answeredNudges.remove(id)
            messages.removeAll { $0.id == id }
        }
        let adding = option == .addD3DMetal
        let start = "\(game.name) didn't start or crashed \(game.alloyEngineFailures) times on Alloy Engine."
        let message = adding
            ? "\(start) Apple's D3DMetal may run it. It comes with Apple's free Game Porting Toolkit, which you download from Apple; Alloy then adds D3DMetal and switches the game for you. You can switch back on the game's page."
            : "\(start) D3DMetal, which this Mac has, may run it. One click switches the game; you can switch back on the game's page."
        show(Nudge(id: id, kind: .alloyEngineFailed, title: adding ? "Install D3DMetal for \(game.name)?" : "Switch \(game.name) to D3DMetal?",
                   message: message, action: adding ? "Install D3DMetal…" : "Switch to D3DMetal", gameID: game.id))
        NSApp.activate()
    }

    func acceptD3DMetalAfterAlloyEngineFailures(_ gameID: UUID?) {
        guard let game = game(gameID) else { return }
        // Added from Apple's toolkit first, the switch then waits for it (`pendingBackendSwitch`).
        guard chooseBackend(.d3dMetal, for: game) != nil else { return }
        showDone("\(game.name) now uses D3DMetal", "Start it again to play.")
    }

    /// Alloy Engine for a game on D3DMetal, when it can run the game: DirectX 10 and 11 (a DirectX 12-only game stays
    /// on D3DMetal, where DirectX 12 isn't experimental), on an engine the game can use, and not for a game that failed
    /// on Alloy Engine or whose player said Not Now. Games on slower paths get Alloy Engine through
    /// `recommendedUpgrade` with the same limits.
    func alloyEngineSuggestion(for game: Game, traits: GameTraits) -> GraphicsDefaults.Choice? {
        guard !game.isApp, game.graphics.backend == .d3dMetal, mayOfferAlloyEngine(game), !needsDirectX12(game) else { return nil }
        let home = StoreGameHome.home(of: game, among: ownPrefixes)
        let choice = graphicsDefault(for: game, existingPrefixID: home?.id, traits: traits)
        guard choice.backend == .dxmt, choice.runtime != nil, !choice.frameGeneration else { return nil }
        if let home, home.runtimeID != choice.runtime?.id { return nil }
        return choice
    }

    func mayOfferAlloyEngine(_ game: Game) -> Bool {
        !game.declinedAlloyEngine && game.alloyEngineFailures < AlloyEngineFailures.offerAt
    }

    func declineAlloyEngine(for game: Game) {
        var g = game
        g.declinedAlloyEngine = true
        save(g)
    }

    /// After a good run on another engine: asks once whether to move the game to Alloy Engine.
    func suggestAlloyEngineAfterRun(_ gameID: UUID) {
        guard let game = game(gameID), let known = traits[gameID] ?? scans.saved(for: game),
              let choice = recommendedUpgrade(for: game, traits: known), choice.backend == .dxmt,
              game.graphics.backend != .dxmt else { return }
        show(Nudge(id: Self.alloyEngineNudgeID(gameID), kind: .useAlloyEngine, title: "A faster engine is available for \(game.name)",
                   message: "\(game.name) runs on \(game.graphics.backend.shortName). Alloy Engine, Alloy's own engine, runs DirectX 10 and 11 games faster. You can switch back on the game's page.",
                   action: "Switch to Alloy Engine", gameID: gameID))
    }

    func acceptAlloyEngine(_ gameID: UUID?) {
        guard let game = game(gameID), let known = traits[game.id] ?? scans.saved(for: game),
              let choice = recommendedUpgrade(for: game, traits: known), choice.backend == .dxmt else { return }
        applyUpgrade(choice, to: game)
        showDone("\(game.name) now uses Alloy Engine", "Start it again to play it on Alloy Engine.")
    }
}
