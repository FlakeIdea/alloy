import AlloyCore
import Foundation

/// Games that need DirectX 12 on a graphics path without it: Alloy asks to switch them to D3DMetal (or add it), when
/// it knows before Play (the game's program uses DirectX 12 only, or it asked for DirectX 12 before) and when the game
/// asks while it runs (`DirectX12Request`).
extension AppModel {
    func needsDirectX12(_ game: Game) -> Bool {
        if game.askedForDirectX12 { return true }
        guard let known = traits[game.id] ?? scans.saved(for: game) else { return false }
        return GraphicsDefaults.needsD3DMetal(known.usage)
    }

    static func directX12NudgeID(_ game: Game) -> String { "directx12:\(game.id.uuidString)" }

    /// Asked already: on screen, waiting under Messages, or answered this session.
    func askedAboutDirectX12(_ game: Game) -> Bool {
        let id = Self.directX12NudgeID(game)
        return answeredNudges.contains(id) || nudges.contains { $0.id == id } || messages.contains { $0.id == id }
    }

    /// The game asked for DirectX 12 while it ran: remembered, and the switch offered.
    func gameAskedForDirectX12(_ id: UUID) {
        guard var game = game(id), !game.graphics.backend.runsDirectX12 else { return }
        if !game.askedForDirectX12 {
            game.askedForDirectX12 = true
            save(game)
        }
        offerDirectX12(for: game, running: true)
    }

    /// Before Play: a game known to need DirectX 12, on a path without it, is asked about once instead of started.
    /// Returns true when the question was shown (the game isn't started).
    func askBeforeStartingWithoutDirectX12(_ game: Game) -> Bool {
        guard !game.graphics.backend.runsDirectX12, needsDirectX12(game), !askedAboutDirectX12(game) else { return false }
        return offerDirectX12(for: game, running: false)
    }

    /// Offers D3DMetal for the game: a switch when this Mac has it for the game, otherwise adding it from Apple's toolkit.
    @discardableResult
    func offerDirectX12(for game: Game, running: Bool) -> Bool {
        guard let option = backendOptions(for: game).first(where: { $0.kind == .d3dMetal })?.option else { return false }
        let path = game.graphics.backend.shortName
        let adding = option == .addD3DMetal
        let start = running ? "It asked for DirectX 12, which \(path) doesn't have, so it can't start this way."
                            : "It needs DirectX 12, which \(path) doesn't have, so it can't start this way."
        let message = adding
            ? "\(start) Apple's D3DMetal runs DirectX 12 games. It comes with Apple's free Game Porting Toolkit, which you download from Apple; Alloy then adds it and switches the game."
            : "\(start) D3DMetal, which this Mac has, runs DirectX 12 games."
        show(Nudge(id: Self.directX12NudgeID(game), kind: .directX12, title: "\(game.name) needs DirectX 12",
                   message: message, action: adding ? "Add D3DMetal…" : "Switch to D3DMetal", gameID: game.id))
        return nudges.contains { $0.id == Self.directX12NudgeID(game) }
    }

    func acceptDirectX12(_ gameID: UUID?) {
        guard let game = game(gameID) else { return }
        // Added from Apple's toolkit first, the switch then waits for it (`pendingBackendSwitch`).
        guard chooseBackend(.d3dMetal, for: game) != nil else { return }
        showDone("\(game.name) now uses D3DMetal",
                 state(of: game.id).isRunning ? "Quit the game, then start it again from Alloy." : "Start it again to play it with DirectX 12.")
    }
}
