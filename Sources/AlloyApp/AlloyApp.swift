import AppKit
import SwiftUI
import AlloyCore

@main
struct AlloyApp: App {
    @StateObject private var model = AppModel()

    init() {
        // Lets the SwiftPM-built binary behave as a normal foreground app when run outside a bundle.
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApplication.shared.activate(ignoringOtherApps: true) }
    }

    var body: some Scene {
        WindowGroup("Alloy") {
            RootView()
                .environmentObject(model)
                .buttonStyle(SolidGlassButton())
                .preferredColorScheme(.dark)
                .frame(minWidth: 1000, minHeight: 640)
                // A game's shortcut in Applications (`alloy://play/<game id>`): this window starts the game, no new one.
                .onOpenURL { model.open(link: $0) }
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        }
        .handlesExternalEvents(matching: ["*"])
        // A first window big enough for the library's art and the setup pages; macOS shrinks it on smaller screens.
        .defaultSize(width: 1360, height: 860)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appInfo) { AboutMenuItem(); CheckForUpdatesMenuItem() }
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .help) {
                Button("Alloy Setup Guide") { NSWorkspace.shared.open(Flake.guide) }
                Button("Graphics Guide") { model.sheet = .guide }.disabled(!model.termsAccepted)
                Divider()
                Button("Contact Support…") { NSWorkspace.shared.open(Flake.email(subject: "Alloy support")) }
                Button("Report a Bug…") { NSWorkspace.shared.open(Flake.bugReport) }
                Button("Visit flake.co.in") { NSWorkspace.shared.open(Flake.website) }
                Divider()
                Button("Terms of Use and Privacy") { model.sheet = .terms }.disabled(!model.termsAccepted)
                Button("Open-Source Licences") { model.sheet = .licences }.disabled(!model.termsAccepted)
                Button("Alloy Source Code") { NSWorkspace.shared.open(Flake.sourceCode) }
            }
            CommandMenu("Game") {
                // The system-wide ⌥⌘M does this while a game runs; a menu key equivalent as well would toggle twice.
                Button("Show or Hide Metrics   \(MetricsHotKey.display)") { MetricsHUD.toggle() }
                Divider()
                Button("Add DLL to This Game or App…") { if let game = model.game(model.selectedGameID) { model.chooseDLLs(for: game) } }
                    .disabled(model.selectedGameID == nil)
                // The same as the game page's … menu (GameShortcut).
                if let game = model.game(model.selectedGameID), model.shortcut(for: game) != nil {
                    Button("Remove This Game from Applications") { model.removeShortcut(for: game) }
                } else {
                    Button("Add This Game to Applications") { if let game = model.game(model.selectedGameID) { model.addShortcut(for: game) } }
                        .disabled(model.selectedGameID == nil)
                }
            }
        }

        Window("Software Update", id: "updates") { UpdateView().environmentObject(model).buttonStyle(SolidGlassButton()) }
            .handlesExternalEvents(matching: [])
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
            .defaultPosition(.center)

        Window("About Alloy", id: "about") { AboutAlloyView().background(CenteredOnOpen()) }
            .handlesExternalEvents(matching: [])
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
            .defaultPosition(.center)
    }
}

/// The About Alloy menu item; a view so it can open the About window.
private struct AboutMenuItem: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("About Alloy") { openWindow(id: "about") }
    }
}

