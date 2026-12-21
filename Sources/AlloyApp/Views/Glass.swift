import AppKit
import SwiftUI
import AlloyCore

// Game art across the whole window, with Liquid Glass controls floating over it: a capsule of
// tabs at the top, glass buttons on the banner and a glass bar for the game that's playing. On macOS before 26 the
// same shapes are drawn with the system's translucent material.

extension View {
    /// Liquid Glass in `shape` on macOS 26 and later; a translucent material with a hairline edge before that.
    /// Reduce Transparency and Increase Contrast give a solid surface instead.
    func liquidGlass<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(LiquidGlass(shape: shape, tint: tint, interactive: interactive))
    }

    /// Content cards' glass: a flat, lightly frosted layer over the art with a fine light edge, as macOS draws glass in
    /// a window that isn't in front. It takes on the art's colour, and it's cheap to redraw while a page scrolls.
    func solidGlass<S: Shape>(_ shape: S, tint: Color = .white.opacity(0.1)) -> some View {
        modifier(SolidGlass(shape: shape, tint: tint))
    }
}

private struct LiquidGlass<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color?
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            SolidSurface(shape: shape, contrast: contrast).apply(to: content)
        } else if #available(macOS 26, *) {
            content.glassEffect(glass, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .background(tint.map { shape.fill($0) })
                .overlay(shape.stroke(Color.white.opacity(0.12), lineWidth: 1))
        }
    }

    @available(macOS 26, *)
    private var glass: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}

private struct SolidGlass<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            SolidSurface(shape: shape, contrast: contrast).apply(to: content)
        } else {
            content
                .background(shape.fill(tint))
                .overlay(shape.stroke(Color.white.opacity(0.1), lineWidth: 1))
        }
    }
}

/// An opaque surface for Reduce Transparency and Increase Contrast.
private struct SolidSurface<S: Shape> {
    let shape: S
    let contrast: ColorSchemeContrast
    func apply<V: View>(to content: V) -> some View {
        content
            .background(shape.fill(Color(white: 0.13)))
            .overlay(shape.stroke(Color.white.opacity(contrast == .increased ? 0.5 : 0.16), lineWidth: 1))
    }
}

/// Glass controls that sit together share one glass layer, so they blend when close (macOS 26).
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: Content
    var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// A capsule of glass. `prominent` is the page's main action: white glass with dark text.
struct GlassCapsule: ButtonStyle {
    var prominent = false
    var tint: Color? = nil
    var height: CGFloat = 38
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(prominent ? Theme.onFill : Color.white)
            .shadow(color: .black.opacity(prominent ? 0 : 0.35), radius: 1.5, y: 0.5)
            .padding(.horizontal, prominent ? 22 : 16).frame(height: height)
            .contentShape(Capsule())
            .modifier(CapsuleSurface(prominent: prominent, tint: tint))
            .opacity(isEnabled ? 1 : 0.5)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.smooth(duration: 0.15), value: configuration.isPressed)
    }
}

/// White for the main action, glass for the rest.
private struct CapsuleSurface: ViewModifier {
    let prominent: Bool
    let tint: Color?
    func body(content: Content) -> some View {
        if prominent {
            content.background(Capsule().fill(Color.white.opacity(0.94))).shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        } else {
            content.liquidGlass(Capsule(), tint: tint, interactive: true)
        }
    }
}

private struct WindowHeightKey: EnvironmentKey { static let defaultValue: CGFloat = 800 }

extension EnvironmentValues {
    /// The window's height. Banners size from this rather than their scroll view, which shrinks when a bar shows at the bottom.
    var windowHeight: CGFloat {
        get { self[WindowHeightKey.self] }
        set { self[WindowHeightKey.self] = newValue }
    }
}

/// A round glass button holding one icon.
struct GlassCircle: ButtonStyle {
    var size: CGFloat = 38
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .contentShape(Circle())
            .liquidGlass(Circle(), interactive: true)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
    }
}

extension View {
    /// A column of at most `maxWidth`, centred in the window, so pages don't stretch across a wide display.
    func centeredColumn(_ maxWidth: CGFloat = 1040) -> some View {
        frame(maxWidth: maxWidth).frame(maxWidth: .infinity)
    }
}

/// The grey line under an option that says what it does. Wraps instead of widening its form.
struct CaptionStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.system(size: 14)).foregroundStyle(.secondary)
            .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 680, alignment: .leading)
    }
}

