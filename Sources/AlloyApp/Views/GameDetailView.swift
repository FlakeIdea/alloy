import AppKit
import SwiftUI
import AlloyCore

struct GameDetailView: View {
    @EnvironmentObject var model: AppModel
    let game: Game
    @State private var showAdvanced = GameDetailView.snapshotAdvanced
    /// The editor's Save Changes and Revert, shown at the top of More settings above the cards before the editor.
    @StateObject private var editorActions = EditorActions()

    /// Development aid: `ALLOY_SNAPSHOT_ADVANCED=1` opens More settings and shows the bottom of the page, for
    /// screenshots of the game's settings. Always false in the release app.
    static var snapshotAdvanced: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_ADVANCED"] != nil
        #else
        false
        #endif
    }

    /// Development aid: `ALLOY_SNAPSHOT_SAVEBAR=1` (with `ALLOY_SNAPSHOT_ADVANCED`) scrolls to the editor's Save
    /// Changes bar, for screenshots. Always false in the release app.
    static var snapshotSaveBar: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_SAVEBAR"] != nil
        #else
        false
        #endif
    }

    var traits: GameTraits? { model.traits[game.id] }

    var body: some View {
        let state = model.state(of: game.id)
        ScrollViewReader { proxy in
        ScrollView {
            if isStorePage {
                StoreHero(game: game, state: state) { controls(state) }
            } else {
                GameHero(game: game, state: state) { controls(state) }
            }
            VStack(alignment: .leading, spacing: 18) {
                if !game.isApp, !isStorePage, let traits, let upgrade = model.recommendedUpgrade(for: game, traits: traits) {
                    UpgradeBanner(game: game, choice: upgrade)
                } else if !isStorePage, let traits, model.frameGenerationNeedsD3DMetal4(game, traits: traits) {
                    FrameGenerationBanner(game: game)
                }
                if model.setupStepsLeft > 0 || model.runningSetup { WelcomeCard(onGamePage: true) }
                GettingReadyBanner(game: game, state: state)
                SteamUpdateBanner(game: game)
                if let prefix = model.prefix(game.prefixID), let newest = model.engineUpdate(for: prefix) {
                    EngineUpdateBanner(prefix: prefix, newest: newest)
                } else if let package = model.engineDownloadUpdate {
                    EngineDownloadBanner(package: package)
                } else if !model.runningSetup, let progress = model.engineProgress {
                    ProgressView(value: progress.fraction) { Text(progress.status).font(.callout) }
                        .padding(16).glassCard()
                }
                if isStorePage {
                    storeSections
                } else {
                if let conditions = model.macConditions {
                    HStack(alignment: .top, spacing: 12) {
                        Icon(.alert).font(.title3).foregroundStyle(Theme.warning).frame(width: 26)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your Mac is running slower").font(.headline)
                            Text(conditions).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                    .padding(16).glassCard()
                }
                StoreBanner(game: game)
                if model.steamMacVersion(of: game) {
                    HStack(alignment: .top, spacing: 12) {
                        Icon(.mac).font(.title3).foregroundStyle(Theme.accent).frame(width: 26)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(game.name) has a Mac version").font(.headline)
                            Text("Steam lists a macOS version of this game. Installed with Steam for Mac, it runs without Wine, which is usually faster and more reliable than the Windows version here.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button("Get Steam for Mac") { NSWorkspace.shared.open(URL(string: "https://store.steampowered.com/about/")!) }
                            .buttonStyle(GhostCapsule())
                    }
                    .padding(16).glassCard()
                }
                ProblemsCard(game: game)
                AntiCheatNote(names: model.antiCheat[game.id] ?? [],
                              hint: CompatDatabase.bundled.hint(steamID: CoverArt.steamAppID(of: game).flatMap(UInt32.init), name: game.name))
                if model.needsDirectX12(game), !model.runsDirectX12(game), !model.canUseD3DMetal(game) {
                    DirectX12Note(game: game)
                }
                GraphicsCard(game: game)
                ShortcutCard(game: game)
                GameLocationCard(game: game)

                // The page ends here for most people: Play, and how the game should look and run. Everything else
                // (scrolling, controllers, Windows components, the editor, the log) is one click away.
                Disclosure(title: "More settings", isExpanded: $showAdvanced) {
                    VStack(spacing: 18) {
                        EditorSaveBar(actions: editorActions).id("editor-save-bar")
                        ArtworkCard(game: game)
                        ScrollingCard(game: game)
                        if !game.isApp { ControllersCard(game: game) }
                        if let prefix = model.prefix(game.prefixID) {
                            Panel("Windows components") {
                                VisualCppRow(prefix: prefix, gameNeedsIt: traits.map { WindowsComponent.needed(by: $0).contains(.visualCpp) } ?? false)
                                Divider()
                                DotNetRow(prefix: prefix, gameNeedsIt: traits?.isDotNet ?? false)
                            }
                        }
                        ExtraDLLsPanel(game: game)
                        // One editor per game. Settings changed outside it (graphics card, faster-graphics switch)
                        // are taken into its draft (`Game.following`); it used to be made anew on each such change,
                        // and what was typed under Launch arguments or Environment variables was lost.
                        GameEditor(game: game, traits: traits, actions: editorActions)
                            .id(game.id)
                        // Again under the editor, so a change there has Save Changes in sight.
                        EditorSaveBar(actions: editorActions)
                        Panel("Output") {
                            GameLogConsole(store: model.logStore, gameID: game.id).frame(height: 260)
                        }
                    }
                    .padding(.top, 10)
                }
                }
            }
            .padding(.horizontal, 36).padding(.top, 10).padding(.bottom, 110)
            .centeredColumn(1100)
        }
        .defaultScrollAnchor(GameDetailView.snapshotAdvanced ? .bottom : .top)
        .ignoresSafeArea(edges: .top)
        .task(id: game.executableURL) {
            let g = game, scans = model.scans, prefix = model.prefix(game.prefixID)
            let scanned = await Task.detached { scans.traits(forEntry: g, in: prefix) }.value
            model.traits[g.id] = scanned
            // A store's own folder holds no game; a game a store starts is looked at in its own folder, so anti-cheat
            // shows before the player waits for it to start (reports: REMATCH, CS2).
            if GameStore.store(for: g) != nil, let folder = await Task.detached(operation: { GameScanCache.scanned(g, in: prefix)?.folder }).value,
               folder.standardizedFileURL != g.folder.standardizedFileURL {
                model.antiCheat[g.id] = await Task.detached { AntiCheat.detect(in: folder) }.value
            }
            if GameStore.store(for: g) == nil {
                model.antiCheat[g.id] = await Task.detached { AntiCheat.detect(in: g.folder) }.value
                // Shown before the first start too: a launcher often just stops at its first picture (SWAT 4).
                if let finding = await Task.detached(operation: { RockstarLauncher.finding(for: g, prefix: prefix?.path) }).value {
                    model.showLauncherFinding(finding, for: g.id)
                }
                if let program = await Task.detached(operation: { GameLauncherStub.realProgram(for: g) }).value {
                    model.showLauncherFinding(GameLauncherStub.finding(for: g, program: program), for: g.id)
                }
            }
        }
        .task {
            guard GameDetailView.snapshotSaveBar else { return }
            try? await Task.sleep(for: .milliseconds(600))
            proxy.scrollTo("editor-save-bar", anchor: .top)
        }
        }
    }

    var settingUp: Bool { game.prefixID.map { model.settingUp.contains($0) } ?? false }

    /// A store or launcher rather than a game: its page is about signing in and the games installed with it, so the
    /// graphics, controller and scrolling settings (which belong to each game) aren't shown.
    var isStorePage: Bool { game.isCustomStore || (GameStore.store(for: game) != nil && !StoreLibraryScanner.startsAGame(game)) }

    @ViewBuilder var storeSections: some View {
        StoreBanner(game: game, onlyProblems: true)
        StoreGamesShelf(store: game)
        StoreGameLocations(store: game).padding(.top, 8)
        StoreSteps(store: game).padding(.top, 8)
        ProblemsCard(game: game)
        Disclosure(title: "Advanced", isExpanded: $showAdvanced) {
            Panel("Output") {
                GameLogConsole(store: model.logStore, gameID: game.id).frame(height: 260)
            }
            .padding(.top, 10)
        }
    }

    @ViewBuilder func controls(_ state: LaunchState) -> some View {
        HStack(spacing: 10) {
            if state.isRunning, model.offersShow(game) {
                // A running store: its window may be hidden (closed to the Windows notification area).
                Button { model.show(game) } label: { Label { Text("Show") } icon: { GlyphView(glyph: .play, size: 11) }.padding(.horizontal, 10) }
                    .buttonStyle(GlassCapsule(prominent: true))
                    .keyboardShortcut(.defaultAction)
                Button { model.stop(game) } label: { Label { Text("Stop") } icon: { GlyphView(glyph: .stop, size: 11) } }
                    .buttonStyle(GhostCapsule())
            } else if state.isRunning {
                Button { model.stop(game) } label: { Label { Text("Stop") } icon: { GlyphView(glyph: .stop, size: 11) } }
                    .buttonStyle(PrimaryCapsule(tint: Theme.danger))
                Button { model.restart(game) } label: { Label { Text("Restart") } icon: { GlyphView(glyph: .restart, size: 12) } }
                    .buttonStyle(GhostCapsule())
            } else if let move = model.gameMoves[game.id] {
                Button {} label: { Label { Text(move.buttonLabel) } icon: { GlyphView(glyph: .wait, size: 12) } }
                    .buttonStyle(PrimaryCapsule()).disabled(true)
            } else if model.preparing.contains(game.id) {
                Button {} label: { Label { Text(model.steamUpdate(for: game)?.buttonLabel ?? "Getting Ready…") } icon: { GlyphView(glyph: .wait, size: 12) } }
                    .buttonStyle(PrimaryCapsule()).disabled(true)
            } else {
                Button { model.requestLaunch(game) } label: {
                    Label { Text(settingUp ? "Setting Up…" : game.isApp || isStorePage ? "Open" : "Play") } icon: { GlyphView(glyph: .play, size: 11) }.padding(.horizontal, 10)
                }
                .buttonStyle(GlassCapsule(prominent: true))
                .disabled(settingUp)
                .keyboardShortcut(.defaultAction)
            }
            Button {
                popUpMenu([
                    MenuChoice(title: isStorePage ? "Show in Finder" : "Show Game Files in Finder") { NSWorkspace.shared.activateFileViewerSelecting([game.executableURL]) },
                    model.shortcut(for: game) == nil
                        ? MenuChoice(title: "Add to Applications") { model.addShortcut(for: game) }
                        : MenuChoice(title: "Remove from Applications") { model.removeShortcut(for: game) },
                    isStorePage
                        ? MenuChoice(title: "Install Games on Another Drive…", enabled: GameStore.store(for: game) == .steam) { model.addSteamLibrary(for: game) }
                        : MenuChoice(title: "Move to Another Drive…", enabled: model.gameMoves[game.id] == nil) { model.moveGame(game) },
                    MenuChoice(title: "Diagnostics") { model.selectedGameID = game.id; model.showAdvanced(.diagnostics) },
                    MenuChoice(title: "Add DLL…") { model.chooseDLLs(for: game) },
                    MenuChoice(title: "Environment", enabled: model.prefix(game.prefixID) != nil,
                               children: model.prefix(game.prefixID).map { model.environmentMenu(for: $0) } ?? []),
                    MenuChoice(title: game.isApp ? "Move to Games" : "Move to Apps") {
                        var changed = game
                        changed.isApp.toggle()
                        if changed.isApp { changed.graphics.dlss = false }
                        model.save(changed)
                    },
                    MenuChoice(title: "Remove from Alloy…", destructive: true, separatorBefore: true) { model.pendingRemoval = game },
                ].filter { !isStorePage || !["Add DLL…", "Move to Games", "Move to Apps"].contains($0.title) }
                 .filter { $0.title != "Install Games on Another Drive…" || GameStore.store(for: game) == .steam })
            } label: { GlyphView(glyph: .more, size: 15) }
                .buttonStyle(GlassCircle())
                .help("More")
        }
    }
}

/// The top of a game's page: its art across the width, the cover, the name and the main actions.
struct GameHero<Controls: View>: View {
    @EnvironmentObject var model: AppModel
    let game: Game
    let state: LaunchState
    @ViewBuilder var controls: Controls
    @Environment(\.windowHeight) private var windowHeight

    var body: some View {
        let images = model.cover(for: game)
        ZStack(alignment: .bottomLeading) {
            FadingBanner(images: images, name: game.name)
            HStack(alignment: .bottom, spacing: 26) {
                CoverArtView(images: images, name: game.name, isStore: GameStore.store(for: game) != nil && !StoreLibraryScanner.startsAGame(game))
                    .frame(width: 128, height: 192)
                    .clipShape(MacIconShape())
                    .overlay(MacIconShape().strokeBorder(.white.opacity(0.15)))
                    .shadow(color: .black.opacity(0.5), radius: 18, y: 8)
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        StatusPill(state: state)
                        if model.offersRayTracing(game) { RayTracingTag() }
                    }
                    if let art = CoverImages.logo(images.logo) {
                        // Sized to the logo's own shape, and left by its frayed edge, so its solid left edge lines
                        // up with the buttons below it.
                        let shape = art.shape, width = min(360, 110 * shape)
                        Image(nsImage: art.image).resizable().aspectRatio(shape, contentMode: .fit)
                            .frame(width: width, height: width / shape)
                            .offset(x: -art.leadingInset * width)
                            .shadow(color: .black.opacity(0.5), radius: 12)
                            .accessibilityLabel(game.name)
                    } else {
                        Text(game.name).font(.display(46)).lineLimit(2).minimumScaleFactor(0.6)
                    }
                    controls.padding(.top, 4)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 40).padding(.bottom, 30)
            .centeredColumn(1100)
        }
        .frame(height: min(max(windowHeight * 0.5, 360), 600))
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
}

/// Shown while the game's environment is being set up or its Windows components install.
/// For a store app, or a game that starts through one: what that means, and a warning when this network blocks the
/// store, which is the usual reason it cannot sign in.
struct StoreBanner: View {
    @EnvironmentObject var model: AppModel
    let game: Game
    /// On a store's own page the page itself says what the store is; only a network problem is shown.
    var onlyProblems = false

    var body: some View {
        if let store = GameStore.store(for: game) {
            let status = model.storeConnectivity[store]
            let blocked = status.flatMap { StoreConnectivity.explanation($0, store: store) }
            Group {
                if !onlyProblems || blocked != nil { card(store: store, status: status, blocked: blocked) }
            }
            .task(id: store) { if model.storeConnectivity[store] == nil { model.checkStoreConnectivity([store]) } }
        }
    }

    private func card(store: GameStore, status: StoreConnectivity.Status?, blocked: String?) -> some View {
            HStack(alignment: .top, spacing: 12) {
                if blocked == nil {
                    StoreLogo(store: store, installed: true, size: 34)
                } else {
                    Icon("wifi.exclamationmark").font(.title3).foregroundStyle(Theme.warning).frame(width: 34)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(blocked == nil ? title(store) : (status == .offline ? "No internet connection" : "This network blocks \(store.displayName)"))
                        .font(.headline)
                    Text(blocked ?? detail(store)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if blocked != nil {
                    Button("Check Again") { model.checkStoreConnectivity([store]) }.secondaryAction()
                }
            }
            .padding(16)
            .glassCard(cornerRadius: 18)
    }

    func title(_ store: GameStore) -> String {
        StoreLibraryScanner.startsAGame(game) ? "Starts through \(store.displayName)" : store.displayName
    }

    func detail(_ store: GameStore) -> String {
        StoreLibraryScanner.startsAGame(game)
            ? "\(store.displayName) opens first, signs you in and keeps the game up to date. Its settings here apply to the game too."
            : "Sign in here, then install games in \(store.displayName). Games you install appear in your library\(store == .steam || store == .epic ? "" : " once you add them with Add Game")."
    }
}

/// Anti-cheat the game ships, so a refused online mode is not a surprise.
struct AntiCheatNote: View {
    /// Anti-cheat found in the game's own files.
    let names: [String]
    /// What the bundled open datasets say about the game (`CompatDatabase`); known before the game is installed.
    var hint = CompatDatabase.Hint()

    private var antiCheat: (title: String, detail: String)? {
        if let entry = hint.antiCheat { return CompatDatabase.antiCheatText(entry) }
        guard !names.isEmpty else { return nil }
        return ("Uses \(names.joined(separator: " and "))",
                "Online modes protected by anti-cheat may refuse to run on a Mac; offline and single-player modes usually still work.")
    }

    var body: some View {
        // Only what holds on a Mac is shown. Reports from Mac players (`hint.mac`) show when there are some; with
        // none, the row isn't there at all. ProtonDB's reports are from Linux and are not shown.
        let mac = hint.mac.flatMap(CompatDatabase.macText)
        if antiCheat != nil || mac != nil {
            VStack(alignment: .leading, spacing: 12) {
                if let antiCheat {
                    row(icon: "shield.lefthalf.filled", title: antiCheat.title, detail: antiCheat.detail)
                }
                if let mac {
                    row(icon: "laptopcomputer", title: "How it runs on Macs", detail: mac)
                }
            }
            .padding(16)
            .glassCard(cornerRadius: 18)
        }
    }

    private func row(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Icon(icon).font(.title3).foregroundStyle(Theme.gradient).frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
    }
}

/// Shown for games that render only with DirectX 12 while D3DMetal isn't installed: they won't start without it.
struct DirectX12Note: View {
    @EnvironmentObject var model: AppModel
    let game: Game

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Icon("exclamationmark.triangle.fill").font(.title3).foregroundStyle(Theme.warning).frame(width: 26)
            VStack(alignment: .leading, spacing: 8) {
                Text("This game needs DirectX 12").font(.headline)
                Text("The graphics path it's set to doesn't run DirectX 12. Alloy's engine runs DirectX 12 as an experimental feature: choose Alloy Game Engine DirectX 1–12 under More settings › Graphics backend. Or add Apple's D3DMetal, which comes with Apple's Game Porting Toolkit (Alloy isn't allowed to include it): download the toolkit from Apple, open its “Evaluation environment” disk image, accept Apple's licence, then choose the mounted volume.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Link("Get It from Apple", destination: D3DMetalVersion.downloadPage)
                    Spacer()
                    if model.importingD3DMetal { ProgressView().controlSize(.small) }
                    Button("Add D3DMetal…") { model.chooseBackend(.d3dMetal, for: game) }.disabled(model.importingD3DMetal).secondaryAction()
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 18)
    }
}

struct GettingReadyBanner: View {
    @EnvironmentObject var model: AppModel
    let game: Game
    let state: LaunchState

    var body: some View {
        if let id = game.prefixID, !state.isRunning {
            let status = model.componentStatus[id]
                ?? (model.state(of: id).isRunning ? "Setting up \(model.prefix(id)?.name ?? "the environment")… Play works once this finishes." : nil)
            if let status {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(status).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(14)
                .glassCard(cornerRadius: 18)
            }
        }
    }
}

/// Steam updating itself, for Steam's page and its games' pages: how far its download is, so a long first start
/// doesn't look stuck.
struct SteamUpdateBanner: View {
    @EnvironmentObject var model: AppModel
    let game: Game

    var body: some View {
        if let update = model.steamUpdate(for: game) { SteamUpdateNotice(update: update) }
    }
}

struct SteamUpdateNotice: View {
    let update: SteamSelfUpdate

    var body: some View {
        HStack(spacing: 12) {
            if update.isWorking {
                ProgressView().controlSize(.small)
            } else {
                Icon("wifi.exclamationmark").font(.title3).foregroundStyle(Theme.warning)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(update.summary)
                if update.isWorking {
                    Text("A new Steam installs two updates in a row, about \(SteamSelfUpdate.firstStartMegabytes) MB in all, before it asks you to sign in. Leave it open; games start once it has finished.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(14)
        .glassCard(cornerRadius: 18)
    }
}

/// Problems from the last start, each with a one-click fix where Alloy has one.
struct ProblemsCard: View {
    @EnvironmentObject var model: AppModel
    let game: Game

    var body: some View {
        let issues = (model.findings[game.id] ?? []).filter { $0.severity != .info }
        if !issues.isEmpty || model.appliedFix[game.id] != nil {
            Panel(issues.isEmpty ? "Fixed" : "What went wrong") {
                if let note = model.appliedFix[game.id] {
                    Label { Text(note) } icon: { Icon("checkmark.circle.fill") }.foregroundStyle(Theme.accentAlt)
                }
                ForEach(issues.prefix(3)) { finding in
                    let fixes = model.fixes(for: finding, game: game)
                    HStack(alignment: .top) {
                        FindingRow(finding: finding.offering(fixes: fixes.count))
                        Spacer()
                        if let first = fixes.first {
                            VStack(alignment: .trailing, spacing: 6) {
                                Button(first.title) { model.apply(first, for: finding, game: game) }.primaryAction(Theme.accent)
                                if fixes.count > 1 {
                                    GlassMenu("More Fixes") {
                                        ForEach(fixes.dropFirst(), id: \.self) { fix in
                                            Button(fix.title) { model.apply(fix, for: finding, game: game) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                if issues.count > 3 {
                    Button("Show all \(issues.count)") { model.showAdvanced(.diagnostics) }
                }
            }
        }
    }
}

/// The simple graphics choice: a play mode, and compatibility mode for games the Metal paths cannot run.
struct GraphicsCard: View {
    @EnvironmentObject var model: AppModel
    let game: Game
    @State private var confirmSharp = false
    @State private var frameGenerationIntro = false
    @State private var largeGame = false
    @State private var confirmVideoMemory: Int?

    private func videoMemoryChoices(current: Int?) -> [Int] {
        var choices = VideoMemory.choicesMB()
        if let current, !choices.contains(current) { choices.append(current); choices.sort() }
        return choices
    }

    /// The modes for this game and display, plus the game's current mode if this display would not offer it (Battery
    /// Saver chosen on a faster display), so the page still shows what is set.
    func playModes(caps: BackendCapabilities, current: PlayMode?) -> [PlayMode] {
        var modes = PlayMode.available(for: game.graphics.backend, capabilities: caps, displayRefreshRate: DisplayInfo.refreshRate(),
                                       usage: model.traits[game.id]?.usage)
        if let current, !modes.contains(current) { modes.insert(current, at: 0) }
        return modes
    }

    /// Factors offered in the picker, plus a saved one that is not in the list.
    private func spatialFactorChoices(current: Double?) -> [Double] {
        var choices = MetalFXSpatialUpscaling.factors
        if let current, !choices.contains(current) { choices.append(current); choices.sort() }
        return choices
    }

    private func upscalingNote(_ caps: BackendCapabilities) -> String {
        var parts = ["MetalFX enlarges every frame by a whole factor before the display shows it. For more FPS, lower the resolution in the game and choose a factor here. With the game at your display's own resolution, 2× already fills every pixel of a Retina display; 3× is for a game set to about a third of it, and otherwise only slows the game."]
        if caps.fsrOnMetalFX.contains(game.graphics.backend) {
            parts.append("In a game with AMD FSR 3, choose FSR 3 in the game's own settings instead: this engine runs it with MetalFX, which looks better than enlarging the finished picture.")
        } else if caps.metalFXUpscaling.contains(game.graphics.backend) {
            parts.append("In a game with DLSS, use DLSS → MetalFX above instead.")
        }
        return parts.joined(separator: " ")
    }

    var body: some View {
        Panel("Graphics") {
            if let caps = model.capabilities(for: game) {
                let current = PlayMode.current(of: game.graphics)
                let modes = playModes(caps: caps, current: current)
                // First on the page: it is what to reach for when a game won't start at all.
                // On Alloy's engine DirectX 10 to 12 are DXMT's in every mode (the engine has no other), so the switch
                // is not WineD3D there: it runs the game without Alloy's additions. Said as it is.
                let plainEngine = caps.status(of: .dxmt).isUsable
                EngineHeader(game: game)
                AlloyEngineTrialNote(game: game)
                SettingRow(title: "Compatibility mode",
                           summary: game.isApp ? "Turn on if the app's window is blank or draws incorrectly."
                               : plainEngine ? "Turn on if the game won't start or draws incorrectly. Runs it with the engine's plain settings: no upscaling, frame generation, frame rate cap or DLSS."
                                             : "Turn on if the game won't start or draws incorrectly. Slower.",
                           hasDetails: false) {
                    Toggle("Compatibility mode", isOn: Binding(get: { game.graphics.backend.isCompatibilityMode },
                                                              set: { model.setCompatibilityMode($0, for: game) }))
                        .toggleStyle(.switch).labelsHidden()
                } details: { EmptyView() }
                Divider()
                // Apps don't need game graphics modes, only the Compatibility switch.
                if !game.isApp {
                HStack(spacing: 12) {
                    ForEach(modes) { mode in
                        ModeTile(mode: mode, selected: current == mode) {
                            // Sharp upscales every frame, which can make a game at a high resolution lag: asked first.
                            if mode == .sharp && current != .sharp { confirmSharp = true } else { model.setPlayMode(mode, for: game) }
                        }
                    }
                }
                .alert("Use Sharp for \(game.name)?", isPresented: $confirmSharp) {
                    Button("Use Sharp") { model.setPlayMode(.sharp, for: game) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(sharpWarning(caps))
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(current?.summary(displayRefreshRate: DisplayInfo.refreshRate())
                         ?? "Custom settings. Choosing a mode replaces them.")
                        .font(.system(size: 14)).foregroundStyle(.secondary)
                    Spacer()
                    Button { model.sheet = .guide } label: { Label { Text("Which should I choose?") } icon: { Icon("questionmark.circle") } }
                        .buttonStyle(.flat).foregroundStyle(Theme.accentAlt).font(.system(size: 14))
                }
                Divider()
                // In order of what changes a game most: frames added, DLSS, ray tracing, upscaling, then the rest.
                let frameChoices = FrameGenerationChoice.available(for: game.graphics, capabilities: caps)
                if frameChoices.count > 1 {
                    let frameChoice = FrameGenerationChoice.current(of: game.graphics, capabilities: caps)
                    // With DLSS on, D3DMetal leaves added frames to the game's own DLSS Frame Generation: said only
                    // of a game whose files have it, and otherwise that nothing adds frames in this setup.
                    let leftToDLSS = FrameGenerationChoice.leftToDLSS(game.graphics, capabilities: caps,
                                                                     traits: model.traits[game.id])
                    let frameText = frameChoice.explanation(
                        usesGameData: FrameGenerationChoice.usesGameData(game.graphics, capabilities: caps,
                                                                         traits: model.traits[game.id]),
                        dlssFramesActive: leftToDLSS == .gameHasIt,
                        unavailableWithDLSS: leftToDLSS == .gameHasNone)
                    FrameGenerationBlock(choices: frameChoices, current: frameChoice, text: frameText) { choice in
                        model.setFrameGeneration(choice, for: game)
                        // Every time it is switched on: what it does, how to use it, and when to turn it off. Not when
                        // Alloy's generator stays out of it (the row says why): "Frame Generation is on" would be untrue.
                        var chosen = game.graphics
                        choice.apply(to: &chosen, capabilities: caps, traits: model.traits[game.id])
                        if frameChoice == .off, choice != .off,
                           FrameGenerationChoice.leftToDLSS(chosen, capabilities: caps, traits: model.traits[game.id]) == nil {
                            frameGenerationIntro = true
                        }
                    }
                    .sheet(isPresented: $frameGenerationIntro) {
                        FrameGenerationIntro(gameName: game.name, guide: FrameGenerationChoice.guide(
                            usesGameData: FrameGenerationChoice.usesGameData(game.graphics, capabilities: caps,
                                                                             traits: model.traits[game.id]))) {
                            frameGenerationIntro = false
                        } turnOff: {
                            model.setFrameGeneration(.off, for: game)
                            frameGenerationIntro = false
                        }
                    }
                    Divider()
                    // Who draws the frames: only where the engine can do both, and only while they are on.
                    if frameChoice != .off, model.hasVideoMemorySetting(game),
                       FrameGenerationChoice.usesGameData(game.graphics, capabilities: caps, traits: model.traits[game.id]) {
                        SettingRow(title: FrameGenerator.title,
                                   summary: "Alloy's own frame maker, or the one built into macOS.") {
                            GlassPicker(FrameGenerator.title, selection: Binding(
                                get: { game.graphics.frameGenerator ?? FrameGenerator.automatic },
                                set: { model.setFrameGenerator($0, for: game) })) {
                                ForEach(FrameGenerator.allCases) { kind in
                                    Text(kind == FrameGenerator.automatic ? "\(kind.displayName) (recommended)" : kind.displayName).tag(kind)
                                }
                            }
                            .labelsHidden().fixedSize()
                        } details: {
                            Text(FrameGenerator.help).caption().fixedSize(horizontal: false, vertical: true)
                        }
                        Divider()
                    }
                }
                // The store app itself (Steam's own window) has no game to upscale.
                if caps.metalFXUpscaling.contains(game.graphics.backend),
                   GameStore.store(for: game) == nil || StoreLibraryScanner.startsAGame(game) {
                    let sharp = current == .sharp
                    // "DLSS upscaling", not "DLSS": on Alloy's engine a game's DLSS Frame Generation works with this
                    // off, and a player took the switch to mean all of DLSS.
                    SettingRow(title: "DLSS upscaling",
                               summary: sharp ? "Off while Sharp is chosen: Sharp already sharpens every picture."
                                              : "Lets the game's own DLSS upscaling work on your Mac.") {
                        Toggle("DLSS upscaling", isOn: Binding(get: { game.graphics.dlss && !sharp },
                                                     set: { model.setMetalFXScaling($0, for: game) }))
                            .toggleStyle(.switch).labelsHidden().disabled(sharp)
                    } details: {
                        Text(metalFXScalingNote(sharp: sharp)).caption().fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                }
                // Ray tracing on Alloy's engine isn't there yet: said here, under DLSS, not beside the engine's name.
                if game.graphics.backend == .dxmt, model.runtime(for: game)?.hasDXMTD3D12 == true,
                   !caps.rayTracing.contains(game.graphics.backend) {
                    SettingRow(title: "Ray tracing",
                               summary: "Coming soon on Alloy’s engine. It works now on D3DMetal: More settings › Graphics backend.",
                               hasDetails: false) {
                        Text("Coming soon").font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Capsule().fill(.white.opacity(0.1)))
                    } details: { EmptyView() }
                    Divider()
                }
                if caps.rayTracing.contains(game.graphics.backend) {
                    SettingRow(title: "Ray tracing",
                               summary: "Lifelike reflections and shadows in games that have them. Costs FPS.") {
                        Toggle("Ray tracing", isOn: Binding(get: { game.rayTracing },
                                                            set: { model.setRayTracing($0, for: game) }))
                            .toggleStyle(.switch).labelsHidden()
                    } details: {
                        Text(RayTracing.help).caption().fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                }
                // DLSS, upscaling, frame generation and ray tracing are here, not under More settings: they change
                // how the game looks and runs more than anything else on this page.
                if caps.metalFXSpatialUpscaling.contains(game.graphics.backend),
                   !MetalFXSpatialUpscaling.hasNoEffect(usage: model.traits[game.id]?.usage, backend: game.graphics.backend) {
                    SettingRow(title: "Upscaling",
                               summary: "More FPS: the game draws a smaller picture and your Mac enlarges it.") {
                        GlassPicker("Upscaling", selection: Binding(get: { game.graphics.metalFXSpatialFactor },
                                                                  set: { model.setSpatialUpscaling($0, for: game) })) {
                            Text("Off").tag(Double?.none)
                            ForEach(spatialFactorChoices(current: game.graphics.metalFXSpatialFactor), id: \.self) { factor in
                                Text("MetalFX " + MetalFXSpatialUpscaling.displayName(factor)).tag(Double?.some(factor))
                            }
                        }
                        .labelsHidden().fixedSize()
                    } details: {
                        Text(upscalingNote(caps)).caption().fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                }
                // Shown on a Retina display, and wherever it is on so it can be turned off again.
                if let sizes = FullResolution.sizes() ?? (game.graphics.fullResolution ? ("", "") : nil) {
                    SettingRow(title: FullResolution.title,
                               summary: sizes.full.isEmpty ? "Games can use every pixel of a Retina display."
                                   : FullResolution.summary(usual: sizes.usual, full: sizes.full)) {
                        Toggle(FullResolution.title, isOn: Binding(get: { game.graphics.fullResolution },
                                                                   set: { model.setFullResolution($0, for: game) }))
                            .toggleStyle(.switch).labelsHidden()
                    } details: {
                        Text(FullResolution.help).caption().fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                }
                // Input delay is here, not under More settings (asked for on 19 Dec): competitive players look for it.
                if caps.frameQueue.contains(game.graphics.backend) {
                    SettingRow(title: "Low input delay",
                               summary: "Your clicks and keys reach the screen about a frame sooner.") {
                        GlassPicker("Low input delay", selection: Binding(get: { game.graphics.frameQueue },
                                                                           set: { model.setFrameQueue($0, for: game) })) {
                            Text("On").tag(FrameQueue.lowInputDelay)
                            Text("Off").tag(FrameQueue.standard)
                            Text("Game's own").tag(FrameQueue.game)
                        }
                        .labelsHidden().fixedSize()
                    } details: {
                        Text(FrameQueue.help).caption().fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                }
                if model.hasVideoMemorySetting(game) {
                    let automatic = VideoMemory.automaticMB(largeGame: largeGame)
                    SettingRow(title: VideoMemory.title,
                               summary: "How much video memory the game is told your Mac has. Raise it if textures "
                                   + "look blurry or the game stutters in new places.") {
                        GlassPicker(VideoMemory.title, selection: Binding(get: { game.graphics.videoMemoryMB },
                                                                          set: { size in
                            if let size, size != game.graphics.videoMemoryMB, VideoMemory.needsWarning(size) {
                                confirmVideoMemory = size
                            } else {
                                model.setVideoMemory(size, for: game)
                            }
                        })) {
                            Text("Automatic (\(VideoMemory.displayName(automatic)))").tag(Int?.none)
                            ForEach(videoMemoryChoices(current: game.graphics.videoMemoryMB), id: \.self) { size in
                                Text(VideoMemory.displayName(size)).tag(Int?.some(size))
                            }
                        }
                        .labelsHidden().fixedSize()
                    } details: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(VideoMemory.help(largeGame: largeGame)).caption().fixedSize(horizontal: false, vertical: true)
                            if let chosen = game.graphics.videoMemoryMB, VideoMemory.needsWarning(chosen) {
                                Label(VideoMemory.warning(chosen), systemImage: "exclamationmark.triangle.fill")
                                    .caption().foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .task(id: game.id) {
                        let this = game
                        largeGame = await Task.detached { VideoMemory.isLargeGame(this) }.value
                    }
                    .alert("Give \(game.name) \(VideoMemory.displayName(confirmVideoMemory ?? 0)) of video memory?",
                           isPresented: Binding(get: { confirmVideoMemory != nil }, set: { if !$0 { confirmVideoMemory = nil } })) {
                        Button("Use \(VideoMemory.displayName(confirmVideoMemory ?? 0))") {
                            if let size = confirmVideoMemory { model.setVideoMemory(size, for: game) }
                            confirmVideoMemory = nil
                        }
                        Button("Cancel", role: .cancel) { confirmVideoMemory = nil }
                    } message: {
                        Text(VideoMemory.warning(confirmVideoMemory ?? 0))
                    }
                    Divider()
                    SettingRow(title: MemoryKeeper.title,
                               summary: "Fewer short freezes in large games. Your other open apps get less memory "
                                   + "while the game runs.") {
                        GlassPicker(MemoryKeeper.title, selection: Binding(get: { game.graphics.keepMemoryMB },
                                                                           set: { model.setKeepMemory($0, for: game) })) {
                            Text("Automatic (\(VideoMemory.displayName((MemoryKeeper.automaticMB() + 512) / 1024 * 1024)))").tag(Int?.none)
                            Text("Off").tag(Int?.some(0))
                        }
                        .labelsHidden().fixedSize()
                    } details: {
                        Text(MemoryKeeper.help).caption().fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                }
                }
                // A store game's traits are read from its own program (`StoreGameProgram`); a store app has none.
                // With the Frame generation row above already on the page, this second line only appears when it has
                // something to offer (a switch to D3DMetal, or adding it): a tick or a dash next to a repeated title
                // is one more thing to read for nothing.
                if !game.isApp, let traits = model.traits[game.id],
                   case let status = FrameGeneration.status(traits: traits, graphics: game.graphics, capabilities: caps,
                                                            d3dMetal4Installed: model.canUseFrameGeneration(game)),
                   status == .switchAvailable || status == .needsD3DMetal4
                    || FrameGenerationChoice.available(for: game.graphics, capabilities: caps).count <= 1 {
                    Divider()
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Frame generation")
                            Text(status.summary).caption()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if status == .switchAvailable, let choice = model.frameGenerationChoice(for: game, traits: traits) {
                            Button("Switch to D3DMetal") { model.applyUpgrade(choice, to: game) }
                        } else if status == .needsD3DMetal4 {
                            Button("Add D3DMetal…") { model.addD3DMetalForFrameGeneration(game) }
                        } else {
                            Icon(status == .available ? "checkmark.circle.fill" : "minus.circle")
                                .foregroundStyle(status == .available ? Theme.accentAlt : Color.secondary)
                        }
                    }
                }
            } else {
                Text("Install the game engine (the card at the top of this page) to choose graphics settings.").foregroundStyle(Theme.warning)
            }
        }
    }
}

/// The game's own icon in the Applications folder (`GameShortcut`), as a switch on the page instead of only in the
/// … menu, so the game opens from Launchpad, Spotlight or the Dock without opening Alloy first. The Icon button
/// beside it opens a window that shows the icon both ways and asks whether the choice is for this game or all.
struct ShortcutCard: View {
    @EnvironmentObject private var model: AppModel
    let game: Game
    @State private var choosingIcon = false

    var body: some View {
        Panel("Shortcut") {
            SettingRow(title: "Show in Applications",
                       summary: "Open \(game.name) from Launchpad, Spotlight or the Dock, without opening Alloy first.",
                       hasDetails: false) {
                HStack(spacing: 12) {
                    Button { choosingIcon = true } label: {
                        HStack(spacing: 6) {
                            GlyphView(glyph: .advanced, size: 13)
                            Text("Icon…")
                        }
                    }
                    .buttonStyle(GlassCapsule(height: 30))
                    .help("Choose how the shortcut’s icon looks")
                    .accessibilityLabel("Shortcut icon options")
                    Toggle("Show in Applications", isOn: Binding(get: { model.shortcut(for: game) != nil },
                                                                 set: { $0 ? model.addShortcut(for: game) : model.removeShortcut(for: game) }))
                        .toggleStyle(.switch).labelsHidden()
                }
            } details: { EmptyView() }
        }
        .sheet(isPresented: $choosingIcon) { ShortcutIconSheet(game: game) { choosingIcon = false } }
    }
}

/// The shortcut icon both ways, side by side, and whether the choice is for this game alone or for every game.
struct ShortcutIconSheet: View {
    @EnvironmentObject private var model: AppModel
    let game: Game
    let close: () -> Void
    @State private var badge = true
    @State private var allGames = false
    @State private var previews: [Bool: NSImage] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Shortcut icon").font(.title2.bold())
                Text("How \(game.name) looks in Applications, Launchpad and the Dock.").foregroundStyle(.secondary)
            }
            HStack(spacing: 16) {
                tile(true, title: "With Alloy’s icon", note: "Shows the game opens in Alloy.")
                tile(false, title: "Game’s picture only", note: "Looks like the game’s own app.")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Use this for").font(.headline)
                Picker("Use this for", selection: $allGames) {
                    Text("This game only").tag(false)
                    Text("All games").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden()
                Text(allGames ? "Every game’s shortcut gets this icon style, including games that had their own choice."
                              : "Other games keep the style they have.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                Button("Done") {
                    model.setShortcutBadge(badge, for: allGames ? nil : game)
                    close()
                }
                .keyboardShortcut(.defaultAction).primaryAction()
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 520)
        .onAppear {
            badge = model.shortcutBadge(for: game)
            previews = [true: model.shortcutIconPreview(for: game, badge: true),
                        false: model.shortcutIconPreview(for: game, badge: false)].compactMapValues { $0 }
        }
    }

    private func tile(_ withBadge: Bool, title: String, note: String) -> some View {
        let selected = badge == withBadge
        return Button { badge = withBadge } label: {
            VStack(spacing: 8) {
                Group {
                    if let image = previews[withBadge] { Image(nsImage: image).resizable().interpolation(.high) }
                    else { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.08)) }
                }
                .frame(width: 128, height: 128)
                Text(title).font(.headline)
                Text(note).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.flat)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(selected ? 0.10 : 0.03)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white.opacity(0.1)), lineWidth: selected ? 2 : 1))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Where the game is kept, with a button to move it to another drive or folder (`AppModel.moveGame`). For Steam's
/// own entry the button adds a Steam library on another drive instead, where Steam then installs games.
struct GameLocationCard: View {
    @EnvironmentObject private var model: AppModel
    let game: Game

    private var isSteamItself: Bool { GameStore.store(for: game) == .steam && !StoreLibraryScanner.startsAGame(game) }

    var body: some View {
        // A store's own app other than Steam has nothing to move from here.
        if GameStore.store(for: game) == nil || GameStore.store(for: game) == .steam {
            Panel("Location") {
                SettingRow(title: isSteamItself ? "Install games on another drive" : "Move this game",
                           summary: isSteamItself
                               ? "Give Steam a folder on another drive or in another place. Steam then offers it when you install a game."
                               : (GameStore.store(for: game) == nil ? "Now \(AppModel.diskSummary(of: game.folder)). " : "")
                                   + "Move it to an external drive or another folder; Alloy keeps it playable.",
                           hasDetails: false) {
                    if let move = model.gameMoves[game.id] {
                        Text(move.buttonLabel).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.secondary)
                    } else {
                        Button(isSteamItself ? "Choose Folder…" : "Move…") {
                            if isSteamItself { model.addSteamLibrary(for: game) } else { model.moveGame(game) }
                        }
                        .buttonStyle(GlassCapsule(height: 30))
                    }
                } details: { EmptyView() }
            }
        }
    }
}

/// The engine the game runs on, first in the Graphics card: which engine, which DirectX versions it runs, and (on
/// (Ray tracing's "coming soon" is a row of its own, under DLSS upscaling.)
struct EngineHeader: View {
    @EnvironmentObject var model: AppModel
    let game: Game

    var body: some View {
        let runtime = model.runtime(for: game)
        let backend = game.graphics.backend
        let alloyEngine = backend == .dxmt && runtime?.hasDXMTD3D12 == true
        HStack(alignment: .center, spacing: 14) {
            GlyphView(glyph: alloyEngine ? .bolt : .box, size: 20, weight: 1.6)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.08)))
            VStack(alignment: .leading, spacing: 3) {
                Text("RUNS ON").font(.system(size: 11, weight: .semibold)).tracking(1.2).foregroundStyle(.secondary)
                Text(backend.displayName(on: runtime)).font(.system(size: 17, weight: .semibold))
                Text(backend.directXVersions(on: runtime)).font(.system(size: 14)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }
}

/// Alloy Frame Generation as a block of its own: what it does, then Off, Smooth and Low delay as tiles (it was a
/// switch with a second menu beside it).
struct FrameGenerationBlock: View {
    let choices: [FrameGenerationChoice]
    let current: FrameGenerationChoice
    let text: FrameGenerationChoice.Explanation
    let choose: (FrameGenerationChoice) -> Void
    @State private var open = false

    private func hint(_ choice: FrameGenerationChoice) -> String {
        switch choice {
        case .off: "Only the game's own frames"
        case .smooth: "Most even picture"
        case .lowDelay: "Quicker to your keys"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                GlyphView(glyph: .frames, size: 18, weight: 1.6)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.08)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(FrameGenerationChoice.title).font(.system(size: 16, weight: .semibold))
                    Text(current == .off ? "Off" : "On · \(current.displayName)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(current == .off ? Color.secondary : Theme.accentAlt)
                }
            }
            Text(text.summary).caption()
            HStack(spacing: 10) {
                ForEach(choices) { choice in
                    let selected = choice == current
                    Button { if !selected { choose(choice) } } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(choice.displayName).font(.system(size: 14, weight: .bold))
                            Text(hint(choice)).font(.system(size: 12)).opacity(0.7)
                        }
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.flat)
                    .foregroundStyle(selected ? Theme.onFill : Color.primary)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white.opacity(0.03))))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(selected ? 0 : 0.1)))
                    .animation(.smooth(duration: 0.2), value: selected)
                    .accessibilityLabel("\(FrameGenerationChoice.title): \(choice.displayName)")
                }
            }
            if text.hasMore {
                Button { withAnimation(.smooth(duration: 0.2)) { open.toggle() } } label: {
                    HStack(spacing: 4) {
                        Text(open ? "Hide details" : "How it works")
                        GlyphView(glyph: .back, size: 7, weight: 1.8).rotationEffect(.degrees(open ? 90 : -90))
                    }
                    .font(.system(size: 13, weight: .medium)).contentShape(Rectangle())
                }
                .buttonStyle(.flat).foregroundStyle(Theme.accentAlt)
                if open { FrameGenerationExplanation(text: text).padding(.top, 2) }
            }
        }
    }
}

/// The game's scroll speed, under More settings.
struct ScrollingCard: View {
    @EnvironmentObject var model: AppModel
    let game: Game

    var body: some View {
        if let caps = model.capabilities(for: game) {
            Panel("Scrolling") {
                let choices = ScrollSpeed.choices.contains(game.scrollSpeedPercent) ? ScrollSpeed.choices
                    : (ScrollSpeed.choices + [game.scrollSpeedPercent]).sorted()
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Scroll speed")
                        Text(caps.scrollSpeed ? ScrollSpeed.help
                             : "Needs the newer game engine. When it's installed, this page offers to move the game onto it.")
                            .caption().fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    GlassPicker("Scroll speed", selection: Binding(get: { game.scrollSpeedPercent },
                                                             set: { model.setScrollSpeed($0, for: game) })) {
                        ForEach(choices, id: \.self) { percent in
                            Text(percent == ScrollSpeed.standard ? "1× (like Windows)" : ScrollSpeed.label(percent)).tag(percent)
                        }
                    }
                    .labelsHidden().fixedSize().disabled(!caps.scrollSpeed)
                }
            }
        }
    }
}

/// A newer game engine is installed than the one this game's environment runs on.
struct EngineUpdateBanner: View {
    @EnvironmentObject var model: AppModel
    let prefix: WinePrefix
    let newest: WineRuntime

    var body: some View {
        let others = model.games.filter { $0.prefixID == prefix.id }.count - 1
        HStack(alignment: .top, spacing: 12) {
            Icon("arrow.down.circle").font(.title3).foregroundStyle(Theme.accent).frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text("A newer game engine is installed").font(.headline)
                Text("The \(prefix.name) environment still runs on an older one. Updating it brings the engine's latest fixes\(others > 0 ? " to the \(others) other game\(others == 1 ? "" : "s") in it too" : ""). Games, saves and settings stay as they are.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Update Environment") { model.moveToNewestEngine(prefix) }
                .buttonStyle(GhostCapsule())
        }
        .padding(16).glassCard()
    }
}

/// A newer game engine can be downloaded.
struct EngineDownloadBanner: View {
    @EnvironmentObject var model: AppModel
    let package: RuntimePackage

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Icon("arrow.down.circle").font(.title3).foregroundStyle(Theme.accent).frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text("Game engine update available").font(.headline)
                Text("\(package.name), with the latest fixes. \(RuntimeInstaller.megabytes(package.downloadBytes)) download. After it installs, Alloy offers to move this game's environment onto it.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Install Update") { model.installEngine(package) }
                .buttonStyle(GhostCapsule())
        }
        .padding(16).glassCard()
    }
}

extension GraphicsCard {
    func sharpWarning(_ caps: BackendCapabilities) -> String {
        var parts = ["Sharp uses Apple MetalFX to upscale every frame to your display's full Retina resolution."]
        if game.graphics.dlss && caps.metalFXUpscaling.contains(game.graphics.backend) {
            parts.append("It turns off DLSS → MetalFX, so the picture isn't upscaled twice.")
        }
        parts.append("If you set a high resolution in the game, upscaling it as well can make the game lag.")
        parts.append("Use Sharp only when the game doesn't run well at a high resolution and you want it to look sharper: choose a lower resolution in the game, and Sharp scales it up.")
        return parts.joined(separator: " ")
    }

    func metalFXScalingNote(sharp: Bool) -> String {
        if sharp { return "Off while Sharp is on: Sharp already upscales every frame with MetalFX." }
        let caps = model.capabilities(for: game)
        let byEngine = caps?.dlssFrameGenerationByEngine.contains(game.graphics.backend) == true
        if let traits = model.traits[game.id], traits.dlss.contains(.streamline) {
            return byEngine ? DLSSUsage.streamlineNoteOnAlloyEngine : DLSSUsage.streamlineNote
        }
        var note = "Games that support NVIDIA DLSS use Apple MetalFX upscaling instead: turn on DLSS in the game's graphics settings. Turn this off if the game looks scaled or blurry."
        if let caps, caps.metalFXFrameGeneration.contains(game.graphics.backend) {
            note += " DLSS Frame Generation runs as MetalFX frame interpolation (DirectX 12 games)."
        } else if byEngine {
            note += " DLSS Frame Generation in a DirectX 12 game works on Alloy's engine with this switch on or off."
        }
        if let traits = model.traits[game.id], !traits.dlss.contains(.upscaling) {
            note += " No DLSS files were found in this game's folder, so it may make no difference here."
        }
        return note
    }
}

struct ModeTile: View {
    let mode: PlayMode
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                GlyphView(glyph: mode.glyph, size: 20, weight: 1.5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.displayName).font(.system(size: 14, weight: .bold))
                    Text(selected ? "On" : "Off").font(.system(size: 12, weight: .medium)).tracking(1)
                        .textCase(.uppercase).opacity(0.6)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.flat)
        .foregroundStyle(selected ? Theme.onFill : Color.primary)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white.opacity(0.03))))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(selected ? 0.0 : 0.1)))
        .animation(.smooth(duration: 0.2), value: selected)
    }
}