/// "Graphite": white on near-black, like the app icon. Colour is kept for status only (ready, warning, problem),
/// so it always means something.
enum Theme {
    /// Off-white: the main highlight and the fill of primary buttons (which then carry `onFill` text).
    static let accent = Color(white: 0.94)
    /// Light grey, for links and secondary highlights.
    static let accentAlt = Color(white: 0.74)
    /// Mid grey, the tint for switches and other system controls (white would hide their knobs).
    static let steel = Color(white: 0.56)
    static let success = Color(red: 0.36, green: 0.85, blue: 0.60)
    static let warning = Color(red: 1.0, green: 0.82, blue: 0.20)
    /// Orange: something the person should do soon, such as installing the engine this Alloy was made for.
    static let urgent = Color(red: 1.0, green: 0.56, blue: 0.20)
    static let danger = Color(red: 1.0, green: 0.30, blue: 0.36)
    /// For symbols and thin strokes.
    static let gradient = LinearGradient(colors: [Color(white: 0.98), Color(white: 0.76)], startPoint: .topLeading, endPoint: .bottomTrailing)
    /// For filled surfaces; text on them uses `onFill`.
    static let fill = LinearGradient(colors: [Color(white: 0.96), Color(white: 0.80)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let onFill = Color(white: 0.08)
    /// The window background, behind panels and the About window.
    static let background = Color(white: 0.09)
    /// The main window's flat near-black canvas.
    static let canvas = Color(white: 0.045)
    /// Content cards: a neutral graphite that stays the same whatever art is behind the window.
    static let card = Color(red: 0.105, green: 0.105, blue: 0.11).opacity(0.94)
    /// Cards and panels on the canvas.
    static let surface = Color.white.opacity(0.035)
    /// One-pixel edges and dividers.
    static let hairline = Color.white.opacity(0.09)
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    /// Pages already opened stay alive, hidden, so switching back to them is instant instead of rebuilt.
    @State private var opened: Set<SidebarItem> = [.library]
    /// Height of the bars along the bottom of the window.
    @State private var bottomBars: CGFloat = 0
    @State private var windowHeight: CGFloat = 800

    var body: some View {
        ZStack(alignment: .top) {
            ForEach(SidebarItem.allCases) { item in
                if opened.contains(item) || (model.selection ?? .library) == item {
                    let shown = (model.selection ?? .library) == item
                    page(item)
                        // No strip kept for macOS's wide scroll bar (with a mouse attached it cut the page's art short
                        // of the window's edge): `SlimScrollBars` puts Alloy's own slim bar back, over the page.
                        .scrollIndicators(.never, axes: .vertical)
                        // The library's banner runs under the tab bar; other pages start below it.
                        .padding(.top, item == .library ? 0 : WindowChrome.barHeight + 14)
                        .opacity(shown ? 1 : 0)
                        .allowsHitTesting(shown)
                        // Hidden pages' buttons and keyboard shortcuts (Return to play) must not fire.
                        .disabled(!shown)
                        .accessibilityHidden(!shown)
                }
            }
            // Darkens the top edge so the floating bar stays readable over content scrolling under it. The Games pages
            // keep their art untouched up to the window's edge.
            if (model.selection ?? .library) != .library {
                LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.25), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: WindowChrome.barHeight + 46)
                    .allowsHitTesting(false)
            }
            FloatingTabBar()
            // A reply from Flake, under the Messages button.
            ReplyFromFlakeCard()
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, WindowChrome.barHeight + 20)
                .padding(.trailing, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { windowHeight = $0 }
        .environment(\.windowHeight, windowHeight)
        // Keeps the shortcut for the Flake page, which has no tab.
        .background { Button("") { model.selection = .flake }.keyboardShortcut("4", modifiers: .command).hidden() }
        // Pages scroll clear of the bars along the bottom, so the bars never cover the end of a page.
        .contentMargins(.bottom, bottomBars, for: .scrollContent)
        .overlay(alignment: .bottom) {
            // One question at a time, above the game that's playing; the rest wait their turn.
            VStack(spacing: 10) {
                BottomQuestion()
                NowPlayingBar()
            }
            .padding(.horizontal, 24).padding(.bottom, 18)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomBars = $0 }
            .animation(.snappy, value: model.nudges.map(\.id))
            .animation(.snappy, value: model.pendingFeedback)
            .animation(.snappy, value: model.feedbackThanked)
            .animation(.snappy, value: model.states.values.contains { $0.isRunning })
        }
        .ignoresSafeArea(edges: .top)
        .background(AmbientBackdrop())
        .background(WindowChrome())
        .disabled(model.sheet?.isWizard == true || (model.showingTestersThanks && model.sheet == nil))
        .overlay { if case .wizard(let page) = model.sheet { WizardOverlay(page: page) } }
        // After the wizard, when the terms changed with the same update: one at a time.
        .overlay { if model.showingTestersThanks, model.sheet == nil { TestersThanksOverlay() } }
        .tint(Theme.steel)
        .onChange(of: model.selection) { _, item in
            if item == .library { model.selectedGameID = nil }
            if let item { opened.insert(item) }
            if ProcessInfo.processInfo.environment["ALLOY_CLICK_LOG"] != nil {
                FileHandle.standardError.write(Data("selected \(item?.rawValue ?? "-") at \(CFAbsoluteTimeGetCurrent())\n".utf8))
            }
        }
        .sheet(item: $model.pendingLaunch) { LaunchConfirmationSheet(pending: $0) }
        .sheet(isPresented: $model.addingCustomStore) { CustomStoreSheet() }
        .sheet(item: $model.pendingRemoval) { RemoveGameSheet(game: $0) }
        .sheet(item: Binding(get: { model.pendingAdd.map(IdentifiedURL.init) }, set: { model.pendingAdd = $0?.url })) {
            AddGameSheet(initial: $0.url, isApp: model.addingApp)
        }
        .sheet(item: Binding(get: { model.pendingSetup.map(IdentifiedURL.init) }, set: { model.pendingSetup = $0?.url })) {
            InstallGameSheet(initial: $0.url)
        }
        .sheet(item: Binding(get: { model.sheet?.isWizard == true ? nil : model.sheet }, set: { model.sheet = $0 })) { sheet in
            switch sheet {
            case .terms: TermsSheet()
            case .guide: GraphicsGuideSheet()
            case .licences: LicencesSheet()
            case .wizard: EmptyView()
            case .storeGame: StoreGameSheet()
            case .advancedDiagnostics:
                // Back to the conversation it was opened from, whichever way it is answered.
                AdvancedDiagnosticsQuestion(takesEffect: "It takes effect at once. You can turn it off under Advanced, then Settings, at any time.",
                                            keepOff: { model.sheet = nil; model.showingMessages = true },
                                            turnOn: { model.set(.advancedDiagnostics, to: true); model.sheet = nil; model.showingMessages = true })
            }
        }
        .alert(item: $model.alert) { Alert(title: Text($0.title), message: Text($0.message)) }
        .modifier(EpicPreviewQuestion(model: model))
        .modifier(EngineChangeQuestion(model: model))
        .alert("Install what games need?", isPresented: $model.offeringSetup) {
            Button(model.setupNeedsRosetta ? "Agree and Install" : "Install") { model.installEverything() }
            if model.setupNeedsRosetta { Button("Read Apple's Licence") { NSWorkspace.shared.open(Rosetta.licenceURL) } }
            Button("Not Now", role: .cancel) {}
        } message: { Text(model.setupOfferMessage) }
        .task { SmoothWheel.start(); SlimScrollBars.start() }
        .task { await SnapshotMode.runIfRequested(model: model) }
        .task { await Updater.shared.keepChecking(model: model) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.checkMissingGames()
        }
    }
}

extension RootView {
    @ViewBuilder func page(_ item: SidebarItem) -> some View {
        switch item {
        case .library: LibraryView()
        case .setup: SetupView().centeredColumn()
        case .advanced: AdvancedView()
        case .flake: FlakeView().centeredColumn()
        }
    }
}

/// The setup wizard as a panel over the dimmed window rather than a sheet: macOS refuses to quit an app while a sheet
/// is open, and the wizard opens by itself at every launch until the terms are accepted, so as a sheet its Quit
/// button, ⌘Q, logging out and shutting down would all be refused.
private struct WizardOverlay: View {
    let page: WizardPage

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        ZStack {
            // Plain graphite, like Setup and Advanced.
            ZStack {
                Theme.canvas
                GraphiteBackdrop()
            }
            .ignoresSafeArea()
            GeometryReader { geo in
                SetupWizardPanel(start: page, room: geo.size)
                    .background(Color(red: 0.085, green: 0.085, blue: 0.09).opacity(0.97), in: shape)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.04)],
                                                               startPoint: .top, endPoint: .bottom)))
                    .shadow(color: .black.opacity(0.55), radius: 40, y: 16)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .id(page)
            }
        }
        .onAppear { MainWindow.enlargeForReading() }
    }
}

