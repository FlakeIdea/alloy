import SwiftUI
import AlloyCore

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var draft = AppSettings()
    /// The saved settings the draft was taken from, so a change made elsewhere can be told from an edit made here.
    @State private var base = AppSettings()
    @State private var loaded = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "Settings", subtitle: "Defaults for all games")
                    .padding(.horizontal, -28)
                Text("Alloy works out of the box with these defaults. Each option says what it changes, so you can adjust only what you need.")
                    .font(.callout).foregroundStyle(.secondary)
                Panel("About Alloy") {
                    HStack {
                        Text("Version \(Flake.displayVersion)")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Graphics Guide") { model.sheet = .guide }
                        Button("Terms & Privacy") { model.sheet = .terms }
                        Button("Licences") { model.sheet = .licences }
                    }
                    Text("Alloy is independent and not affiliated with CodeWeavers, Apple, Microsoft, Valve, Epic Games or any game store or publisher. Their names are used only to describe compatibility.")
                        .caption()
                }
                Panel("Game engine") {
                    Form {
                        GlassPicker("Engine for new games", selection: $draft.defaultRuntimeID) {
                            Text("Best for each game (recommended)").tag(String?.none)
                            ForEach(model.runtimes) { Text($0.displayName).tag(String?.some($0.id)) }
                        }
                        Text("The engine runs the Windows game. Left on Best, Alloy picks the engine with the fastest graphics path for each game it adds. Pick an engine and every new game goes on it, with the best graphics path it has. A game's own page can still move it to another engine.")
                            .caption()
                        GlassPicker("Log detail", selection: $draft.logLevel) {
                            ForEach(LogLevel.allCases, id: \.self) { Text($0.displayName).tag($0) }
                        }
                        Text("How much the engine writes to a game's log. Standard is right for almost everyone. Verbose helps find a missing file but slows games down, so switch it back afterwards.")
                            .caption()
                    }
                }
                Panel("Playing") {
                    Toggle("Metrics shortcut (\(MetricsHotKey.display))", isOn: $draft.metricsShortcut)
                    Text("Press \(MetricsHotKey.display) while a game runs to show or hide FPS, frame time, memory and resolution. It works even when the game is in front. Turned off, the metrics overlay isn't loaded.")
                        .caption()
                    Toggle("Show the Alloy Ray Tracing tag when a game with ray tracing starts", isOn: $draft.rayTracingOverlay)
                    Text("For a few seconds after such a game starts, the tag appears in the top left corner over the game. It only shows for DirectX 12 games that use this Mac's ray tracing hardware, and never takes clicks or keys from the game.")
                        .caption()
                    Toggle("Keep the mouse inside full-screen games", isOn: $draft.keepMouseInGame)
                    Text("With a second display connected, the pointer stays on the game’s display while a full-screen game is in front, so it can’t slide off onto the other display in the middle of play. Command-Tab still lets it go. Used from a game’s next start, on Alloy’s game engine; the Game Porting Toolkit’s own engine doesn’t have it.")
                        .caption()
                    Toggle("Keep Steam in the background while you play", isOn: $draft.steamInBackground)
                    Text("While a game runs, Steam in the same environment gets the lowest priority and the Mac's efficiency cores, so it can't take processor time from the game. Steam keeps working, only slower to respond. It gets its normal priority back when you quit the game.")
                        .caption()
                    Toggle("Steam overlay in games (Shift-Tab)", isOn: $draft.steamOverlay)
                    Text("Off by default. Under Wine, Steam's overlay hooks every frame and causes lag spikes, mostly in the first minutes of play. Turn it on only if you need Steam chat, a game's in-game store or Steam's controller settings while playing. With it on, Steam starts your Steam games itself (it adds the overlay only to games it starts), so they run with the settings Steam was opened with. On Alloy's engine the overlay is kept out of DirectX 12 games, because Hogwarts Legacy stayed on a black screen with it: those games run without the overlay. If a game still stays black, turn this off again. Takes effect the next time Steam opens: quit Steam first.")
                        .caption()
                }
                Panel("Game saves") {
                    Toggle("Back up game saves before big changes", isOn: Binding(
                        get: { draft.backsUpSaves }, set: { draft.backupSaves = $0 }))
                    Text(SaveBackups.settingHelp).caption()
                    HStack {
                        Button("Show Backups in Finder") { model.revealSaveBackups() }
                        Spacer()
                    }
                }
                Panel("Game reports") {
                    Toggle("Ask whether a game worked well after you play it", isOn: $draft.askHowGamesRan)
                    Text("When a game closes, Alloy asks once per game (and again after its engine or graphics change). If you answer, the game's name, your answer, Alloy's version, the engine's name and what you write are sent to Flake to find which games need fixing. Flake can answer a No under Messages. Nothing at all is sent if you choose Not Now.")
                        .caption()
                    Toggle("Send diagnostics when a game doesn't run well", isOn: $draft.sendDiagnosticsWhenGamesRunBadly)
                        .disabled(!draft.askHowGamesRan)
                    Text(AppSettings.autoDiagnosticsHelp).caption()
                    Divider()
                    AdvancedDiagnosticsSetting(isOn: $draft.sendAdvancedDiagnostics)
                }
                Panel("Artwork") {
                    Toggle("Find game artwork online", isOn: $draft.findArtworkOnline)
                    Text("For games without a banner or box art on this Mac, Alloy looks the game's name up in Steam's store once and keeps the images. Only the name is sent.")
                        .caption()
                }
                Panel("Usage count") {
                    Toggle("Include my Mac in Alloy's daily user count", isOn: $draft.countActiveUse)
                    Text("Once a day Alloy tells flake.co.in that it was opened, with its version and whether this is its first time today, this week, this month or ever. There's no ID, name or hardware detail, so Flake sees totals only.")
                        .caption()
                }
                Panel("Updates") {
                    HStack {
                        Toggle("Check for new versions of Alloy every day", isOn: $draft.checkForUpdates)
                        Spacer()
                        Button("Check Now") { openWindow(id: "updates"); Task { await Updater.shared.check() } }
                    }
                    Toggle("Install updates automatically", isOn: $draft.installUpdatesAutomatically)
                        .disabled(!draft.checkForUpdates)
                    Text(draft.installUpdatesAutomatically && draft.checkForUpdates
                         ? "The check asks flake.co.in for the latest version number and sends nothing about you or your Mac. A new version downloads in the background, is checked against its published checksum, and is installed when you quit Alloy. Your games, settings and game engine stay as they are."
                         : "The check asks flake.co.in for the latest version number and sends nothing about you or your Mac. Nothing is installed until you click Install.")
                        .caption()
                }
                Panel("Downloads") {
                    Toggle("Install Windows components games need automatically", isOn: $draft.autoInstallComponents)
                    Text("Many games need Microsoft's Visual C++ runtime or .NET. When a game's files show it needs one, Alloy downloads it from Microsoft or WineHQ, checks it and installs it before the game starts. Turn off to install them yourself from the game page.")
                        .caption()
                }
                Panel("Locations") {
                    locationRow("Library file", draft.libraryLocation.path) {
                        if let dir = AppModel.chooseFolder(prompt: "Store Library Here") {
                            draft.libraryLocation = dir.appendingPathComponent("library.json")
                        }
                    }
                    locationRow("Environment storage", model.settings.prefixStorageLocation.path) {
                        if let dir = AppModel.chooseFolder(prompt: "Move Environments Here") { model.planEnvironmentMove(to: dir) }
                    }
                    if let move = model.environmentMove, let copied = move.copied {
                        VStack(alignment: .leading, spacing: 4) {
                            ProgressView(value: Double(min(copied, move.needed)), total: Double(max(move.needed, 1)))
                            Text("Moving environments to \(move.diskName): \(ByteCountFormatter.string(fromByteCount: copied, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: move.needed, countStyle: .file)). Keep the drive connected and don't start games until it's done.")
                                .caption()
                        }
                    }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Game engine")
                            Text(model.engineLocationSummary).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.engineIsMoved {
                            Button("Move Back to This Mac") { model.planEngineMove(to: nil) }.disabled(model.engineMove != nil)
                        }
                        Button("Change…") { model.chooseEngineFolder() }.disabled(model.engineMove != nil)
                    }
                    EngineMoveProgress()
                    locationRow("DXVK-macOS build (optional)", draft.dxvkLocation?.path ?? "Not set") {
                        if let dir = AppModel.chooseFolder(prompt: "Use This DXVK Folder") { draft.dxvkLocation = dir }
                    }
                    Text("Game engine: Alloy's own engine files, about 1 GB; on another drive, that drive must be connected for any game to start. Alloy checks a drive's speed before it moves anything there. Library file: the list of your games; changing it doesn't move the list. Environment storage: where each game's Windows files and saves are kept, along with the games Steam or Epic installed. Choosing another folder, such as one on an external SSD, moves them all there: Alloy copies them, checks the copy, then removes them from here. The drive needs to be APFS or Mac OS Extended, and connected while you play. DXVK is an optional Vulkan graphics path for a few older games; point this at a DXVK-macOS build you downloaded and Alloy adds it to a game when you choose DXVK on its page.")
                        .caption()
                }
                Panel("Custom Wine installs") {
                    ForEach(draft.customRuntimeRoots, id: \.self) { root in
                        HStack {
                            Text(LogRedactor.redact(root.path)).font(.callout)
                            Spacer()
                            Button { draft.customRuntimeRoots.removeAll { $0 == root } } label: { Icon("minus.circle") }
                                .buttonStyle(.flat)
                        }
                    }
                    Button("Add Wine Folder…") {
                        if let dir = AppModel.chooseFolder(prompt: "Add Wine Install") { draft.customRuntimeRoots.append(dir) }
                    }
                    Text("Adds a Wine you installed yourself, such as Apple's Game Porting Toolkit or a Wine build from Homebrew. Its engine then shows up on every game's page. Most people never need this.")
                        .caption()
                }
                Panel("Shader cache") {
                    Text("Games convert their shaders to Metal the first time they meet them, which can cause short hitches early on. Alloy's engine keeps each game's converted shaders so later sessions skip that work; macOS keeps D3DMetal's itself. Nothing to set here. DXVK's cache folder can be set on a game's page.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Panel("Developer mode") {
                    Text("Engine download address (testing only)").font(.callout)
                    TextField("Engine download address (testing only)", text: Binding(
                        get: { draft.componentsURLOverride?.absoluteString ?? "" },
                        set: { draft.componentsURLOverride = $0.isEmpty ? nil : URL(string: $0) }),
                              prompt: Text(Bundle.main.object(forInfoDictionaryKey: "AlloyComponentsURL") as? String ?? "Not set in this build"))
                    Text("Where Alloy looks for new game engines. Leave it empty to use Alloy's own address, shown greyed out. It's only for testing an engine release before it's published, for example http://127.0.0.1:8765/components.json.")
                        .caption()
                }
                HStack {
                    Spacer()
                    Button("Revert") { revert() }.disabled(!hasChanges)
                    Button("Save Settings") { save() }
                        .primaryAction(Theme.accent).disabled(!hasChanges)
                }
            }
            .padding(28)
        }
        // The page is long and its Save button is at the end, so a change made near the top was easy to leave unsaved
        // (a player set Locations and found new environments still in Application Support). While anything is
        // changed, Save and Revert also stay pinned at the top of the page.
        .safeAreaInset(edge: .top, spacing: 0) {
            if hasChanges {
                HStack(spacing: 10) {
                    Icon("exclamationmark.circle").foregroundStyle(.secondary)
                    Text("You have unsaved changes").font(.callout)
                    Spacer()
                    Button("Revert") { revert() }.secondaryAction()
                    Button("Save Settings") { save() }.primaryAction(Theme.accent)
                }
                .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
                .liquidGlass(Capsule())
                // Below the soft edge the Advanced page fades its top 18 points into (AdvancedView's mask).
                .padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: hasChanges)
        .defaultScrollAnchor(GameDetailView.snapshotAdvanced ? .bottom : .top)
        .onAppear {
            if !loaded { draft = model.settings; base = model.settings; loaded = true }
        }
        // The page stays alive once opened. Settings also change elsewhere (Setup's auto-install switch, Keep It and
        // Delete Old for engines, the save-backup answer): fields not edited here follow, edits made here stay.
        .onChange(of: model.settings) { _, live in
            guard loaded else { return }
            draft = draft.following(live, from: base)
            base = live
        }
        .modifier(EngineMoveQuestion())
        .confirmationDialog(model.environmentMove.map { "Move \($0.count == 1 ? "1 environment" : "\($0.count) environments") (\(ByteCountFormatter.string(fromByteCount: $0.needed, countStyle: .file))) to \($0.diskName)?" } ?? "",
                            isPresented: Binding(get: { model.environmentMove != nil && model.environmentMove?.copied == nil },
                                                 set: { if !$0, model.environmentMove?.copied == nil { model.environmentMove = nil } }),
                            titleVisibility: .visible) {
            Button("Move") { model.moveEnvironments() }
            Button("Cancel", role: .cancel) { model.environmentMove = nil }
        } message: {
            Text((model.environmentMove?.warning.map { $0 + "\n\n" } ?? "") + "Each game's Windows files, saves and the games Steam or Epic installed go to “\(LogRedactor.redact(model.environmentMove?.destination.path ?? ""))”. Alloy copies everything, checks it, then removes the originals from here. Quit games and Steam first, and keep the drive connected while you play.")
        }
    }

    /// The draft with everything not edited here brought up to the live settings (also before `onChange` has run).
    private var current: AppSettings { loaded ? draft.following(model.settings, from: base) : draft }

    private var hasChanges: Bool { loaded && current != model.settings }

    private func revert() { draft = model.settings; base = model.settings }

    private func save() {
        var saved = current
        // Moved by "Change…" in Locations, never by this button.
        saved.prefixStorageLocation = model.settings.prefixStorageLocation
        model.settings = saved
        model.saveSettings()
        draft = model.settings
        base = model.settings
    }

    func locationRow(_ title: String, _ path: String, choose: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(LogRedactor.redact(path)).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button("Change…", action: choose)
        }
    }
}