/// Wine Mono in one environment: installed, or a one-click install (confirmed first: it downloads from WineHQ).
struct DotNetRow: View {
    @EnvironmentObject var model: AppModel
    let prefix: WinePrefix
    var gameNeedsIt = false
    @State private var confirm = false

    var body: some View {
        let installed = model.isInstalled(.dotNet, in: prefix)
        let status = model.componentStatus[prefix.id]
        HStack(alignment: .top, spacing: 12) {
            Icon(installed ? "checkmark.seal.fill" : "shippingbox")
                .foregroundStyle(installed ? Theme.success : (gameNeedsIt ? Theme.warning : Color.secondary))
            VStack(alignment: .leading, spacing: 3) {
                Text(WindowsComponent.dotNet.displayName).bold()
                Text(installed ? "Installed in \(prefix.name)."
                     : gameNeedsIt ? "This game is a .NET program, so it needs this." : "Only for games and launchers written in C# or XNA.")
                    .caption()
            }
            Spacer()
            if status == nil && !installed {
                Button("Install .NET Support…") { confirm = true }.disabled(!prefix.isInitialized())
            }
        }
        .confirmationDialog("Install .NET support in “\(prefix.name)”?", isPresented: $confirm) {
            Button("Download from WineHQ and Install") { model.install([.dotNet], into: prefix) }
        } message: {
            Text("Alloy downloads Wine Mono (about 80 MB) from dl.winehq.org, checks it against the checksum built into this Wine, and installs it in this environment with Wine's msiexec.")
        }
    }
}