extension View {
    func caption() -> some View { modifier(CaptionStyle()) }
}

extension Font {
    /// The big titles over game art.
    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .bold) }
}

// MARK: - Window backdrop

/// The window's background: the featured game's banner, blurred and dark, so the glass has colour to bend.
struct AmbientBackdrop: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            Theme.canvas
            // The art of the game on the library's banner behind every page, changing as the banner moves on;
            // graphite until there's a game with art.
            if let game = model.backdropGame,
               let image = CoverImages.blurred(model.cover(for: game).hero ?? model.cover(for: game).portrait) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    .opacity(0.45)
                    .id(game.id)
                    .transition(.opacity)
                LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
            } else {
                GraphiteBackdrop().transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .animation(.smooth(duration: 0.8), value: model.backdropGame?.id)
    }
}

/// Behind Setup, Advanced and the other plain pages: graphite with depth. A soft light from the top, and the latest
/// game's art blurred and drained of colour as a faint texture, so the page isn't a flat grey but never takes on a tint.
struct GraphiteBackdrop: View {
    var texture: NSImage?

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.105), Color(white: 0.06), Color(white: 0.04)], startPoint: .top, endPoint: .bottom)
            if let texture {
                Image(nsImage: texture).resizable().aspectRatio(contentMode: .fill)
                    .saturation(0).opacity(0.1)
            }
            RadialGradient(colors: [Color.white.opacity(0.09), .clear], center: .top, startRadius: 0, endRadius: 700)
            RadialGradient(colors: [Color.white.opacity(0.035), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 600)
        }
        .ignoresSafeArea()
    }
}

extension AppModel {
    /// The game whose art is behind the window: the open game page, else the banner's current game.
    var backdropGame: Game? {
        if selection == .library, let game = game(selectedGameID) { return game }
        return game(bannerGameID) ?? featuredGames.first
    }

    /// The games the library's banner shows: the one playing, then the most recently played, then the newest.
    var featuredGames: [Game] {
        let games = games.filter { !$0.isApp && (GameStore.store(for: $0) == nil || StoreLibraryScanner.startsAGame($0)) }
        let running = games.filter { state(of: $0.id).isRunning }
        let played = games.filter { $0.lastPlayed != nil && !state(of: $0.id).isRunning }.sorted { $0.lastPlayed! > $1.lastPlayed! }
        let rest = games.filter { $0.lastPlayed == nil && !state(of: $0.id).isRunning }.reversed()
        return Array((running + played + rest).prefix(5))
    }
}

// MARK: - Tab bar

/// A capsule of glass in the middle of the top edge: Games, Setup, Advanced. Status and Add Game float on the right.
struct FloatingTabBar: View {
    @EnvironmentObject var model: AppModel
    @Namespace private var tabs
    private let items: [SidebarItem] = [.library, .setup, .advanced]

    @State private var tabsWidth: CGFloat = 0

    var body: some View {
        GeometryReader { bar in
        ZStack {
            GlassGroup(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(Array(items.enumerated()), id: \.element) { index, item in tab(item, index: index) }
                }
                .animation(.smooth(duration: 0.3), value: model.selection)
                .padding(4)
                .liquidGlass(Capsule(), tint: .black.opacity(0.18))
                .background(GeometryReader { tabs in Color.clear.preference(key: TabsWidthKey.self, value: tabs.size.width) })
            }
            // The buttons on the right keep to the space beside the centred tabs: a long update label used to slide
            // under Advanced. The update pill shortens its label when the whole one doesn't fit.
            GlassGroup(spacing: 10) {
                HStack(spacing: 10) {
                    // Only the update pill gives way; the others keep their size (Ready wrapped to two lines).
                    GlassUpdatePill()
                    MessagesButton().fixedSize()
                    GlassEnginePill().fixedSize()
                    GlassAddButton().fixedSize()
                }
            }
            .frame(maxWidth: max(0, bar.size.width / 2 - tabsWidth / 2 - 12 - 18), alignment: .trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 18)
        }
        .frame(width: bar.size.width, height: bar.size.height)
        }
        .onPreferenceChange(TabsWidthKey.self) { tabsWidth = $0 }
        .frame(height: WindowChrome.barHeight + 10)
        .padding(.top, 4)
    }

    private func tab(_ item: SidebarItem, index: Int) -> some View {
        let selected = (model.selection ?? .library) == item
        return Button {
            // Only the tab capsule animates. Fading whole pages in and out was the slow part of switching.
            if item == .library, model.selection == .library { model.selectedGameID = nil }
            model.selection = item
        } label: {
            HStack(spacing: 6) {
                Text(item.title).font(.system(size: 13, weight: selected ? .semibold : .medium))
                if item == .setup, model.setupStepsLeft > 0 {
                    Text("\(model.setupStepsLeft)").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.onFill)
                        .frame(minWidth: 16, minHeight: 16).background(Circle().fill(Theme.warning))
                }
            }
            .foregroundStyle(selected ? Theme.onFill : Color.white.opacity(0.85))
            .padding(.horizontal, 18).frame(height: 32)
            .background {
                if selected { Capsule().fill(Color.white.opacity(0.92)).matchedGeometryEffect(id: "tab", in: tabs) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.flat)
        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
    }
}

