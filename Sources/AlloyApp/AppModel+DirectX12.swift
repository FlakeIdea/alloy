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

    /// The game's graphics path runs DirectX 12 on its engine: D3DMetal and vkd3d do, and DXMT does on an engine with
    /// DXMT's own Direct3D 12 (Alloy Game Engine DirectX 1–12, the test engine).
    func runsDirectX12(_ game: Game) -> Bool { game.graphics.backend.runsDirectX12(on: runtime(for: game)) }

    static func directX12NudgeID(_ game: Game) -> String { "directx12:\(game.id.uuidString)" }

    /// Asked already: on screen, waiting under Messages, or answered this session.
    func askedAboutDirectX12(_ game: Game) -> Bool {
        let id = Self.directX12NudgeID(game)
        return answeredNudges.contains(id) || nudges.contains { $0.id == id } || messages.contains { $0.id == id }
    }

    /// The game asked for DirectX 12 while it ran: remembered, and the switch offered.
    func gameAskedForDirectX12(_ id: UUID) {
        guard var game = game(id), !runsDirectX12(game) else { return }
        if !game.askedForDirectX12 {
            game.askedForDirectX12 = true
            save(game)
        }
        offerDirectX12(for: game, running: true)
    }

    /// Before Play: a game known to need DirectX 12, on a path without it, is asked about once instead of started.
    /// Returns true when the question was shown (the game isn't started).
    func askBeforeStartingWithoutDirectX12(_ game: Game) -> Bool {
        guard !runsDirectX12(game), needsDirectX12(game), !askedAboutDirectX12(game) else { return false }
        return offerDirectX12(for: game, running: false)
    }

    /// Compatibility mode is what keeps the game from DirectX 12: with it off, Alloy puts the game on its own engine,
    /// which runs DirectX 12 on this macOS. False where Alloy would pick another path (D3DMetal already on this Mac).
    func compatibilityModeHidesDirectX12(_ game: Game) -> Bool {
        guard game.graphics.backend.compatibilityModeHidesDirectX12(on: runtime(for: game)) else { return false }
        // The same choice Turn Off Compatibility Mode makes (`setCompatibilityMode`).
        let choice = graphicsDefault(for: game, existingPrefixID: nil, traits: traits[game.id], anyEngine: true)
        return choice.backend == .dxmt && choice.runtime?.hasDXMTD3D12 == true
    }

    /// Offers D3DMetal for the game: a switch when this Mac has it for the game, otherwise adding it from Apple's toolkit.
    /// A game held back only by Compatibility mode is offered turning that off first.
    @discardableResult
    func offerDirectX12(for game: Game, running: Bool) -> Bool {
        if compatibilityModeHidesDirectX12(game) {
            let start = running ? "It asked for DirectX 12" : "It needs DirectX 12"
            show(Nudge(id: Self.directX12NudgeID(game), kind: .directX12, title: "\(game.name) needs DirectX 12",
                       message: "\(start), and Compatibility mode is on for it. With Compatibility mode off, it runs on Alloy's engine, where DirectX 12 is experimental. You can turn it back on from the game's page.",
                       action: "Turn Off Compatibility Mode", gameID: game.id, turnsOffCompatibilityMode: true),
                 inFront: !running)
            return nudges.contains { $0.id == Self.directX12NudgeID(game) }
        }
        guard let option = backendOptions(for: game).first(where: { $0.kind == .d3dMetal })?.option else { return false }
        let path = game.graphics.backend.shortName
        let adding = option == .addD3DMetal
        let start = running ? "It asked for DirectX 12, which \(path) doesn't have, so it can't start this way."
                            : "It needs DirectX 12, which \(path) doesn't have, so it can't start this way."
        let message = adding
            ? "\(start) Apple's D3DMetal runs DirectX 12 games. It comes with Apple's free Game Porting Toolkit, which you download from Apple; Alloy then adds it and switches the game."
            : "\(start) D3DMetal, which this Mac has, runs DirectX 12 games."
        show(Nudge(id: Self.directX12NudgeID(game), kind: .directX12, title: "\(game.name) needs DirectX 12",
                   message: message, action: adding ? "Add D3DMetal…" : "Switch to D3DMetal", gameID: game.id),
             inFront: !running)
        return nudges.contains { $0.id == Self.directX12NudgeID(game) }
    }

    /// The player answered that a game didn't run well: D3DMetal, Apple's graphics path, is offered, for DirectX 12 on
    /// Alloy's engine and for any 64-bit DirectX 11 or 12 game on another path. Switching from this prompt also sends
    /// the game's diagnostic report, unless it went with the answer already; the prompt says which.
    func offerD3DMetalAfterBadRun(_ game: Game, directX12: Bool, review: String?, reportSent: Bool) {
        // DirectX 9 to 11 on Alloy's engine is its tested part: D3DMetal isn't offered over it.
        // A Vulkan game runs through MoltenVK whatever is chosen: D3DMetal can't change it (DOOM Eternal).
        guard game.graphics.backend != .d3dMetal, !game.isApp, !((traits[game.id] ?? scans.saved(for: game))?.vulkanOnly ?? false),
              directX12 || game.graphics.backend != .dxmt,
              // An OpenGL game that asked for more OpenGL than a Mac has: D3DMetal is for DirectX (Allumeria, 18 Dec).
              !(findings[game.id]?.contains { $0.subject == "opengl-version" } ?? false),
              // Known traits always decide: D3DMetal can't run a 32-bit game, whatever the log said (Age of Mythology EE).
              (traits[game.id] ?? scans.saved(for: game)).map(Self.d3dMetalCanRun) ?? directX12,
              let option = backendOptions(for: game).first(where: { $0.kind == .d3dMetal })?.option else { return }
        let adding = option == .addD3DMetal
        let id = "tryD3DMetal:\(game.id.uuidString)"
        answeredNudges.remove(id)
        messages.removeAll { $0.id == id }
        let why = directX12 ? "DirectX 12 on Alloy's engine is still experimental. Apple's D3DMetal may run this game better"
                            : "Apple's D3DMetal may run \(game.name) better than \(game.graphics.backend.shortName)"
        let report = reportSent
            ? " Your diagnostic report has been sent to Flake; switching adds a note to it that you changed \(game.name) to D3DMetal."
            : " Switching also sends \(game.name)'s diagnostic report to Flake, so the problem can be fixed. To switch without sending it, change Graphics backend on the game's page."
        let from = game.graphics.backend.shortName
        // Adding D3DMetal is a download from Apple first: until it's added the game stays on its path, so the note says
        // what the player chose, not a switch that hasn't happened (a Red Dead Redemption 2 report said "changed to
        // D3DMetal" on a Mac without it, and the next run was on Alloy's engine again).
        let switched = adding
            ? "The player chose to add D3DMetal for \(game.name) from Alloy's suggestion; it stays on \(from) until D3DMetal is added."
            : "The player changed \(game.name)'s graphics from \(from) to D3DMetal, from Alloy's suggestion."
        let note = ["The player answered that \(game.name) didn't run well" + (directX12 ? " on DirectX 12 on Alloy's engine." : " on \(from)."),
                    switched, review ?? ""].filter { !$0.isEmpty }.joined(separator: "\n\n")
        show(Nudge(id: id, kind: .tryD3DMetal, title: "Try \(game.name) on D3DMetal?",
                   message: why + (adding ? "; it comes with Apple's free Game Porting Toolkit, which Alloy adds for you." : ".")
                       + " You can switch back on the game's page." + report,
                   action: adding ? "Add D3DMetal…" : "Switch to D3DMetal", gameID: game.id,
                   reportNote: reportSent ? nil : note, followUpNote: reportSent ? switched : nil))
    }

    /// D3DMetal runs 64-bit DirectX 11 and 12 games. Unknown traits: not offered, rather than claim it works.
    nonisolated static func d3dMetalCanRun(_ traits: GameTraits?) -> Bool {
        guard let traits, !traits.vulkanOnly else { return false }
        return !traits.usage.isDisjoint(with: [.d3d11, .d3d12]) && [.x64, .arm64ec].contains(traits.machine)
    }

    func acceptCompatibilityModeOff(_ gameID: UUID?, directX12: Bool = true) {
        // Only what the button said: a game taken out of Compatibility mode another way is left as it is.
        guard let game = game(gameID), game.graphics.backend.isCompatibilityMode else { return }
        setCompatibilityMode(false, for: game)
        // Said only when it took: `setCompatibilityMode` explains itself when there is no Metal path to go to.
        guard let now = self.game(gameID), !now.graphics.backend.isCompatibilityMode else { return }
        showDone("Compatibility mode is off for \(game.name)",
                 state(of: game.id).isRunning ? "Quit the game, then start it again from Alloy."
                     : directX12 ? "Start it again to play it with DirectX 12." : "Start it again to play.")
    }

    static func leaveCompatibilityModeNudgeID(_ gameID: UUID) -> String { "leaveCompatibility:\(gameID.uuidString)" }

    /// A DirectX 11 or 12 game that crashed in Compatibility mode, or a DirectX 12 one that closed early there
    /// (`DiagnosticService.compatibilityModeMisfit`, which reads the run's log, so Steam-started runs count too): asks
    /// once whether to turn Compatibility mode off. Anno 117, Metaphor: ReFantazio and Final Fantasy XV stayed on it
    /// with nothing said (21 Dec). Not for a game that failed on Alloy's engine (the likely reason it's in
    /// Compatibility mode) or whose player said Not Now to Alloy's engine; Not Now keeps the question under Messages,
    /// where it isn't asked again, and declining it there is remembered for the game.
    func offerLeavingCompatibilityMode(_ gameID: UUID, findings: [DiagnosticFinding]) {
        guard let game = game(gameID), !game.isApp, game.graphics.backend.isCompatibilityMode,
              let misfit = findings.first(where: { ["compatibility-dx12", "compatibility-crash"].contains($0.subject) }),
              mayOfferAlloyEngine(game), !askedAboutDirectX12(game) else { return }
        // The same choice Turn Off Compatibility Mode makes (`setCompatibilityMode`): only when there is a path to go to.
        let choice = graphicsDefault(for: game, existingPrefixID: nil, traits: traits[game.id], anyEngine: true)
        guard [.dxmt, .d3dMetal].contains(choice.backend), choice.runtime != nil else { return }
        let what = misfit.subject == "compatibility-dx12" ? "uses DirectX 12, which Compatibility mode doesn't have" : "crashed in Compatibility mode"
        let then = choice.backend == .dxmt ? "it runs on Alloy's engine" : "Alloy picks the faster graphics path for it"
        show(Nudge(id: Self.leaveCompatibilityModeNudgeID(gameID), kind: .directX12, title: "Turn off Compatibility mode for \(game.name)?",
                   message: "\(game.name) \(what). Compatibility mode is the older, slower way to run games; with it off, \(then). You can turn it back on from the game's page.",
                   action: "Turn Off Compatibility Mode", gameID: gameID, turnsOffCompatibilityMode: true))
    }

    func acceptDirectX12(_ gameID: UUID?) {
        guard let game = game(gameID) else { return }
        // Added from Apple's toolkit first, the switch then waits for it (`pendingBackendSwitch`).
        guard chooseBackend(.d3dMetal, for: game) != nil else { return }
        showDone("\(game.name) now uses D3DMetal",
                 state(of: game.id).isRunning ? "Quit the game, then start it again from Alloy." : "Start it again to play it with DirectX 12.")
    }
}