/// Microsoft's Visual C++ runtime in one environment: its version, or an Install button (confirmed first, because it
/// downloads and runs Microsoft's installer).
struct VisualCppRow: View {
    @EnvironmentObject var model: AppModel
    let prefix: WinePrefix
    var gameNeedsIt = false
    @State private var confirm = false

    var body: some View {
        let version = model.visualCppVersion(in: prefix)
        let status = model.componentStatus[prefix.id]
        HStack(alignment: .top, spacing: 12) {
            Icon(version == nil ? "shippingbox" : "checkmark.seal.fill")
                .foregroundStyle(version == nil ? (gameNeedsIt ? Theme.warning : Color.secondary) : Theme.success)
            VStack(alignment: .leading, spacing: 3) {
                Text("Microsoft Visual C++ 2015–2022 runtime").bold()
                if let status {
                    Text(status).caption()
                } else if let version {
                    Text("Installed in \(prefix.name) (\(version)).").caption()
                } else {
                    Text(gameNeedsIt ? "This game comes with Microsoft's installer, so it most likely needs it. Games without it ask for “Visual C++” or report a missing MSVCP140.dll."
                                     : "Needed by most recent games. Games without it ask for “Visual C++” or report a missing MSVCP140.dll.")
                        .caption()
                }
            }
            Spacer()
            if status != nil {
                ProgressView().controlSize(.small)
            } else if version == nil {
                Button("Install Visual C++…") { confirm = true }
                    .disabled(!prefix.isInitialized())
                    .primaryAction(gameNeedsIt ? Theme.accent : Theme.accentAlt)
            }
        }
        .confirmationDialog("Install Visual C++ in “\(prefix.name)”?", isPresented: $confirm) {
            Button("Download from Microsoft and Install") { model.installVisualCpp(into: prefix) }
        } message: {
            Text(VisualCppRuntime.canInstall(in: prefix) ? confirmText
                 : "\(prefix.name) cannot run 32-bit programs, which Microsoft's installer needs. Use a new environment for this game, then install Visual C++ there.")
        }
    }