private struct TabsWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct GlassEnginePill: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let ready = model.setupStepsLeft == 0
        // This Alloy is newer than the engine installed: said here for as long as that is so.
        let behind = ready && model.engineDownloadUpdate != nil
        // Nothing until the first engine scan has finished, rather than "Engine needed" for a moment at every start.
        if model.runtimesScanned || model.runningSetup {
        Button { if ready { model.selection = .setup } else { model.offerSetupInPlace() } } label: {
            HStack(spacing: 7) {
                if model.runningSetup || model.engineProgress != nil { ProgressView().controlSize(.mini) }
                else if behind { GlyphView(glyph: .alert, size: 12).foregroundStyle(.white) }
                else { Circle().fill(ready ? Theme.success : Theme.warning).frame(width: 7, height: 7) }
                Text(model.runningSetup || model.engineProgress != nil ? "Installing…" : behind ? "Update Engine" : ready ? "Ready" : !model.rosettaInstalled ? "Rosetta needed" : "Engine needed")
                    .font(.system(size: 12, weight: behind ? .semibold : .medium))
            }
        }
        .buttonStyle(GlassCapsule(tint: behind && model.engineProgress == nil && !model.runningSetup ? Theme.urgent.opacity(0.75) : nil, height: 32))
        .help(behind ? "Alloy was updated, but its game engine wasn't. Install the new engine: until then games miss this update's fixes."
                     : ready ? "The game engine is installed" : "Click to install what games need")
        }
    }
}

private struct GlassUpdatePill: View {
    @ObservedObject private var updater = Updater.shared
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        if let release = updater.available {
            let ready = updater.state == .ready(release)
            let full = ready ? "Restart to Update" : "Update to \(release.version)"
            ViewThatFits(in: .horizontal) {
                pill(full)
                if ready { pill("Update Ready") }
                pill("Update")
            }
            .help(full)
        }
    }

    private func pill(_ title: String) -> some View {
        Button(title) { openWindow(id: "updates") }
            .buttonStyle(GlassCapsule(prominent: true, height: 32))
            .fixedSize()
    }
}

private struct GlassAddButton: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button { popUpMenu(AddGameMenu.choices(model)) } label: { GlyphView(glyph: .add, size: 14, weight: 2) }
            .buttonStyle(GlassCircle(size: 32))
            .help("Add a game or app")
            .keyboardShortcut("n", modifiers: .command)
    }
}

// MARK: - Library banner

/// The library's top: the featured games, one at a time, across the whole window, with a serif title, a line about
/// the game and glass buttons, and dots to move between them. It changes by itself every few seconds.
struct HeroCarousel: View {
    @Environment(\.windowHeight) private var windowHeight
    @EnvironmentObject var model: AppModel
    let games: [Game]
    @State private var index = 0
    @State private var hovering = false
    private let timer = Timer.publish(every: 9, on: .main, in: .common).autoconnect()

