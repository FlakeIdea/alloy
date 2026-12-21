import AlloyCore
import SwiftUI

// A store's own page (Steam, Epic, a store the person added…): the store's colours and logo at the top, its games as
// covers, and how getting games through it works. Graphics and controller settings stay on each game's page.

/// The games installed with a store: for a store Alloy lists, the games that start through it; for a store the person
/// added, the games in its environment.
@MainActor
func gamesInstalled(with store: Game, in model: AppModel) -> [Game] {
    model.games.filter { other in
        guard other.id != store.id, !other.isApp, !other.isCustomStore else { return false }
        if store.isCustomStore { return other.prefixID == store.prefixID }
        return GameStore.store(for: other) == GameStore.store(for: store) && StoreLibraryScanner.startsAGame(other)
    }
    .sorted { ($0.lastPlayed ?? .distantPast, $1.name) > ($1.lastPlayed ?? .distantPast, $0.name) }
}

/// The top of a store's page, in the store's brand colours with its logo large.
struct StoreHero<Controls: View>: View {
    @EnvironmentObject var model: AppModel
    let game: Game
    let state: LaunchState
    @ViewBuilder var controls: Controls
    @Environment(\.windowHeight) private var windowHeight

    var store: GameStore? { GameStore.store(for: game) }

    var colors: [Color] {
        store?.brandColors ?? [Color(red: 0.32, green: 0.34, blue: 0.4), Color(red: 0.12, green: 0.13, blue: 0.16)]
    }

    var body: some View {
        let count = gamesInstalled(with: game, in: model).count
        ZStack(alignment: .bottomLeading) {
            backdrop
            HStack(alignment: .bottom, spacing: 28) {
                tile
                VStack(alignment: .leading, spacing: 12) {
                    StatusPill(state: state)
                    Text(game.name).font(.display(52)).lineLimit(1).minimumScaleFactor(0.6)
                        .shadow(color: .black.opacity(0.3), radius: 10)
                    HStack(spacing: 8) {
                        fact(count == 0 ? "No games yet" : count == 1 ? "1 game" : "\(count) games")
                        fact(game.lastPlayed.map { "Opened " + $0.formatted(.relative(presentation: .named)) } ?? "Not opened yet")
                        if game.isCustomStore { fact("Added by you") }
                    }
                    controls.padding(.top, 6)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 40).padding(.bottom, 34)
            .centeredColumn(1100)
        }
        .frame(height: min(max(windowHeight * 0.46, 360), 540))
        .clipped()
        .overlay(alignment: .topLeading) {
            Button { withAnimation(.smooth) { model.selectedGameID = nil } } label: {
                HStack(spacing: 6) { GlyphView(glyph: .back, size: 11, weight: 2); Text("Library") }
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(GlassCapsule(height: 30))
            .keyboardShortcut("[", modifiers: .command)
            .padding(.leading, 40).padding(.top, WindowChrome.barHeight + 18)
        }
    }

    /// The store's colours, a glow, its logo very large and faint on the right, fading into the page below.
    private var backdrop: some View {
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing).opacity(0.85)
            RadialGradient(colors: [.white.opacity(0.22), .clear], center: UnitPoint(x: 0.82, y: 0.2), startRadius: 0, endRadius: 520)
            GeometryReader { proxy in
                Group {
                    if let store {
                        StoreLogoShape(store: store).fill(.white.opacity(0.09))
                    } else {
                        GlyphView(glyph: .store, size: proxy.size.height * 0.6).foregroundStyle(.white.opacity(0.07))
                    }
                }
                .frame(width: proxy.size.height * 1.15, height: proxy.size.height * 1.15)
                .rotationEffect(.degrees(-8))
                .position(x: proxy.size.width * 0.8, y: proxy.size.height * 0.46)
            }
        }
        // Fades to nothing, so the page's own background shows through below instead of a hard edge.
        .mask(LinearGradient(stops: [.init(color: .white, location: 0), .init(color: .white, location: 0.4),
                                     .init(color: .white.opacity(0.35), location: 0.78), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
    }

    @ViewBuilder private var tile: some View {
        Group {
            if let store {
                StoreLogo(store: store, installed: true, size: 132)
            } else {
                CoverArtView(images: model.cover(for: game), name: game.name, isStore: true)
                    .frame(width: 132, height: 132)
                    .clipShape(MacIconShape())
            }
        }
        .shadow(color: .black.opacity(0.45), radius: 22, y: 10)
    }

    private func fact(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(.white.opacity(0.14)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
    }
}

/// The games installed with the store, as covers like the library's.
struct StoreGamesShelf: View {
    @EnvironmentObject var model: AppModel
    let store: Game

    var body: some View {
        let games = gamesInstalled(with: store, in: model)
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Your \(store.name) games").font(.system(size: 20, weight: .bold)).tracking(-0.3)
                Text("\(games.count)").font(.system(size: 12, weight: .medium)).foregroundStyle(.tertiary)
                Rectangle().fill(Theme.hairline).frame(height: 1).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] }
            }
            if games.isEmpty {
                HStack(spacing: 16) {
                    GlyphView(glyph: .add, size: 18).frame(width: 46, height: 46)
                        .background(Circle().fill(.white.opacity(0.08)))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("No games from \(store.name) yet").font(.headline)
                        Text("Open \(store.name), sign in and install a game. It appears here and in your library.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
                .padding(18).glassCard(cornerRadius: 18)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 148, maximum: 188), spacing: 24, alignment: .top)],
                          alignment: .leading, spacing: 30) {
                    ForEach(games) { game in
                        CoverCard(game: game).onTapGesture { withAnimation(.smooth) { model.selectedGameID = game.id } }
                    }
                }
            }
        }
    }
}