    var confirmText: String {
        let missing = VisualCppRuntime.Architecture.allCases.filter { VisualCppRuntime.verifiedInstaller($0, in: model.visualCppDownloads) == nil }
        let download = missing.isEmpty ? "Microsoft's installers are already downloaded and verified."
            : "Alloy downloads Microsoft's Visual C++ 2015–2022 Redistributable (\(missing.map { "\($0.rawValue) about \($0.approximateMegabytes) MB" }.joined(separator: ", "))) from microsoft.com and checks it against the checksum Microsoft publishes in its download address."
        return download + " It then runs Microsoft's installer silently in this environment (64-bit and 32-bit) and tells Wine to use Microsoft's DLLs. Other games in this environment can use it too."
    }
}

/// Offers to move a game off a slow graphics path onto the one Alloy measured fastest.
/// One setting on a game's page, kept short: its name, one line anyone can read, and its control. The longer
/// explanation stays folded away until "How it works" is clicked, so the page reads as a short list of switches
/// instead of paragraphs.
struct SettingRow<Control: View, Details: View>: View {
    let title: String
    let summary: String
    var hasDetails = true
    @ViewBuilder var control: () -> Control
    @ViewBuilder var details: () -> Details
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 15, weight: .medium))
                    Text(summary).caption().fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                control()
            }
            if hasDetails {
                Button { withAnimation(.smooth(duration: 0.2)) { open.toggle() } } label: {
                    HStack(spacing: 4) {
                        Text(open ? "Hide details" : "How it works")
                        // The app's own arrow (it points left as drawn), turned down while closed and up while open.
                        GlyphView(glyph: .back, size: 7, weight: 1.8).rotationEffect(.degrees(open ? 90 : -90))
                    }
                    .font(.system(size: 13, weight: .medium)).contentShape(Rectangle())
                }
                .buttonStyle(.flat).foregroundStyle(Theme.accentAlt)
                if open { details().padding(.top, 2) }
            }
        }
    }
}