/// Alloy's main window, for the pages that are long reads.
@MainActor
enum MainWindow {
    /// The terms and the thank-you after an update open in a window most of the screen's size: a window left at its
    /// smallest made them a cramped read. Only ever grows the window, never in full screen, and without animation.
    static func enlargeForReading() {
        DispatchQueue.main.async {
            let windows = NSApplication.shared.windows.filter { $0.isVisible && $0.sheetParent == nil && $0.canBecomeMain }
            guard let window = windows.first(where: { $0.title == "Alloy" }) ?? windows.first,
                  !window.styleMask.contains(.fullScreen),
                  let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
            let width = max(window.frame.width, min(visible.width * 0.9, 1480))
            let height = max(window.frame.height, min(visible.height * 0.92, 980))
            guard width > window.frame.width + 1 || height > window.frame.height + 1 else { return }
            window.setFrame(CGRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height),
                            display: true, animate: false)
        }
    }
}

/// Development aid: `ALLOY_SNAPSHOT_DIR=/path` captures each page of Alloy's window to PNG and quits.
/// Uses `screencapture` so system-drawn glass and materials appear as on screen; without Screen Recording
/// permission it falls back to rendering the view hierarchy, which leaves glass surfaces blank.
@MainActor
enum SnapshotMode {
    static func runIfRequested(model: AppModel) async {
        // Debug builds only: the release app has no screenshot or timing mode in it, so it can never ask for
        // Screen Recording access.
        #if DEBUG
        if ProcessInfo.processInfo.environment["ALLOY_TIMING"] != nil { await timeTabs(model: model); return }
        if ProcessInfo.processInfo.environment["ALLOY_SCROLL_TIMING"] != nil { await timeScrolling(model: model); return }
        if ProcessInfo.processInfo.environment["ALLOY_BANNER_CHECK"] != nil { await checkBannerBackdrop(model: model); return }
        if ProcessInfo.processInfo.environment["ALLOY_FULLSCREEN_CHECK"] != nil { await checkFullScreen(); return }
        // Development aid: `ALLOY_SHOW_RT_OVERLAY=1` plays the ray tracing overlay shortly after Alloy opens.
        if ProcessInfo.processInfo.environment["ALLOY_SHOW_RT_OVERLAY"] != nil { RayTracingOverlay.shared.show(after: 1.5, for: 6) }
        // `ALLOY_RENDER_DIR=/path` draws pages straight to PNG with ImageRenderer: no screen capture, so no permission
        // is needed. Liquid Glass doesn't render this way; the solid glass of cards, buttons and menus does.
        if let dir = ProcessInfo.processInfo.environment["ALLOY_RENDER_DIR"] {
            try? await Task.sleep(for: .seconds(2))
            // ImageRenderer can't draw scroll views, forms or system menus, so this is a sheet of the parts themselves.
            let sheet = VStack(alignment: .leading, spacing: 22) {
                Text("GAME ENGINES").font(.callout.bold()).foregroundStyle(.secondary)
                ForEach(model.runtimes) { RuntimeRow(runtime: $0); Divider() }
                Text("STEAM UPDATING ITSELF").font(.callout.bold()).foregroundStyle(.secondary)
                SteamUpdateNotice(update: .downloading(doneKB: 111_584, totalKB: 231_900))
                SteamUpdateNotice(update: .installing)
                SteamUpdateNotice(update: .offline)
                HStack(spacing: 12) {
                    Button {} label: { Label { Text(SteamSelfUpdate.downloading(doneKB: 111_584, totalKB: 231_900).buttonLabel) } icon: { GlyphView(glyph: .wait, size: 12) } }
                        .buttonStyle(PrimaryCapsule()).disabled(true)
                    Button {} label: { Label { Text(SteamSelfUpdate.installing.buttonLabel) } icon: { GlyphView(glyph: .wait, size: 12) } }
                        .buttonStyle(PrimaryCapsule()).disabled(true)
                }
                Text("BUTTONS").font(.callout.bold()).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button("Install") {}.primaryAction()
                    Button("Reveal") {}.secondaryAction()
                    Button("Choose…") {}
                    Button("Delete", role: .destructive) {}
                    Button("Disabled") {}.disabled(true)
                    Button("Not Now") {}.buttonStyle(SolidGlassButton(prominent: true))
                }
            }
            .padding(28).frame(width: 1000, alignment: .leading)
            let pages: [(String, AnyView, CGFloat?)] = [("parts", AnyView(sheet), nil)]
            for (name, page, height) in pages {
                let content = page.environmentObject(model).buttonStyle(SolidGlassButton())
                    .frame(width: 1000, height: height, alignment: .top)
                    .background(LinearGradient(colors: [Color(red: 0.3, green: 0.3, blue: 0.12), Color(white: 0.12)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing))
                    .environment(\.colorScheme, .dark)
                let renderer = ImageRenderer(content: content)
                renderer.scale = 2
                if let image = renderer.nsImage, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
                }
            }
            NSApplication.shared.terminate(nil)
            return
        }
        // ALLOY_SNAPSHOT_ADD=/path/to/game.exe opens the Add Game window on that program, for checking what it suggests.
        if let add = ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_ADD"], !add.isEmpty {
            try? await Task.sleep(for: .seconds(2))
            model.selection = .library
            model.pendingAdd = URL(fileURLWithPath: add)
            return
        }
        guard let dir = ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_DIR"] else { return }
        try? await Task.sleep(for: .seconds(2))
        var pages: [(String, () -> Void)] = SidebarItem.allCases.map { item in (item.rawValue, { model.selection = item }) }
        pages += AdvancedTab.allCases.map { tab in ("advanced-\(tab.rawValue)", { model.showAdvanced(tab) }) }
        pages += WizardPage.allCases.map { page in ("wizard-\(page.title.lowercased())", { model.sheet = .wizard(page) }) }
        pages.append(("guide", { model.sheet = .guide }))
        pages.append(("terms", { model.sheet = .terms }))
        pages.append(("licences", { model.sheet = .licences }))
        pages.append(("store-game", { model.sheet = .storeGame }))
        pages.append(("custom-store", { model.selection = .library; model.addingCustomStore = true }))
        pages.append(("stores-shelf", {
            // The shelf on its own, as the library's scroll position can't be set reliably from here.
            let renderer = ImageRenderer(content: StoresShelf().environmentObject(model)
                .padding(24).frame(width: 1000).background(Color(white: 0.08)).environment(\.colorScheme, .dark))
            renderer.scale = 2
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("stores-shelf-alone.png"))
            }
        }))
        // ALLOY_SNAPSHOT_PACKAGE=/path/to/app.msix (or a comma-separated list) shows the install sheet reading it.
        for (i, path) in (ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_PACKAGE"] ?? "").split(separator: ",").enumerated() {
            pages.append(("install-package-\(i)", { model.selection = .library; model.pendingSetup = URL(fileURLWithPath: String(path)) }))
        }
        let example = PendingFeedback(gameID: UUID(), gameName: "Example Game", setup: "")
        let home = { model.selection = .library; model.selectedGameID = nil }
        pages.append(("feedback", { home(); model.pendingFeedback = example }))
        pages.append(("feedback-review", { home(); var review = example; review.opensReview = true; model.pendingFeedback = review }))
        // Two questions at once: only one shows along the bottom, the other waits under Messages.
        let nudge = Nudge(id: "example", kind: .oldEngines, title: "Delete the older game engine?",
                          message: "Build 10 of the game engine is installed, so the older build isn't needed (1.2 GB).",
                          action: "Delete Old", engineIDs: ["example"])
        pages.append(("feedback-and-nudge", { home(); model.nudges = [nudge]; model.pendingFeedback = example }))
        pages.append(("messages", {
            home(); model.nudges = []
            model.messages = [nudge]
            model.waitingQuestions = [PendingFeedback(gameID: UUID(), gameName: "Example Game", setup: "")]
            model.showingMessages = true
        }))
        // Conversations with Flake: the list, a talk, Flake's boxes and a new message. Made-up conversations, never saved.
        let chatGames = model.gamesForCards
        let now = Date()
        let stamp: (TimeInterval) -> String = { ISO8601DateFormatter().string(from: now.addingTimeInterval(-$0)) }
        var talk = SupportThread(id: 9001, key: "example", game: chatGames.first?.name ?? "Example Game", gameID: chatGames.first?.id,
                                 sentAt: now.addingTimeInterval(-7200))
        talk.messages = [
            SupportMessage(id: 1, from: "flake", body: "Thanks for the report. You sent it from Alloy 3.0.2, and the newest is 3.1. We get many reports and fix a lot with each release, so this may already be fixed. Please update Alloy and try again.",
                           createdAt: stamp(7000), card: SupportCard(type: .update, version: "9.9.9"), auto: true),
            SupportMessage(id: 2, from: "player", body: "Updated, it still stutters in the first area.", createdAt: stamp(3600)),
            SupportMessage(id: 3, from: "flake", body: "Thanks. Could you send me its diagnostics after a run? That shows me what the engine was doing.",
                           createdAt: stamp(1800), card: SupportCard(type: .diagnostics)),
            SupportMessage(id: 4, from: "player", body: "Sent diagnostics for \(talk.game).", createdAt: stamp(1700),
                           card: SupportCard(type: .report, report: 512)),
        ]
        var boxes = SupportThread(id: 9002, key: "example", game: chatGames.dropFirst().first?.name ?? talk.game,
                                  gameID: chatGames.dropFirst().first?.id ?? talk.gameID, sentAt: now.addingTimeInterval(-900), kind: .chat)
        boxes.messages = [
            SupportMessage(id: 1, from: "player", body: "How do I turn on advanced diagnostics? And the game is slow for me.", createdAt: stamp(900)),
            SupportMessage(id: 2, from: "flake", body: "It's this switch. It is off unless you turn it on.", createdAt: stamp(600),
                           card: SupportCard(type: .setting, setting: AppSwitch.advancedDiagnostics.rawValue)),
            SupportMessage(id: 3, from: "flake", body: "For the speed, try it on D3DMetal.", createdAt: stamp(500),
                           card: SupportCard(type: .engine, backend: GraphicsBackendKind.d3dMetal.rawValue)),
            SupportMessage(id: 4, from: "flake", body: "And these settings should help. I'd like to see the next run.", createdAt: stamp(400),
                           card: SupportCard(type: .settings, changes: ["dlss": .bool(true), "frameRateCap": .number(60), "arguments": .text("-dx11")], sendAfter: true)),
        ]
        var quiet = SupportThread(id: 9003, key: "example", game: "", gameID: nil, sentAt: now.addingTimeInterval(-90_000), kind: .chat)
        quiet.messages = [SupportMessage(id: 1, from: "player", body: "Will there be controller settings in Alloy?", createdAt: stamp(90_000)),
                          SupportMessage(id: 2, from: "flake", body: "Yes, they're planned. Thanks for asking!", createdAt: stamp(86_000))]
        quiet.seenThrough = 2
        let chats = { (open: String?) in
            home(); model.nudges = []; model.messages = []; model.waitingQuestions = []
            model.supportThreads = [talk, boxes, quiet]
            model.openThread = open
            model.showingMessages = true
        }
        pages.append(("chat-list", { chats(nil) }))
        pages.append(("chat-talk", { chats(talk.ref) }))
        pages.append(("chat-boxes", { chats(boxes.ref) }))
        pages.append(("chat-new", { chats(ChatView.new) }))
        // The Messages badge for several counts, each on its own, for measuring that the number is centred.
        pages.append(("badges", {
            for n in [1, 2, 3, 4, 7, 9, 12] {
                let renderer = ImageRenderer(content: MessagesBadge(count: n).padding(4).background(Color.black))
                renderer.scale = 8
                if let image = renderer.nsImage, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("badge-\(n).png"))
                }
            }
        }))
        // The offers about Alloy Engine and D3DMetal, and the terms page someone updating from older terms sees.
        pages.append(("nudge-alloy-failed", { home(); model.nudges = [Nudge(id: "example-failed", kind: .alloyEngineFailed,
            title: "Install D3DMetal for Example Game?",
            message: "Example Game didn't start or crashed 2 times on Alloy Engine. Apple's D3DMetal may run it. It comes with Apple's free Game Porting Toolkit, which you download from Apple; Alloy then adds D3DMetal and switches the game for you. You can switch back on the game's page.",
            action: "Install D3DMetal…")] }))
        pages.append(("nudge-alloy-engine", { home(); model.nudges = [Nudge(id: "example-engine", kind: .useAlloyEngine,
            title: "A faster engine is available for Example Game",
            message: "Example Game runs on D3DMetal. Alloy Engine, Alloy's own engine, runs DirectX 10 and 11 games faster. You can switch back on the game's page.",
            action: "Switch to Alloy Engine")] }))
        pages.append(("nudge-engine-behind", { home(); model.nudges = [Nudge(id: "engineBehind:example", kind: .installEngine,
            title: AppModel.engineBehindTitle,
            message: AppModel.engineBehindMessage(engineName: "Alloy Game Engine DirectX 1–12 3.1", installed: "game engine 3.0.1", megabytes: "244 MB"),
            action: AppModel.engineBehindAction)] }))
        pages.append(("terms-changed", { model.nudges = []; model.settings.acceptedTermsVersion = Terms.version - 1; model.sheet = .wizard(.terms) }))
        // ALLOY_SNAPSHOT_GAME picks which game's page is captured; otherwise the first in the library.
        let pick = ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_GAME"]
        if let game = model.games.first(where: { $0.name == pick }) ?? model.games.first {
            // Opening a game must follow the switch to Library, which clears the open game.
            pages.append(("game", { model.selectedGameID = game.id }))
            pages.append(("diagnostics-game", { model.selectedGameID = game.id; model.showAdvanced(.diagnostics) }))
            pages.append(("nudge-bad-run", {
                // The real offer after "No", with a pretend Messages count to show the badge.
                home(); model.nudges = []
                model.offerD3DMetalAfterBadRun(game, directX12: false, review: nil, reportSent: false)
                model.messages = model.nudges.isEmpty ? [] : [model.nudges[0]]
            }))
            pages.append(("game-editor", {
                // The game's settings editor on its own: its top (Save Changes) is mid-page in the window.
                let renderer = ImageRenderer(content: GameEditor(game: game).environmentObject(model)
                    .padding(24).frame(width: 1000).background(Color(white: 0.08)).environment(\.colorScheme, .dark))
                renderer.scale = 2
                if let image = renderer.nsImage, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("game-editor-alone.png"))
                }
            }))
            pages.append(("graphics-alone", {
                // The game page's Graphics card on its own, top to bottom (in the window only part of it shows).
                let renderer = ImageRenderer(content: GraphicsCard(game: game).environmentObject(model)
                    .padding(24).frame(width: 1000).background(Color(white: 0.08)).environment(\.colorScheme, .dark))
                renderer.scale = 2
                if let image = renderer.nsImage, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("graphics-card.png"))
                }
            }))
            pages.append(("remove-game", { model.pendingRemoval = game }))
        }
        // ALLOY_SNAPSHOT_ONLY=game,library captures just those pages.
        if let only = ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_ONLY"]?.split(separator: ",").map(String.init) {
            pages = pages.filter { only.contains($0.0) }
        }
        // ALLOY_SNAPSHOT_WINDOW=1604x1017 sizes the window in points, at the top left of the screen's usable area: for
        // pictures of Alloy on a laptop on the website, where window plus menu bar must have the display's shape.
        if let size = ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_WINDOW"]?.split(separator: "x").compactMap({ Double($0) }),
           size.count == 2,
           let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.sheetParent == nil }),
           let screen = window.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            window.setFrame(CGRect(x: visible.minX, y: visible.maxY - size[1], width: size[0], height: size[1]), display: true)
            try? await Task.sleep(for: .seconds(2))
        }
        for (name, show) in pages {
            if name == "game" { model.sheet = nil; model.selection = .library; try? await Task.sleep(for: .seconds(0.5)) }
            if model.sheet != nil, name != "game" { model.sheet = nil; try? await Task.sleep(for: .seconds(0.6)) }
            if model.pendingFeedback != nil { model.pendingFeedback = nil; try? await Task.sleep(for: .seconds(0.6)) }
            if model.showingMessages { model.showingMessages = false; try? await Task.sleep(for: .seconds(0.5)) }
            if model.addingCustomStore { model.addingCustomStore = false; try? await Task.sleep(for: .seconds(0.6)) }
            if model.pendingSetup != nil { model.pendingSetup = nil; try? await Task.sleep(for: .seconds(0.6)) }
            if model.pendingRemoval != nil { model.pendingRemoval = nil; try? await Task.sleep(for: .seconds(0.6)) }
            // A window with a sheet attached can't be captured on its own, so the page behind is captured first.
            let behind = URL(fileURLWithPath: dir).appendingPathComponent("behind-capture.png")
            if let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.sheetParent == nil }),
               window.attachedSheet == nil { _ = capture(window: window, to: behind) }
            show()
            // The remove window measures the environment first.
            try? await Task.sleep(for: .seconds(name == "remove-game" ? 6 : 1.2))
            // The main window's capture includes an open sheet and the wizard; a sheet window on its own does not capture.
            guard let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.sheetParent == nil }) else { continue }
            let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
            if name == "messages" || name.hasPrefix("chat-"), let popover = NSApplication.shared.windows.first(where: { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }) {
                _ = capture(window: popover, to: URL(fileURLWithPath: dir).appendingPathComponent("\(name)-popover.png"))
            }
            if let sheet = window.attachedSheet, compose(behind: behind, window: window, sheet: sheet, to: url) { continue }
            if capture(window: window, to: url) { continue }
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        // The About window, in its own window.
        let about = NSWindow(contentViewController: NSHostingController(rootView: AboutAlloyView()))
        about.styleMask = [.titled, .closable, .fullSizeContentView]
        about.titlebarAppearsTransparent = true
        about.title = "About Alloy"
        about.titleVisibility = .hidden
        about.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .seconds(2.5))
        _ = capture(window: about, to: URL(fileURLWithPath: dir).appendingPathComponent("about.png"))
        about.close()
        // The menu bar menus, opened one at a time.
        model.pendingFeedback = nil
        model.selection = .library
        // Alloy's window goes to the top left, so it is what shows behind the menus rather than other apps.
        if let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.sheetParent == nil }),
           let visible = (window.screen ?? NSScreen.screens.first)?.visibleFrame {
            window.setFrameTopLeftPoint(NSPoint(x: visible.minX, y: visible.maxY))
            window.makeKeyAndOrderFront(nil)
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        try? await Task.sleep(for: .seconds(1))
        captureMenus(to: URL(fileURLWithPath: dir))
        // macOS won't quit while a sheet is open.
        model.sheet = nil
        try? await Task.sleep(for: .seconds(0.6))
        NSApplication.shared.terminate(nil)
        #endif
    }

    #if DEBUG
    /// Development aid: `ALLOY_TIMING=1` switches between the tabs and prints how long each switch took to draw.
    /// Scrolls the library and a game's page in a window the size of the screen and reports the slowest frames.
    static func timeScrolling(model: AppModel) async {
        try? await Task.sleep(for: .seconds(3))
        model.sheet = nil
        guard let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.sheetParent == nil }),
              let screen = window.screen ?? NSScreen.main else { return }
        // A screen-sized window: Alloy's window no longer goes into full-screen mode.
        let original = window.frame
        window.setFrame(screen.visibleFrame, display: true)
        try? await Task.sleep(for: .seconds(2.5))
        var pages: [(String, () -> Void)] = [("library", { model.selection = .library; model.selectedGameID = nil }),
                                             ("setup", { model.selection = .setup })]
        if let game = model.games.first(where: { $0.name == ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_GAME"] }) ?? model.games.first {
            pages.insert(("game", { model.selection = .library; model.selectedGameID = game.id }), at: 1)
        }
        // The library again at the end, so the first reading isn't skewed by the switch into full screen.
        pages.append(("library-again", { model.selection = .library; model.selectedGameID = nil }))
        // ALLOY_SCROLL_FRONT=1 keeps Alloy the frontmost app, =0 puts it behind, as when another app is in front.
        let front = ProcessInfo.processInfo.environment["ALLOY_SCROLL_FRONT"]
        for (name, show) in pages {
            show()
            if front == "1" { NSApp.activate(ignoringOtherApps: true) } else if front == "0" { NSApp.deactivate() }
            try? await Task.sleep(for: .seconds(1.5))
            func scrollViews(_ view: NSView) -> [NSScrollView] {
                (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
            }
            guard let content = window.contentView,
                  let scroll = scrollViews(content).filter({ !$0.isHidden && $0.window != nil && $0.documentView != nil && $0.frame.height > 300 && $0.alphaValue > 0 })
                    .max(by: { $0.documentView!.frame.height < $1.documentView!.frame.height }) else { continue }
            // Paced like a trackpad scroll (a step every 8 ms for about five seconds), so the GPU load can be read
            // from outside while it runs; the start and end times are printed for that.
            // ALLOY_SCROLL_EVENTS=1 sends scroll-wheel events with the pointer over the page instead, as a person
            // scrolling would (hover effects included), and counts display frames the app missed.
            let idleFrom = Date().timeIntervalSince1970
            try? await Task.sleep(for: .seconds(3))
            FileHandle.standardError.write(Data(String(format: "scroll %@-idle from=%.2f to=%.2f\n", name, idleFrom, Date().timeIntervalSince1970).utf8))
            // ALLOY_SCROLL_EVENTS=wheel sends a mouse wheel's notches instead (line steps with no scroll phases).
            let mode = ProcessInfo.processInfo.environment["ALLOY_SCROLL_EVENTS"]
            let events = mode == "1" || mode == "wheel"
            let wheel = mode == "wheel"
            // ALLOY_SCROLL_HOVER=1 leaves hover effects on during the scroll, to compare.
            let hoverGate = ProcessInfo.processInfo.environment["ALLOY_SCROLL_HOVER"] == nil
            let frames = FrameCounter(view: content, scroll: scroll)
            if events {
                let point = CGPoint(x: window.frame.midX, y: (screen.frame.maxY - window.frame.midY) + 120)
                CGWarpMouseCursorPosition(point)
            }
            // ALLOY_SCROLL_LOGS=1: a running game's output arriving every 0.3 s, as it does while Steam is open.
            let output = ProcessInfo.processInfo.environment["ALLOY_SCROLL_LOGS"] == nil ? nil : Task { @MainActor in
                var n = 0
                while !Task.isCancelled, let id = model.games.first?.id {
                    n += 1; model.debugAppendLog("line \(n)", to: id)
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
            defer { output?.cancel() }
            var times: [Double] = []
            let began = Date().timeIntervalSince1970
            for step in 0..<600 {
                let phase = step % 200
                let y = Double(phase < 100 ? phase : 200 - phase) * 9
                let start = CFAbsoluteTimeGetCurrent()
                if wheel {
                    // ALLOY_SCROLL_JITTER=1: the small pointer movements of a hand resting on a mouse while it scrolls.
                    if ProcessInfo.processInfo.environment["ALLOY_SCROLL_JITTER"] != nil, step % 4 == 2 {
                        let here = NSEvent.mouseLocation
                        let moved = CGPoint(x: here.x + (step % 8 == 2 ? 3 : -3), y: screen.frame.maxY - here.y)
                        CGWarpMouseCursorPosition(moved)
                        if let move = NSEvent.mouseEvent(with: .mouseMoved, location: window.convertPoint(fromScreen: NSEvent.mouseLocation),
                                                         modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
                            NSApp.sendEvent(move)
                        }
                    }
                    // About 40 notches a second, delivered through the window as AppKit would.
                    if step % 3 == 0, let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                                        wheel1: phase < 100 ? -1 : 1, wheel2: 0, wheel3: 0) {
                        cg.location = NSEvent.mouseLocation.flipped(in: screen)
                        if let event = NSEvent(cgEvent: cg) {
                            HoverGate.scrolled()
                            if ProcessInfo.processInfo.environment["ALLOY_SCROLL_RAW_WHEEL"] != nil { window.sendEvent(event) } else { SmoothWheel.deliver(event, to: window) }
                        }
                    }
                } else if events {
                    if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: phase < 100 ? -9 : 9, wheel2: 0, wheel3: 0) {
                        cg.location = NSEvent.mouseLocation.flipped(in: screen)
                        if let event = NSEvent(cgEvent: cg) { HoverGate.scrolled(); scroll.scrollWheel(with: event) }
                    }
                } else {
                    if hoverGate { HoverGate.scrolled() }
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    window.displayIfNeeded()
                    CATransaction.flush()
                }
                times.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
                try? await Task.sleep(for: .milliseconds(8))
            }
            frames.stop()
            let sorted = times.sorted()
            let line = String(format: "scroll %@ from=%.2f to=%.2f median=%.1fms p95=%.1fms max=%.1fms over16=%d missed=%d/%d", name, began, Date().timeIntervalSince1970,
                              sorted[sorted.count / 2], sorted[Int(Double(sorted.count) * 0.95)], sorted.last!, times.filter { $0 > 16.7 }.count,
                              frames.missed, frames.count) + " " + frames.movement + " active=\(NSApp.isActive)\n"
            FileHandle.standardError.write(Data(line.utf8))
        }
        window.setFrame(original, display: false)
        NSApplication.shared.terminate(nil)
    }

    /// Development aid: `ALLOY_BANNER_CHECK=1` leaves the pointer on the library's banner, switches to Setup the way a
    /// click on its tab would, and prints which game's art is behind the window as the banner moves on.
    static func checkBannerBackdrop(model: AppModel) async {
        try? await Task.sleep(for: .seconds(3))
        model.sheet = nil
        NSApp.activate(ignoringOtherApps: true)
        guard let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.sheetParent == nil }),
              let screen = window.screen ?? NSScreen.main else { return }
        CGWarpMouseCursorPosition(CGPoint(x: window.frame.minX + 300, y: screen.frame.maxY - window.frame.maxY + 220))
        try? await Task.sleep(for: .seconds(2))
        model.selection = .setup
        for second in stride(from: 0, through: 40, by: 4) {
            FileHandle.standardError.write(Data("backdrop \(second)s \(model.backdropGame?.name ?? "none")\n".utf8))
            try? await Task.sleep(for: .seconds(4))
        }
        NSApplication.shared.terminate(nil)
    }

    /// Counts display refreshes, and the ones that came late because the main thread was busy.
    @MainActor final class FrameCounter: NSObject {
        private var link: CADisplayLink?
        private var last: CFTimeInterval = 0
        private(set) var count = 0, missed = 0
        /// How far the page moved on each refresh, to tell smooth movement from jumps.
        private(set) var moves: [Double] = []
        private weak var scroll: NSScrollView?
        private var lastY: Double?
        init(view: NSView, scroll: NSScrollView? = nil) {
            self.scroll = scroll
            super.init()
            link = view.displayLink(target: self, selector: #selector(tick(_:)))
            link?.add(to: .main, forMode: .common)
        }
        @objc private func tick(_ link: CADisplayLink) {
            let interval = link.targetTimestamp - link.timestamp
            if last > 0, link.timestamp - last > interval * 1.5 { missed += 1 }
            last = link.timestamp; count += 1
            if let y = scroll?.contentView.bounds.origin.y {
                if let lastY { moves.append(abs(y - lastY)) }
                lastY = y
            }
        }
        /// Refreshes where the page moved, the share of those that jumped more than 12 points, and the largest jump.
        var movement: String {
            let moving = moves.filter { $0 > 0.01 }
            return String(format: "moving=%d jumps=%d biggest=%.0fpt", moving.count, moving.filter { $0 > 12 }.count, moving.max() ?? 0)
        }
        func stop() { link?.invalidate() }
    }

    static func timeTabs(model: AppModel) async {
        try? await Task.sleep(for: .seconds(3))
        model.sheet = nil
        let order: [SidebarItem] = [.setup, .advanced, .flake, .library]
        for round in 0..<4 {
            for item in order {
                let start = CFAbsoluteTimeGetCurrent()
                model.selection = item
                await withCheckedContinuation { done in
                    DispatchQueue.main.async { NSApplication.shared.windows.first?.displayIfNeeded(); DispatchQueue.main.async { done.resume() } }
                }
                let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
                FileHandle.standardError.write(Data("timing round=\(round) tab=\(item.rawValue) ms=\(String(format: "%.1f", ms))\n".utf8))
                try? await Task.sleep(for: .seconds(0.4))
            }
        }
        NSApplication.shared.terminate(nil)
    }

    /// The page captured before the sheet opened, with the sheet's own drawing on top where it sits, its corners
    /// rounded and a shadow under it as macOS draws them.
    private static func compose(behind: URL, window: NSWindow, sheet: NSWindow, to url: URL) -> Bool {
        defer { try? FileManager.default.removeItem(at: behind) }
        guard let base = NSImage(contentsOf: behind)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let view = sheet.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let top = rep.cgImage else { return false }
        let scale = CGFloat(base.width) / window.frame.width
        let frame = CGRect(x: (sheet.frame.minX - window.frame.minX) * scale, y: (sheet.frame.minY - window.frame.minY) * scale,
                           width: sheet.frame.width * scale, height: sheet.frame.height * scale)
        guard let context = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        context.setFillColor(NSColor.black.withAlphaComponent(0.25).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: base.width, height: base.height))
        let shape = CGPath(roundedRect: frame, cornerWidth: 12 * scale, cornerHeight: 12 * scale, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 40 * scale, color: NSColor.black.withAlphaComponent(0.6).cgColor)
        context.addPath(shape); context.setFillColor(NSColor.black.cgColor); context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.addPath(shape); context.clip()
        context.draw(top, in: frame)
        context.restoreGState()
        context.addPath(shape); context.setStrokeColor(NSColor.white.withAlphaComponent(0.12).cgColor)
        context.setLineWidth(1 * scale); context.strokePath()
        guard let image = context.makeImage() else { return false }
        return (try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)) != nil
    }

    /// Opens each menu of the menu bar just below its title, captures the menu bar strip with the open menu as
    /// `menu-<title>.png`, and closes it. The title itself isn't highlighted, as the menu is opened by the app rather
    /// than by a click (which would need Accessibility access).
    private static func captureMenus(to dir: URL) {
        guard let main = NSApplication.shared.mainMenu, let screen = NSScreen.screens.first else { return }
        let barHeight = max(NSStatusBar.system.thickness, screen.frame.maxY - screen.visibleFrame.maxY)
        let font = NSFont.menuBarFont(ofSize: 0)
        // Where each title's text starts, measured on macOS 26: the app's name after the Apple menu, then about
        // 19.5 points between titles. Menus open with their left edge about 12 points left of the title's text.
        var text: CGFloat = 53
        for (index, item) in main.items.enumerated() {
            let title = index == 0 ? (ProcessInfo.processInfo.processName) : item.title
            let attributes: [NSAttributedString.Key: Any] = [.font: index == 0 ? NSFont.boldSystemFont(ofSize: font.pointSize) : font]
            let x = text - 12
            defer { text += (title as NSString).size(withAttributes: attributes).width + 19.5 }
            guard let menu = item.submenu, !item.isHidden else { continue }
            let name = index == 0 ? "app" : title.lowercased().replacingOccurrences(of: " ", with: "-")
            let url = dir.appendingPathComponent("menu-\(name).png")
            let left = x
            let timer = Timer(timeInterval: 0.8, repeats: false) { _ in
                MainActor.assumeIsolated {
                    captureOpenMenu(left: left, barHeight: barHeight, to: url)
                    menu.cancelTracking()
                }
            }
            RunLoop.main.add(timer, forMode: .eventTracking)
            RunLoop.main.add(timer, forMode: .default)
            menu.popUp(positioning: nil, at: NSPoint(x: screen.frame.minX + x, y: screen.visibleFrame.maxY - 6), in: nil)
        }
    }

    /// Captures the area from the top of the screen down to the bottom of this app's open menu.
    private static func captureOpenMenu(left: CGFloat, barHeight: CGFloat, to url: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let menuFrame = windows.lazy
            .filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == menuLevel }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
            .first
        let frame = menuFrame ?? CGRect(x: left, y: barHeight, width: 300, height: 400)
        let region = CGRect(x: max(0, min(frame.minX, left) - 24), y: 0,
                            width: frame.width + 48 + max(0, frame.minX - left), height: frame.maxY + 24)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-R", "\(Int(region.minX)),\(Int(region.minY)),\(Int(region.width)),\(Int(region.height))", url.path]
        guard (try? process.run()) != nil else { return }
        process.waitUntilExit()
    }

    private static func capture(window: NSWindow, to url: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l", String(window.windowNumber), url.path]
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0 && FileManager.default.fileExists(atPath: url.path)
    }
    #endif
}