/// Where each of the store's games is kept, with Move for each one, so someone short on space picks which games go to
/// another drive from the store's own page. Steam's page also has the folder Steam installs new games in.
struct StoreGameLocations: View {
    @EnvironmentObject var model: AppModel
    let store: Game
    /// Game id → "on this Mac" / "on “Drive”"; a game is missing while it is looked up or when Alloy can't tell.
    @State private var places: [UUID: String] = [:]

    var body: some View {
        let games = gamesInstalled(with: store, in: model)
        let isSteam = GameStore.store(for: store) == .steam
        if !games.isEmpty || isSteam {
            Panel("Where games are kept") {
                if isSteam {
                    SettingRow(title: "New games",
                               summary: "Give Steam a folder on another drive. Steam then offers it when you install a game.",
                               hasDetails: false) {
                        Button("Choose Folder…") { model.addSteamLibrary(for: store) }.buttonStyle(GlassCapsule(height: 30))
                    } details: { EmptyView() }
                }
                ForEach(games) { game in
                    if isSteam || game.id != games.first?.id { Divider() }
                    SettingRow(title: game.name,
                               summary: places[game.id].map { "Now \($0)." } ?? "Move it to an external drive or another folder.",
                               hasDetails: false) {
                        if let move = model.gameMoves[game.id] {
                            Text(move.buttonLabel).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.secondary)
                        } else {
                            Button("Move…") { model.moveGame(game) }.buttonStyle(GlassCapsule(height: 30))
                                .accessibilityLabel("Move \(game.name)")
                        }
                    } details: { EmptyView() }
                }
            }
            // Looked up again when the list changes or a move ends.
            .task(id: games.map(\.id.uuidString).joined() + "\(model.gameMoves.count)") {
                var found: [UUID: String] = [:]
                for game in games {
                    let prefix = model.prefix(game.prefixID)
                    if let folder = await Task.detached(operation: { AppModel.installFolder(of: game, prefix: prefix) }).value {
                        found[game.id] = AppModel.diskSummary(of: folder)
                    }
                }
                places = found
            }
        }
    }
}

/// Three steps from the store to playing, so the page explains itself.
struct StoreSteps: View {
    let store: Game

    var steps: [(String, String)] {
        let name = store.name
        let listed = GameStore.store(for: store)
        let appears = listed == .steam || listed == .epic
            ? "Alloy adds it to your library on its own and picks the graphics settings."
            : "Add it with Add Game, choosing its folder. Alloy picks the graphics settings."
        return [("Open \(name)", "Press Open above and sign in with your \(name) account."),
                ("Install a game", "Find a game you own in \(name)'s library and install it there, as on Windows."
                    + (listed == .steam ? " For another drive, choose More (•••) › Install Games on Another Drive first." : "")),
                ("Play from Alloy", appears)]
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(format: "%02d", index + 1)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
                    Text(step.0).font(.system(size: 15, weight: .bold))
                    Text(step.1).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(18)
                .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
                .glassCard(cornerRadius: 18)
            }
        }
    }
}