/// Shown each time Frame Generation is switched on: what it does, how to use it, what it is good and bad at, and
/// that turning it off is the answer when the picture looks wrong.
struct FrameGenerationIntro: View {
    let gameName: String
    let guide: FrameGenerationChoice.Guide
    let done: () -> Void
    let turnOff: () -> Void

    private func list(_ title: String, _ lines: [String], numbered: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(numbered ? "\(index + 1)." : "•").foregroundStyle(.secondary).monospacedDigit().fixedSize()
                    Text(line).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The text's own height, measured: the sheet is as tall as the text, up to what the window has room for, and
    /// scrolls past that (with the "When it adds no frames" list it is taller than a small window).
    @State private var textHeight: CGFloat = 600

    private var roomInWindow: CGFloat {
        max(320, (NSApp.keyWindow?.contentLayoutRect.height ?? 800) - 140)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Frame Generation is on for \(gameName)").font(.title2.bold())
                    Text(guide.howItWorks).fixedSize(horizontal: false, vertical: true)
                    list("How to use it", guide.steps, numbered: true)
                    list("Good for", guide.pros)
                    list("Watch out for", guide.cons)
                    if !guide.whenItStops.isEmpty { list(FrameGenerationChoice.Explanation.stopsTitle, guide.whenItStops) }
                    Text(guide.whenToTurnOff).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(GeometryReader { box in Color.clear.preference(key: IntroTextHeight.self, value: box.size.height) })
            }
            .frame(height: min(textHeight, roomInWindow))
            .onPreferenceChange(IntroTextHeight.self) { textHeight = $0 }
            HStack {
                Button("Turn It Off", action: turnOff)
                Spacer()
                Button("Got It", action: done).keyboardShortcut(.defaultAction)
            }
        }
        .font(.body)
        .padding(26)
        .frame(width: 560)
    }
}