struct RuntimeStatusBadge: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let ready = model.setupStepsLeft == 0
        HStack(spacing: 8) {
            Circle().fill(ready ? Theme.success : Theme.warning).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(ready ? "Ready to play" : !model.rosettaInstalled ? "Rosetta 2 needed" : "Game engine needed").font(.callout.bold())
                Text(ready ? "Game engine installed" : "Click to install it").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(10)
        .glassCard(cornerRadius: 14, interactive: true)
        .onTapGesture { if ready { model.selection = .setup } else { model.offerSetupInPlace() } }
    }
}

/// Lets an optional URL drive `.sheet(item:)`.
struct IdentifiedURL: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Shown before an executable runs for the first time, or after it changed on disk.
struct LaunchConfirmationSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    let pending: PendingLaunch
    @State private var remember = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label { Text("Run this Windows program?") } icon: { Icon("exclamationmark.shield.fill") }
                .font(.title2.bold()).foregroundStyle(Theme.warning)
            Text("Windows programs run with your user permissions inside the selected environment. Only run software you trust.")
                .foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                row("Program", pending.game.executableURL.lastPathComponent)
                row("Location", LogRedactor.redact(pending.game.executableURL.deletingLastPathComponent().path))
                row("Architecture", "\(pending.info.machine.rawValue), \(pending.info.subsystem.rawValue)")
                row("Runtime", pending.runtime.displayName + (pending.runtime.requiresRosetta ? " (Rosetta 2)" : ""))
                row("Environment", pending.prefix.name)
                row("Graphics", "\(pending.game.graphics.backend.runLabel(on: pending.runtime)) (requested)")
                row("Arguments", pending.game.arguments.isEmpty ? "None" : ArgumentParser.join(pending.game.arguments))
                row("Privileges", "Standard user (never administrator)")
            }
            .font(.callout)
            Toggle("Don’t ask again for this exact file (asks again if it changes)", isOn: $remember)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { model.pendingLaunch = nil; dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Run") {
                    let p = pending
                    model.pendingLaunch = nil
                    dismiss()
                    model.startLaunch(p, remember: remember)
                }
                .keyboardShortcut(.defaultAction)
                .primaryAction(Theme.accent)
            }
        }
        .padding(24)
        .frame(width: 560)
    }

    func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled).lineLimit(2)
        }
    }
}