    var body: some View {
        let shown = games.isEmpty ? nil : games[min(index, games.count - 1)]
        ZStack(alignment: .bottom) {
            if let game = shown {
                HeroSlide(game: game, part: .picture).id(game.id).transition(.opacity)
                    .onAppear { model.bannerGameID = game.id }
                // The words and logo change at once while the picture fades: fading both drew one game's logo
                // through the other's for most of a second.
                HeroSlide(game: game, part: .words).id("words-\(game.id)").transition(.identity)
            }
            if games.count > 1 {
                HStack(spacing: 7) {
                    ForEach(games.indices, id: \.self) { i in
                        Button { withAnimation(.smooth(duration: 0.5)) { index = i } } label: {
                            Capsule().fill(Color.white.opacity(i == index ? 0.95 : 0.35))
                                .frame(width: i == index ? 18 : 7, height: 7)
                        }
                        .buttonStyle(.flat)
                        .help(games[i].name)
                    }
                }
                .padding(.horizontal, 10).frame(height: 22)
                .liquidGlass(Capsule())
                .padding(.bottom, 22)
            }
        }
        .frame(height: min(max(windowHeight * 0.62, 400), 720))
        .clipped()
        .steadyHover($hovering)
        .onReceive(timer) { _ in
            // Still while a game runs or Alloy is in the background, so it takes nothing from the game.
            // The pointer only holds the banner while the library is on screen: clicking a tab leaves it over
            // the banner, and the other pages' backgrounds follow the banner, so it must keep moving behind them.
            let onScreen = model.selection == .library && model.selectedGameID == nil
            guard !(hovering && onScreen), games.count > 1, NSApplication.shared.isActive, !model.states.values.contains(where: \.isRunning) else { return }
            withAnimation(.smooth(duration: 0.8)) { index = (index + 1) % games.count }
        }
        .onChange(of: games.map(\.id)) { _, ids in if index >= ids.count { index = 0 } }
        // Told straight away rather than when the slide appears, which doesn't happen while another page is showing.
        .onChange(of: index) { _, i in if !games.isEmpty { model.bannerGameID = games[min(i, games.count - 1)].id } }
    }
}

private struct HeroSlide: View {
    enum Part { case picture, words }
    @EnvironmentObject var model: AppModel
    let game: Game
    let part: Part

    var body: some View {
        let images = model.cover(for: game)
        let running = model.state(of: game.id).isRunning
        // A store or an app (shown when the library has no games yet) is opened, not played.
        let opened = isStoreOrApp
        ZStack(alignment: .bottomLeading) {
            if part == .picture { FadingBanner(images: images, name: game.name) } else { Color.clear }
            if part == .words {
            VStack(alignment: .leading, spacing: 12) {
                Text(opened ? (running ? "OPEN NOW" : game.lastPlayed == nil ? "READY TO OPEN" : "RECENTLY OPENED")
                     : running ? "PLAYING NOW" : game.lastPlayed == nil ? "READY TO PLAY" : "CONTINUE PLAYING")
                    .font(.system(size: 12, weight: .semibold)).tracking(1.6).foregroundStyle(.white.opacity(0.75))
                if let art = CoverImages.logo(images.logo) {
                    // The frame is the logo's own shape, so its left edge is the text's left edge (a frame wider
                    // than a logo that is limited by its height centred the logo inside it), and the logo sits
                    // left by its frayed edge so its solid part meets the text's edge.
                    let shape = art.shape
                    Image(nsImage: art.image).resizable().aspectRatio(shape, contentMode: .fit)
                        .containerRelativeFrame(.horizontal) { width, _ in min(width * 0.32, 460, 140 * shape) }
                        .visualEffect { content, proxy in content.offset(x: -art.leadingInset * proxy.size.width) }
                        .shadow(color: .black.opacity(0.5), radius: 14)
                        .accessibilityLabel(game.name)
                } else {
                    Text(game.name).font(.display(64)).lineLimit(2).minimumScaleFactor(0.5)
                        .shadow(color: .black.opacity(0.4), radius: 12)
                }
                Text(metadata).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                GlassGroup(spacing: 10) {
                    HStack(spacing: 10) {
                        if running, model.offersShow(game) {
                            Button { model.show(game) } label: { Label { Text("Show") } icon: { GlyphView(glyph: .play, size: 11) } }
                                .buttonStyle(GlassCapsule(prominent: true))
                            Button { model.stop(game) } label: { Label { Text("Stop") } icon: { GlyphView(glyph: .stop, size: 11) } }
                                .buttonStyle(GlassCapsule(tint: Theme.danger.opacity(0.55)))
                        } else if running {
                            Button { model.stop(game) } label: { Label { Text("Stop") } icon: { GlyphView(glyph: .stop, size: 11) } }
                                .buttonStyle(GlassCapsule(tint: Theme.danger.opacity(0.55)))
                        } else {
                            Button { model.requestLaunch(game) } label: {
                                Label { Text(model.preparing.contains(game.id) ? (model.steamUpdate(for: game)?.buttonLabel ?? "Getting Ready…") : opened ? "Open" : "Play") } icon: { GlyphView(glyph: .play, size: 11) }
                            }
                            .buttonStyle(GlassCapsule(prominent: true))
                            .disabled(model.preparing.contains(game.id))
                        }
                        Button(opened ? (game.isApp ? "App Page" : "Store Page") : "Game Page") { withAnimation(.smooth) { model.selectedGameID = game.id } }
                            .buttonStyle(GlassCapsule())
                        if model.offersRayTracing(game) { RayTracingTag() }
                    }
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 44).padding(.bottom, 64)
            .frame(maxWidth: 1320, alignment: .leading)
            .frame(maxWidth: .infinity)
            }
        }
    }

    var isStoreOrApp: Bool {
        game.isApp || game.isCustomStore || (GameStore.store(for: game) != nil && !StoreLibraryScanner.startsAGame(game))
    }

    var metadata: String {
        var parts: [String] = []
        if isStoreOrApp {
            // A store's own line: when it was opened and that games come through it; no graphics settings (they are
            // a game's), and not "Steam · Steam".
            if let opened = game.lastPlayed { parts.append("Opened \(opened.formatted(.relative(presentation: .named)))") }
            parts.append(game.isApp ? "App" : "Store")
            return parts.joined(separator: "  ·  ")
        }
        if let played = game.lastPlayed { parts.append("Played \(played.formatted(.relative(presentation: .named)))") }
        parts.append(game.graphics.backend.isCompatibilityMode ? "Compatibility mode"
                     : PlayMode.current(of: game.graphics).map { "\($0.displayName) graphics" } ?? "Custom graphics")
        // The graphics engine's name is on the game's page (the last line of Graphics), not here: on the library's
        // banner it was a line of abbreviations most people can't use.
        if let store = GameStore.store(for: game) { parts.append(store.displayName) }
        return parts.joined(separator: "  ·  ")
    }
}

/// A game's wide art: Steam's library banner, its header, or its cover enlarged and blurred.
struct BannerImage: View {
    let images: CoverArt.Images
    let name: String

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image = CoverImages.image(images.hero) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else if let image = CoverImages.blurred(images.portrait) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).opacity(0.85)
                } else {
                    LinearGradient(colors: [TypesetCover.tone(for: name), Theme.canvas], startPoint: .topTrailing, endPoint: .bottomLeading)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
    }
}