private struct IntroTextHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The rest of the frame generation explanation, under its row's one-line summary: the choices in a line each, the
/// steps to take in the game's own menu as a short numbered list, and who makes the extra pictures.
struct FrameGenerationExplanation: View {
    let text: FrameGenerationChoice.Explanation

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(text.choices, id: \.self) { line in
                Text(line).caption().fixedSize(horizontal: false, vertical: true)
            }
            if !text.gameSteps.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(FrameGenerationChoice.Explanation.gameStepsTitle).caption().fontWeight(.semibold)
                    ForEach(Array(text.gameSteps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            // The number keeps its own width, so the step starts right after it; the caption style
                            // otherwise lets both share the row evenly, which pushed the steps to the middle.
                            Text("\(index + 1).").font(.callout).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                            Text(step).font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.top, 2)
            }
            if let source = text.source {
                Text(source).caption().fixedSize(horizontal: false, vertical: true)
            }
            // Why the frame counter doesn't double, or the picture looks rough: the engine's own rules.
            if !text.stops.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(FrameGenerationChoice.Explanation.stopsTitle).caption().fontWeight(.semibold)
                    ForEach(text.stops, id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("•").font(.callout).foregroundStyle(.secondary).fixedSize()
                            Text(line).font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
    }
}

/// A game that ships DLSS Frame Generation, while no engine it can use has D3DMetal 4 to run it.
struct FrameGenerationBanner: View {
    @EnvironmentObject var model: AppModel
    let game: Game

    /// Alloy's own frame generation already works for the game on its current graphics path.
    private var alloyFrames: Bool {
        FrameGenerationChoice.available(for: game.graphics, capabilities: model.capabilities(for: game)).count > 1
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Icon("square.stack.3d.forward.dottedline.fill").font(.title2).foregroundStyle(Theme.accentAlt)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(game.name) supports frame generation").font(.headline)
                Text((alloyFrames ? "Alloy Frame Generation works with it now: turn it on under More settings. " : "")
                     + "It also ships NVIDIA DLSS Frame Generation, which Apple's D3DMetal 4 can run as MetalFX frame generation, for up to twice the frames on screen. D3DMetal comes with Apple's “\(D3DMetalVersion.recommendedDownloadName)”, which Alloy isn't allowed to include: add it, and the game is switched to D3DMetal. D3DMetal 4's frame generation isn't tested in Alloy yet.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Link("Get It from Apple", destination: D3DMetalVersion.downloadPage)
                    .font(.callout)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                if model.importingD3DMetal { ProgressView().controlSize(.small) }
                Button("Add D3DMetal…") { model.addD3DMetalForFrameGeneration(game) }
                    .controlSize(.large).primaryAction(Theme.accent).disabled(model.importingD3DMetal)
                Button("Not Now") { model.declineFrameGeneration(for: game) }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .glassCard(cornerRadius: 22)
    }
}

struct UpgradeBanner: View {
    @EnvironmentObject var model: AppModel
    let game: Game
    let choice: GraphicsDefaults.Choice