/// Centres its window on screen each time it opens. SwiftUI's `defaultPosition` applies only the first time; after
/// that the window reopens wherever it was last left.
struct CenteredOnOpen: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.setFrameAutosaveName("")
            window.isRestorable = false
            DispatchQueue.main.async { window.center() }
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}

#if DEBUG
/// Development aid: `ALLOY_FULLSCREEN_CHECK=1` tries every way into full screen and prints what the window did.
@MainActor
private func checkFullScreen() async {
    func say(_ text: String) { FileHandle.standardError.write(Data(("fullscreen-check " + text + "\n").utf8)) }
    try? await Task.sleep(for: .seconds(4))
    guard let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.sheetParent == nil && $0.title == "Alloy" })
            ?? NSApplication.shared.windows.first(where: { $0.isVisible && $0.sheetParent == nil }) else { say("no window"); NSApp.terminate(nil); return }
    let b = window.collectionBehavior
    say("window=\(type(of: window)) title=\(window.title) primary=\(b.contains(.fullScreenPrimary)) none=\(b.contains(.fullScreenNone)) auxiliary=\(b.contains(.fullScreenAuxiliary)) full=\(window.styleMask.contains(.fullScreen))")
    let items = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] } ?? []
    if let item = items.first(where: { $0.action == #selector(NSWindow.toggleFullScreen(_:)) }) {
        let enabled = (window as NSUserInterfaceValidations).validateUserInterfaceItem(item)
        say("menu item '\(item.title)' key=\(item.keyEquivalent) enabled=\(enabled)")
    } else { say("no full-screen menu item") }
    window.toggleFullScreen(nil)
    try? await Task.sleep(for: .seconds(2.5))
    say("after toggleFullScreen full=\(window.styleMask.contains(.fullScreen))")
    if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil); try? await Task.sleep(for: .seconds(2.5)) }
    let before = window.frame
    window.standardWindowButton(.zoomButton)?.performClick(nil)
    try? await Task.sleep(for: .seconds(2.5))
    say("after green button full=\(window.styleMask.contains(.fullScreen)) frame \(before) -> \(window.frame) screen=\(window.screen?.frame ?? .zero) behaviorNow none=\(window.collectionBehavior.contains(.fullScreenNone))")
    if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil); try? await Task.sleep(for: .seconds(2.5)) }
    NSApp.terminate(nil)
}

private extension NSPoint {
    /// A point in AppKit's screen coordinates (origin bottom left) in Core Graphics' (origin top left).
    func flipped(in screen: NSScreen) -> CGPoint { CGPoint(x: x, y: (NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY) - y) }
}
#endif