/// "Send advanced diagnostics" in Settings: off unless the person turns it on, and never by accident. Turning it on
/// takes four deliberate steps: the switch, a tick beside "I have read this", the Turn On button (which has no
/// keyboard shortcut and stays disabled until the tick), and Save Settings. Return and Escape both cancel. A view of
/// its own: the page's body was already at the limit of what the compiler checks in one piece.
private struct AdvancedDiagnosticsSetting: View {
    @Binding var isOn: Bool
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(AdvancedDiagnostics.title, isOn: Binding(
                get: { isOn },
                // Switching it on only opens the question; switching it off needs no question.
                set: { if $0 { confirming = true } else { isOn = false } }))
            Text(AdvancedDiagnostics.summary).caption()
            if isOn {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(AdvancedDiagnostics.whatItSends, id: \.self) { Text("• " + $0).caption() }
                    Text(AdvancedDiagnostics.whatItLeavesOut).caption().padding(.top, 2)
                }
            }
        }
        .sheet(isPresented: $confirming) {
            AdvancedDiagnosticsQuestion(takesEffect: "It takes effect when you save the settings. You can turn it off here at any time.",
                                        keepOff: { confirming = false }, turnOn: { isOn = true; confirming = false })
        }
    }
}

/// The question in front of "Send advanced diagnostics": what it does, the warning, and a tick before Turn On. The
/// switch is turned on only through this, wherever it is shown (Settings, or a box in a conversation with Flake).
struct AdvancedDiagnosticsQuestion: View {
    let takesEffect: String
    let keepOff: () -> Void
    let turnOn: () -> Void
    @State private var understood = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(AdvancedDiagnostics.confirmTitle).font(.title3.bold())
            // The warning first, where it can't be missed.
            HStack(alignment: .top, spacing: 10) {
                Icon("exclamationmark.triangle.fill").foregroundStyle(Theme.warning).frame(width: 18)
                Text(AdvancedDiagnostics.warning).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.warning.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.warning.opacity(0.45)))
            Text("How it works").font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(AdvancedDiagnostics.howItWorks.enumerated()), id: \.offset) { index, line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1).").monospacedDigit()
                        Text(line).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text("What a report then carries, on top of the usual").font(.headline).padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(AdvancedDiagnostics.whatItSends, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                        Text(line).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text(AdvancedDiagnostics.whatItLeavesOut).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(AdvancedDiagnostics.confirmTick, isOn: $understood).toggleStyle(.checkbox)
                .padding(.top, 4)
            HStack {
                Text(takesEffect)
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 16)
                // Return and Escape both leave it off: only a click on Turn On, after the tick, turns it on.
                Button("Keep It Off") { keepOff() }
                    .keyboardShortcut(.defaultAction).primaryAction()
                Button("Turn On") { turnOn() }
                    .secondaryAction().disabled(!understood)
            }
            .padding(.top, 4)
        }
        .padding(26)
        .frame(width: 640)
        .onExitCommand { keepOff() }
    }
}