    var body: some View {
        let target = choice.backend == .dxmt ? "Alloy Engine" : "D3DMetal"
        let fromD3DMetal = choice.backend == .dxmt && game.graphics.backend == .d3dMetal
        let alloyFrames = FrameGenerationChoice.available(for: game.graphics, capabilities: model.capabilities(for: game)).count > 1
        let plainDXMT = !choice.frameGeneration && game.graphics.backend.isPlainDXMT(on: model.runtime(for: game))
        let needsNewEnvironment = !plainDXMT && model.prefix(game.prefixID)?.runtimeID != choice.runtime?.id
        HStack(alignment: .top, spacing: 14) {
            Icon(choice.frameGeneration ? "square.stack.3d.forward.dottedline.fill" : "bolt.fill")
                .font(.title2).foregroundStyle(Theme.accentAlt)
            VStack(alignment: .leading, spacing: 6) {
                if choice.frameGeneration {
                    Text(alloyFrames ? "Frame generation on D3DMetal" : "Frame generation available").font(.headline)
                    Text((alloyFrames ? "Alloy Frame Generation already works with \(game.name): turn it on under More settings. " : "")
                         + "\(game.name) also ships NVIDIA DLSS Frame Generation. On D3DMetal 4 it runs as Apple MetalFX frame generation, made from the game's own motion data, for up to twice the frames on screen. After switching, turn on DLSS Frame Generation in the game's graphics settings. It works best when the game already runs at 40 FPS or more, and adds a little input delay. D3DMetal 4's frame generation isn't tested in Alloy yet.")
                        .foregroundStyle(.secondary)
                } else if plainDXMT {
                    // On an engine whose DirectX 10+ is DXMT's, Compatibility mode still draws with DXMT: said as it is.
                    Text("Compatibility mode is on").font(.headline)
                    Text("\(game.name) runs with the engine's plain settings: no upscaling, frame generation, frame rate cap or DLSS. Turn Compatibility mode off to use them.")
                        .foregroundStyle(.secondary)
                } else if fromD3DMetal {
                    Text("A faster engine is available").font(.headline)
                    Text("\(game.name) runs on D3DMetal. Alloy Engine, Alloy's own engine, runs DirectX 10 and 11 games faster. You can switch back here any time.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Faster graphics available").font(.headline)
                    Text([.dxmt, .d3dMetal].contains(game.graphics.backend)
                         ? "\(game.name) is set to \(game.graphics.backend.displayName), but the engine in its environment doesn't include it, so it runs with slower graphics. \(choice.reason)"
                         : "\(game.name) is set to \(game.graphics.backend.displayName), which is far slower than Metal. \(choice.reason)")
                        .foregroundStyle(.secondary)
                }
                if needsNewEnvironment, let runtime = choice.runtime {
                    Text("Switching makes a new environment on \(runtime.displayName). The current environment stays on disk with its saves.")
                        .caption()
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                if plainDXMT {
                    Button("Turn Off Compatibility Mode") { model.setCompatibilityMode(false, for: game) }
                        .controlSize(.large).primaryAction(Theme.accent)
                } else {
                    Button("Switch to \(target)") { model.applyUpgrade(choice, to: game) }
                        .controlSize(.large).primaryAction(Theme.accent)
                }
                if choice.frameGeneration {
                    Button("Not Now") { model.declineFrameGeneration(for: game) }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                } else if choice.backend == .dxmt, !plainDXMT {
                    Button("Not Now") { model.declineAlloyEngine(for: game) }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                }
            }
        }
        .padding(18)
        .glassCard(cornerRadius: 22)
    }
}

/// Edits a game's configuration. Only options the selected runtime supports are shown.
struct GameEditor: View {
    @EnvironmentObject var model: AppModel
    let traits: GameTraits?
    @State private var draft: Game
    /// The saved game the draft was taken from, so a change made outside the editor can be told from an edit in it.
    @State private var base: Game
    @State private var argumentText: String
    @State private var newEnvKey = ""
    @State private var newEnvValue = ""
    @State private var candidates: [ExecutableScanner.Candidate] = []
    /// A graphics path in another engine the game was just moved to, for the line under the picker.
    @State private var switched: GraphicsBackendKind?

    /// Where Save Changes and Revert are drawn: the page's bar (above Scrolling) when given, the editor's top otherwise.
    var actions: EditorActions? = nil

    init(game: Game, traits: GameTraits? = nil, actions: EditorActions? = nil) {
        self.traits = traits
        self.actions = actions
        _draft = State(initialValue: game)
        _base = State(initialValue: game)
        // A store game's address (steam://…) is not shown: it is not the person's to edit, and a save always keeps it.
        _argumentText = State(initialValue: ArgumentParser.join(StoreLibraryScanner.editableArguments(of: game)))
    }

