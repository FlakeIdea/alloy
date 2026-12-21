import Foundation

/// A game set to start on another engine than the one its environment was made with (the Engine choice on its page).
/// Alloy used to refuse outright ("can corrupt it"), with no way past it; a player on HoMM 3 ERA (21 Dec) knew the
/// risk, had the same environment running on that Wine elsewhere, and could make a new one in minutes. Now Alloy
/// explains the risk and the player can go ahead: the environment then belongs to that engine, so it isn't asked
/// again and every check after it agrees.
public enum EngineChange {
    /// The game would start on another engine than its environment's own. An environment with no engine recorded
    /// (made before Alloy kept one) isn't a change.
    public static func isNeeded(prefix: WinePrefix, runtime: WineRuntime) -> Bool {
        prefix.runtimeID.map { $0 != runtime.id } ?? false
    }

    /// The engine's name for people, never its folder: the old alert showed the engine's path, home folder and all.
    public static func engineName(id: String?, among runtimes: [WineRuntime]) -> String {
        id.flatMap { id in runtimes.first { $0.id == id }?.displayName } ?? "another game engine"
    }

    public static func title(game: String, engine: String) -> String {
        "Run \(game) with \(engine)?"
    }

    /// What can go wrong, said plainly. `otherGames` are the other games in the environment, which move with it.
    public static func message(game: String, environment: String, from: String, to: String,
                               otherGames: [String] = [], savesBackedUp: Bool) -> String {
        var text = "\(environment) was made with \(from). Running \(game) with \(to) moves the whole environment to \(to). "
            + "Different Wine versions set up an environment differently, and an older one can break an environment a newer one made: "
            + "settings can be lost, or games in it can stop starting. "
        if !otherGames.isEmpty {
            let names = otherGames.count == 1 ? otherGames[0] : "\(otherGames.count) other games"
            text += "\(names) in it will start with \(to) too. "
        }
        text += savesBackedUp ? "Alloy backs up the saves in it first. " : "Keep a copy of the environment if it matters to you. "
        text += "If it goes wrong, add \(game) again with a new environment."
        return text
    }

    /// Moves the environment to `runtime`. Games in it start on that engine from now on; a game whose page names an
    /// engine keeps that choice (so Alloy doesn't offer it a different one), and one that named the old engine follows
    /// the environment. A game whose graphics path the engine lacks gets the best one it has (`bestBackend`).
    public static func move(prefix: WinePrefix, to runtime: WineRuntime, games: [Game],
                            capabilities: BackendCapabilities,
                            bestBackend: (Game) -> GraphicsBackendKind) -> (prefix: WinePrefix, games: [Game]) {
        var moved = prefix
        let old = prefix.runtimeID
        moved.runtimeID = runtime.id
        var changed: [Game] = []
        for game in games where game.prefixID == prefix.id {
            var g = game
            if g.runtimeID != nil, g.runtimeID == old { g.runtimeID = nil }
            // A game that still names some third engine isn't started with this one.
            if let own = g.runtimeID, own != runtime.id { continue }
            if !capabilities.status(of: g.graphics.backend).isUsable {
                g.graphics.backend = bestBackend(g)
                g.graphics.forceDX11 = false
            }
            if g != game { changed.append(g) }
        }
        return (moved, changed)
    }
}