/// A game's banner with its shading, melting into the window over its lower half rather than ending in an edge.
/// The window behind shows the same art blurred (`AmbientBackdrop`), so there is no seam.
struct FadingBanner: View {
    let images: CoverArt.Images
    let name: String

    var body: some View {
        ZStack {
            BannerImage(images: images, name: name)
            LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .leading, endPoint: .center)
        }
        .mask {
            LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.45),
                                   .init(color: .black.opacity(0.75), location: 0.65), .init(color: .black.opacity(0.3), location: 0.85),
                                   .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

/// A wide card in a row: the game's banner with its name on glass.
struct LandscapeCard: View {
    @EnvironmentObject var model: AppModel
    let game: Game
    @State private var hovering = false

    var body: some View {
        let images = model.cover(for: game)
        let running = model.state(of: game.id).isRunning
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        Color.clear.aspectRatio(16 / 9, contentMode: .fit).overlay(alignment: .bottomLeading) {
          ZStack(alignment: .bottomLeading) {
            BannerImage(images: images, name: game.name)
            LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .bottom, endPoint: .center)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(game.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(running ? "Playing" : game.lastPlayed.map { $0.formatted(.relative(presentation: .named)) } ?? "Not played yet")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                }
                Spacer(minLength: 0)
                if hovering && !running {
                    Button { model.requestLaunch(game) } label: { GlyphView(glyph: .play, size: 11).foregroundStyle(Theme.onFill) }
                        .buttonStyle(.flat).frame(width: 32, height: 32).background(Circle().fill(Color.white.opacity(0.92)))
                        .transition(.scale.combined(with: .opacity))
                        .help("Play \(game.name)")
                }
            }
            .padding(14)
          }
        }
        .containerRelativeFrame(.horizontal, count: 3, span: 1, spacing: 18)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(hovering ? 0.4 : 0.1), lineWidth: 1))
        .overlay(alignment: .topLeading) {
            if running {
                HStack(spacing: 5) { Circle().fill(Theme.success).frame(width: 6, height: 6); Text("PLAYING") }
                    .font(.system(size: 12, weight: .bold)).tracking(1)
                    .padding(.horizontal, 9).frame(height: 22).liquidGlass(Capsule()).padding(10)
            }
        }
        .shadow(color: .black.opacity(0.3), radius: 10, y: 5)
        .scaleEffect(hovering ? 1.02 : 1)
        .contentShape(shape)
        .steadyHover($hovering)
        .animation(.smooth(duration: 0.2), value: hovering)
    }
}