    var body: some View {
        let caps = model.capabilities(for: draft)
        VStack(spacing: 18) {
            if actions == nil {
                HStack {
                    Spacer()
                    Button("Revert") { revert() }.disabled(!hasChanges)
                    Button("Save Changes") { save() }
                        .primaryAction(Theme.accent).disabled(!hasChanges)
                }
            }
            Panel("Game") {
                Form {
                    TextField("Name", text: $draft.name)
                    GlassPicker("Executable", selection: $draft.executableRelativePath) {
                        Text(draft.executableRelativePath).tag(draft.executableRelativePath)
                        ForEach(candidates.filter { $0.relativePath != draft.executableRelativePath }, id: \.relativePath) {
                            Text($0.relativePath).tag($0.relativePath)
                        }
                    }
                    Text("The program Alloy starts. Change it if the game has a separate launcher or a 64-bit version.")
                        .caption()
                    GlassPicker("Environment", selection: $draft.prefixID) {
                        Text("None").tag(UUID?.none)
                        ForEach(model.ownPrefixes) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    Text("The Windows setup the game runs in, with its own C: drive, registry and saves. Games in the same environment share them, like Steam games do.")
                        .caption()
                    GlassPicker("Engine", selection: $draft.runtimeID) {
                        Text("The environment's engine").tag(String?.none)
                        ForEach(model.runtimes) { Text($0.displayName).tag(String?.some($0.id)) }
                    }
                    Text("Leave this on the environment's engine. Pick another and Alloy asks before the game next starts, then moves the whole environment to it. To use a graphics path from another engine, pick it under Graphics backend below and Alloy moves the game for you.")
                        .caption()
                    TextField("Launch arguments", text: $argumentText, prompt: Text("e.g. -dx11 -windowed"))
                    Text("Extra words added after the program's name when it starts, as a game's shortcut would on Windows. Leave empty unless a guide tells you to add one.")
                        .caption()
                }
            }

            Panel("Graphics & performance") {
                if let caps {
                    Form {
                        let options = model.backendOptions(for: draft)
                        GlassPicker("Graphics backend", selection: Binding(get: { draft.graphics.backend }, set: { kind in
                            // Saved straight away, as the caption says (3.0.1 kept a choice in this engine as an unsaved
                            // edit, with Save Changes far up the page, so players thought it had switched): one in
                            // another engine gets the game its own environment there, set up when the game next
                            // starts; D3DMetal is added from Apple's toolkit first.
                            switch options.first(where: { $0.kind == kind })?.option {
                            case nil: draft.graphics.backend = kind
                            case .here?:
                                if let saved = model.chooseBackend(kind, for: merged ?? draft) { draft = saved }
                            default:
                                if let saved = model.chooseBackend(kind, for: merged ?? draft) { draft = saved; switched = kind }
                            }
                        })) {
                            ForEach(options, id: \.kind) { entry in
                                switch entry.option {
                                case .here: Text(entry.kind.settingsMenuLabel(on: model.runtime(for: draft))).tag(entry.kind)
                                case .otherEngine(let runtime): Text("\(entry.kind.settingsMenuLabel(on: runtime)) (on \(runtime.displayName))").tag(entry.kind)
                                case .addD3DMetal: Text("\(entry.kind.displayName), \(entry.kind.directXVersions) (add from Apple's Game Porting Toolkit)").tag(entry.kind)
                                }
                            }
                        }
                        Text("How the game's DirectX graphics become Metal. Alloy's engine is fastest for DirectX 10 and 11; D3DMetal (from Apple) runs DirectX 11 and 12; \(model.runtime(for: draft)?.hasDXMT == true ? "Compatibility mode runs the game with the engine's plain settings (DirectX 10 and up still through Alloy's engine)" : "Compatibility (WineD3D) is slower but works with more old games"). Picking one switches the game straight away.")
                            .caption()
                        if options.contains(where: { $0.kind == .dxmt && $0.option == .here }), model.runtime(for: draft)?.hasDXMTD3D12 == true {
                            Text("Alloy Game Engine DirectX 1–12 runs every DirectX version: DirectX 10 and 11 on its own engine, DirectX 12 as an experimental feature (without needing D3DMetal, with Alloy Frame Generation), and DirectX 1 to 9 in Compatibility mode. If a DirectX 12 game lags or looks wrong, switch it to D3DMetal above.")
                                .caption()
                        }
                        if model.importingD3DMetal {
                            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Adding D3DMetal…").caption() }
                        } else if let switched, switched == draft.graphics.backend {
                            Text("\(draft.name) now runs on \(switched.displayName) in its own environment. Alloy sets it up when you press Play; the previous environment stays with its saves.")
                                .caption()
                        }
                        if case .experimental(let note) = caps.status(of: draft.graphics.backend) {
                            Label { Text(note) } icon: { Icon("exclamationmark.triangle") }.font(.callout).foregroundStyle(Theme.warning)
                        }
                        GlassPicker("Preset", selection: $draft.graphics.preset) {
                            ForEach(QualityPreset.allCases) { Text($0.displayName).tag($0) }
                        }
                        Text(draft.graphics.preset.summary).caption()
                        if FrameRateCap.isSupported(by: draft.graphics.backend) {
                            GlassPicker("Frame rate cap", selection: $draft.graphics.frameRateCap) {
                                Text("Display maximum (\(DisplayInfo.refreshRate()) FPS)").tag(FrameRateCap.displayMaximum)
                                ForEach(frameCapChoices(current: draft.graphics.frameRateCap), id: \.self) { fps in
                                    Text("\(fps) FPS").tag(FrameRateCap.fixed(fps))
                                }
                                Text("Off").tag(FrameRateCap.off)
                            }
                            Text("The highest frame rate the game runs at. A game that renders faster than the display shows its frames unevenly, which looks like stutter. The display maximum is the smoothest; the in-game limit can stay on Unlimited.")
                                .caption()
                        }
                        if draft.graphics.backend != .d3dMetal {
                            Toggle("Force DirectX 11 (Unreal and Unity games)", isOn: $draft.graphics.forceDX11)
                            Text("Asks the game to use DirectX 11 instead of 12 (-dx11 for Unreal Engine, -force-d3d11 for Unity). Many games then run on Alloy's engine with DirectX 11, which is often faster and steadier than DirectX 12. Not used on D3DMetal, which runs DirectX 12.")
                                .caption()
                        }
                        if draft.graphics.backend == .dxmt {
                            Picker("Shader Model (DirectX 12)", selection: $draft.graphics.shaderModel) {
                                ForEach(ShaderModel.Setting.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            Text(ShaderModel.help).caption()
                            Picker("Graphics card shown to the game", selection: $draft.graphics.graphicsCard) {
                                ForEach(ReportedGraphicsCard.Setting.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            Text(ReportedGraphicsCard.help).caption()
                        }
                        if caps.supportsMetalHUD {
                            Toggle("Show metrics when the game starts", isOn: $draft.graphics.metalHUD)
                            Text(model.settings.metricsShortcut
                                 ? "Metrics show FPS, frame time, memory and resolution. Press \(MetricsHotKey.display) while playing to show or hide them. \(MetricsHUD.resolutionHelp)"
                                 : "Metrics show FPS, frame time, memory and resolution. Turn on the metrics shortcut in Settings to show them while playing. \(MetricsHUD.resolutionHelp)")
                                .caption()
                        }
                        if caps.supportsAVXAdvertisement {
                            Toggle("Advertise AVX to the game (Rosetta 2)", isOn: $draft.graphics.advertiseAVX)
                            Text("Tells the game the processor supports AVX, which Rosetta 2 can translate. Some newer games refuse to start without it. Leave on.")
                                .caption()
                        }
                        // Shown for 32-bit games, and when the traits aren't known yet.
                        // Only where it applies: the folder has such a file, or the switch is off for this game.
                        if !draft.loadsFolderModFiles || !ModLoaderDLLs.present(beside: draft.executableURL).isEmpty {
                            Toggle(ModLoaderDLLs.settingTitle, isOn: $draft.loadsFolderModFiles)
                            Text(ModLoaderDLLs.settingHelp).caption()
                        }
                        if caps.largeAddressSpace && (traits.map { $0.machine == .x86 } ?? true) {
                            Toggle("More memory for 32-bit games", isOn: $draft.largeAddressSpace)
                            Text(LargeAddressSpace.help).caption()
                        }
                        if CncDDraw.bundledFolder != nil && (traits.map { $0.machine == .x86 } ?? true) {
                            GlassPicker("DirectDraw", selection: $draft.directDraw) {
                                ForEach(DirectDrawMode.allCases) { Text($0.displayName).tag($0) }
                            }
                            Text(CncDDraw.help).caption()
                        }
                        if !caps.rayTracing.contains(draft.graphics.backend), RayTracing.thisMacHasHardwareRayTracing,
                           draft.graphics.backend == .dxmt {
                            Text(RayTracing.needsD3DMetal).caption()
                        }
                        if caps.syncModes.count > 1 {
                            GlassPicker("Synchronisation", selection: $draft.graphics.syncMode) {
                                ForEach(caps.syncModes, id: \.self) { Text($0.displayName).tag($0) }
                            }
                            Text("How the game's threads wait for each other. The default (MSync) is the fastest on macOS. Try another only if a game freezes or crashes at the same moment every time.")
                                .caption()
                        }
                        if draft.graphics.backend == .dxvk {
                            TextField("DXVK shader cache folder", text: Binding(
                                get: { draft.graphics.shaderCachePath ?? "" },
                                set: { draft.graphics.shaderCachePath = $0.isEmpty ? nil : $0 }))
                        }
                    }
                    Text("These are launch-level settings. In-game settings (shadows, textures, resolution) are set inside the game.")
                        .caption()
                } else {
                    Text("Install a Wine runtime to see the graphics options it supports.").foregroundStyle(Theme.warning)
                }
            }

            Panel("Environment variables (advanced)") {
                Label { Text("Advanced: wrong values can stop a game from starting. DYLD_* and Alloy-managed variables are blocked.") } icon: { Icon("exclamationmark.triangle") }.font(.callout).foregroundStyle(Theme.warning)
                ForEach(draft.environment.keys.sorted(), id: \.self) { key in
                    HStack {
                        Text(key).font(.body)
                        Text("=")
                        Text(draft.environment[key] ?? "").font(.body).foregroundStyle(.secondary)
                        Spacer()
                        Button { draft.environment[key] = nil } label: { Icon("minus.circle") }.buttonStyle(.flat)
                    }
                }
                HStack {
                    TextField("NAME", text: $newEnvKey).frame(width: 200)
                    TextField("value", text: $newEnvValue)
                    Button("Add") {
                        let key = newEnvKey.trimmingCharacters(in: .whitespaces)
                        do {
                            try EnvironmentValidator.validate([key: newEnvValue])
                            draft.environment[key] = newEnvValue
                            newEnvKey = ""; newEnvValue = ""
                        } catch { model.report(error, title: "Invalid variable") }
                    }
                    .disabled(newEnvKey.isEmpty)
                }
            }

        }
        .onAppear { connect() }
        .onChange(of: hasChanges) { _, changed in actions?.hasChanges = changed }
        // Saved outside the editor: what wasn't edited here follows, what was typed here stays.
        .onChange(of: original) { _, saved in
            guard let saved, saved != base else { return }
            let shown = ArgumentParser.join(StoreLibraryScanner.editableArguments(of: base))
            if argumentText == shown { argumentText = ArgumentParser.join(StoreLibraryScanner.editableArguments(of: saved)) }
            draft = draft.following(saved, from: base)
            base = saved
        }
        .task(id: draft.id) {
            let folder = draft.folder
            candidates = await Task.detached { ExecutableScanner.scan(folder: folder) }.value
        }
    }

    var original: Game? { model.game(draft.id) }


    /// Fixed caps below the display's rate (the display maximum covers its own rate, and a cap above it does nothing),
    /// plus a saved value that is not in the list.
    func frameCapChoices(current: FrameRateCap) -> [Int] {
        let rate = DisplayInfo.refreshRate()
        var choices = [30, 40, 60, 90, 120, 144, 165, 240].filter { $0 < rate }
        if case .fixed(let fps) = current, !choices.contains(fps) { choices.append(fps); choices.sort() }
        return choices
    }

    /// Applies only user-editable fields onto the latest stored game, so launch bookkeeping
    /// (last played, confirmed fingerprint) made while editing is not overwritten.
    var merged: Game? {
        guard var g = original else { return nil }
        g.name = draft.name
        g.executableRelativePath = draft.executableRelativePath
        g.prefixID = draft.prefixID
        g.runtimeID = draft.runtimeID
        g.arguments = StoreLibraryScanner.arguments(ArgumentParser.split(argumentText), keepingAddressOf: g)
        g.environment = draft.environment
        g.graphics = draft.graphics
        g.largeAddressSpace = draft.largeAddressSpace
        g.loadsFolderModFiles = draft.loadsFolderModFiles
        g.directDraw = draft.directDraw
        // Cover and background are set in their own card (`ArtworkCard`), saved straight away, not here.
        g.notes = draft.notes
        return g
    }

    var hasChanges: Bool { merged.map { $0 != original } ?? false }

    func save() {
        if let merged { model.save(merged) }
    }

    func revert() {
        guard let original else { return }
        draft = original
        base = original
        argumentText = ArgumentParser.join(StoreLibraryScanner.editableArguments(of: original))
    }

    /// Hands Save and Revert to the page's bar, each time the editor appears.
    func connect() {
        guard let actions else { return }
        actions.save = { save() }
        actions.revert = { revert() }
        actions.hasChanges = hasChanges
    }
}

/// Save Changes and Revert for the game editor, which lives further down the page (`GameEditor`).
@MainActor final class EditorActions: ObservableObject {
    @Published var hasChanges = false
    var save: () -> Void = {}
    var revert: () -> Void = {}
}

struct EditorSaveBar: View {
    @ObservedObject var actions: EditorActions

    var body: some View {
        HStack {
            Spacer()
            Button("Revert") { actions.revert() }.disabled(!actions.hasChanges)
            Button("Save Changes") { actions.save() }
                .primaryAction(Theme.accent).disabled(!actions.hasChanges)
        }
    }
}

/// DLLs the person added to this game's environment, and the button to add more.
struct ExtraDLLsPanel: View {
    @EnvironmentObject var model: AppModel
    let game: Game

    var body: some View {
        Panel("Extra DLLs") {
            Text("When a program says a DLL is missing, add the file here and Alloy puts it in this environment and tells Wine to use it. Use the file from the program's own installer or its maker: DLL download websites often spread malware. Windows drivers (.sys) can't be used, because Wine can't load drivers.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if game.customDLLs.isEmpty {
                Text("None added.").font(.callout).foregroundStyle(.tertiary)
            } else {
                ForEach(game.customDLLs) { dll in
                    HStack(spacing: 10) {
                        Icon(.box).foregroundStyle(.secondary)
                        Text(dll.name).font(.callout)
                        Text(dll.architectureName).caption()
                        Spacer()
                        Button("Remove") { model.removeDLL(dll, from: game) }.secondaryAction()
                    }
                }
            }
            HStack {
                Spacer()
                Button("Add DLL…") { model.chooseDLLs(for: game) }.secondaryAction()
                    .disabled(model.prefix(game.prefixID) == nil)
            }
        }
    }
}

