import SwiftUI
import AlloyCore

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var draft = AppSettings()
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
                        Text("The engine runs the Windows game. Left on Best, Alloy picks the engine with the fastest graphics path for each game it adds. A game's own page can still move it to another engine.")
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
                    Toggle("Keep Steam in the background while you play", isOn: $draft.steamInBackground)
                    Text("While a game runs, Steam in the same environment gets the lowest priority and the Mac's efficiency cores, so it can't take processor time from the game. Steam keeps working, only slower to respond. It gets its normal priority back when you quit the game.")
                        .caption()
                    Toggle("Steam overlay in games (Shift-Tab)", isOn: $draft.steamOverlay)
                    Text("Off by default. Under Wine, Steam's overlay hooks every frame and causes lag spikes, mostly in the first minutes of play. Turn it on only if you need Steam chat or the web browser while playing. Takes effect the next time Steam opens.")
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
                    Text("When a game closes, Alloy asks once per game (and again after its engine or graphics change). If you answer, the game's name, your answer and what you write are sent to Flake to find which games need fixing. Nothing at all is sent if you choose Not Now.")
                        .caption()
                    Toggle("Send diagnostics when a game doesn't run well", isOn: $draft.sendDiagnosticsWhenGamesRunBadly)
                        .disabled(!draft.askHowGamesRan)
                    Text(AppSettings.autoDiagnosticsHelp).caption()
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
                    locationRow("Environment storage", draft.prefixStorageLocation.path) {
                        if let dir = AppModel.chooseFolder(prompt: "Store Environments Here") { draft.prefixStorageLocation = dir }
                    }
                    locationRow("DXVK-macOS build (optional)", draft.dxvkLocation?.path ?? "Not set") {
                        if let dir = AppModel.chooseFolder(prompt: "Use This DXVK Folder") { draft.dxvkLocation = dir }
                    }
                    Text("Library file: the list of your games. Environment storage: where each game's Windows files and saves are kept. Changing either doesn't move what's already there. DXVK is an optional Vulkan graphics path for a few older games; point this at a DXVK-macOS build you downloaded and Alloy adds it to a game when you choose DXVK on its page.")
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
                    Button("Revert") { draft = model.settings }.disabled(draft == model.settings)
                    Button("Save Settings") {
                        model.settings = draft
                        model.saveSettings()
                    }
                    .primaryAction(Theme.accent).disabled(draft == model.settings)
                }
            }
            .padding(28)
        }
        .defaultScrollAnchor(GameDetailView.snapshotAdvanced ? .bottom : .top)
        .onAppear {
            if !loaded { draft = model.settings; loaded = true }
        }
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