// MARK: - Floating bars

/// The game that's playing, in a glass bar along the bottom of every page, like a music player's.
struct NowPlayingBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let game = model.games.first(where: { model.state(of: $0.id).isRunning && !$0.isApp && (GameStore.store(for: $0) == nil || StoreLibraryScanner.startsAGame($0)) }) {
            HStack(spacing: 14) {
                CoverArtView(images: model.cover(for: game), name: game.name)
                    .frame(width: 34, height: 46)
                    .clipShape(MacIconShape())
                VStack(alignment: .leading, spacing: 2) {
                    Text(game.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(Theme.success).frame(width: 6, height: 6)
                        Text("Playing · \(game.graphics.backend.displayName(on: model.runtime(for: game)))").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                    }
                }
                .frame(minWidth: 140, alignment: .leading)
                Spacer(minLength: 12)
                GlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        Button { MetricsHUD.toggle() } label: { GlyphView(glyph: .pulse, size: 15) }
                            .buttonStyle(GlassCircle(size: 34)).help("Show or hide metrics (\(MetricsHotKey.display))")
                        Button { model.selection = .library; model.selectedGameID = game.id } label: { GlyphView(glyph: .list, size: 14) }
                            .buttonStyle(GlassCircle(size: 34)).help("Game page")
                        Button { model.stop(game) } label: { GlyphView(glyph: .stop, size: 12) }
                            .buttonStyle(GlassCircle(size: 34)).help("Stop \(game.name)")
                    }
                }
            }
            .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 8)
            .frame(maxWidth: 520)
            .liquidGlass(Capsule(), tint: .black.opacity(0.3))
            .shadow(color: .black.opacity(0.3), radius: 20, y: 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// The first quiet question (`AppModel.nudges`), in glass along the bottom.
struct NudgeBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let nudge = model.nudges.first {
            // The engine this Alloy was made for isn't installed: larger, in orange, marked Important. It can still
            // wait (Later), but it shouldn't read like a passing suggestion.
            let urgent = nudge.isEngineBehind
            HStack(alignment: .center, spacing: urgent ? 16 : 14) {
                GlyphView(glyph: urgent ? .alert : Self.icon(nudge.kind), size: urgent ? 24 : 18)
                    .foregroundStyle(urgent ? Theme.urgent : nudge.kind == .crashing ? Theme.warning : .white)
                    .frame(width: urgent ? 32 : 26)
                VStack(alignment: .leading, spacing: urgent ? 4 : 3) {
                    if urgent {
                        Text("IMPORTANT").font(.system(size: 11, weight: .bold)).tracking(1.2).foregroundStyle(Theme.urgent)
                    }
                    Text(nudge.title).font(.system(size: urgent ? 16 : 13, weight: urgent ? .bold : .semibold))
                    Text(nudge.message).font(.system(size: urgent ? 13 : 12)).foregroundStyle(.white.opacity(urgent ? 0.85 : 0.75))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if nudge.kind != .done {
                    GlassGroup(spacing: 8) {
                        HStack(spacing: 8) {
                            if nudge.kind == .installEngine, !nudge.isRequiredEngine, !nudge.isEngineBehind {
                                // Starts the game on the engine it has.
                                Button("Play Anyway") { withAnimation(.snappy) { model.decline(nudge) } }
                                    .buttonStyle(GlassCapsule(height: 32))
                            } else {
                                Button(urgent ? "Later" : "Not Now") { withAnimation(.snappy) { model.dismiss(nudge) } }
                                    .buttonStyle(GlassCapsule(height: 32))
                            }
                            if nudge.kind == .crashing, let game = model.game(nudge.gameID) {
                                Button("Email Instead") {
                                    withAnimation(.snappy) { model.decline(nudge) }
                                    model.emailDiagnostics(for: game, note: "\(game.name) closed with an error soon after starting, or didn't open, several times in a row.")
                                }
                                .buttonStyle(GlassCapsule(height: 32))
                            }
                            Button(nudge.action) { withAnimation(.snappy) { model.accept(nudge) } }
                                .buttonStyle(GlassCapsule(prominent: true, height: 32))
                        }
                    }
                }
            }
            .padding(.horizontal, urgent ? 20 : 16).padding(.vertical, urgent ? 16 : 12)
            .frame(maxWidth: urgent ? 820 : 760)
            .liquidGlass(RoundedRectangle(cornerRadius: 22, style: .continuous), tint: urgent ? Theme.urgent.opacity(0.22) : .black.opacity(0.5))
            .overlay {
                if urgent {
                    RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.urgent.opacity(0.7), lineWidth: 1.5)
                }
            }
            .shadow(color: .black.opacity(0.3), radius: 20, y: 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(nudge.id)
        }
    }

    static func icon(_ kind: Nudge.Kind) -> Glyph {
        switch kind {
        case .oldEngines: return .box
        case .removeEnvironment, .missingGame: return .trash
        case .crashing, .directX12, .tryD3DMetal, .videoMemory, .alloyEngineFailed, .libraryDamaged: return .alert
        case .useAlloyEngine: return .bolt
        case .installEngine: return .box
        case .done: return .check
        }
    }
}

// MARK: - Solid glass buttons and menus

/// The capsule every button and drop-down menu sits on: a frosted fill with a light top edge, full-strength text and a
/// soft shadow, so it reads clearly over any game's art. `prominent` is a page's main action, in white.
struct SolidGlassCapsule: ViewModifier {
    var prominent = false
    var tint: Color? = nil
    var hovering = false
    var pressed = false
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let lit = hovering && isEnabled
        Group {
            if prominent {
                content.background(Capsule().fill((tint ?? .white).opacity(pressed ? 0.8 : lit ? 1 : 0.94)))
            } else {
                content.solidGlass(Capsule(), tint: tint.map { $0.opacity(lit ? 0.75 : 0.6) } ?? .white.opacity(lit ? 0.2 : 0.14))
            }
        }
        .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(prominent ? 0.7 : 0.32), .white.opacity(0.08)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        .opacity(isEnabled ? 1 : 0.5)
        .contentShape(Capsule())
    }
}

/// Alloy's button: the solid glass capsule. It's the default for every button in the app, so only buttons that are
/// something else (cards, icons, links) set a style of their own.
struct SolidGlassButton: ButtonStyle {
    var prominent = false
    var tint: Color? = nil
    var height: CGFloat = 30

    func makeBody(configuration: Configuration) -> some View {
        SolidGlassButtonBody(configuration: configuration, prominent: prominent,
                             tint: configuration.role == .destructive && tint == nil ? Theme.danger : tint, height: height)
    }
}

private struct SolidGlassButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    let tint: Color?
    let height: CGFloat
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(.system(size: 13, weight: prominent ? .semibold : .medium))
            .foregroundStyle(prominent && tint == nil ? Theme.onFill : Color.white)
            .lineLimit(1)
            .padding(.horizontal, prominent ? 18 : 14).frame(height: height)
            .modifier(SolidGlassCapsule(prominent: prominent, tint: tint, hovering: hovering, pressed: configuration.isPressed))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
            .animation(.smooth(duration: 0.15), value: configuration.isPressed)
    }
}

/// A menu of actions on the solid glass capsule, like the drop-downs.
struct GlassMenu<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @State private var hovering = false

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        Menu(title) { content }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .tint(.primary)
            .foregroundStyle(.primary)
            .font(.system(size: 13, weight: .medium))
            .fixedSize()
            .padding(.leading, 12).padding(.trailing, 8)
            .frame(height: 30)
            .modifier(SolidGlassCapsule(hovering: hovering))
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// Lays its children out in rows, moving a child that doesn't fit to the next row whole, so labels never break.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var rowSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + rowSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + rowSpacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].items.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].items.isEmpty {
                rows.append(Row(items: [index], width: size.width, height: size.height))
            } else {
                rows[rows.count - 1].items.append(index)
                rows[rows.count - 1].width = needed
                rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
            }
        }
        return rows
    }
}
