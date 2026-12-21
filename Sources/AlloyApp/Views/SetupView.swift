import AppKit
import SwiftUI
import AlloyCore

/// Everything a Mac needs before Windows games run, as one-click steps: the game engine (Wine with DXMT and video
/// playback), the Windows components games ask for, and optional extras.
struct SetupView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmStore: GameStore?
    @State private var confirmRosetta = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "Setup", subtitle: model.hasGameEngine ? "Your Mac is ready for Windows games" : model.runtimesScanned ? "One download, then add your games" : "") {
                    if model.setupStepsLeft > 0 {
                        Button("Install Everything…") { model.sheet = .wizard(.install) }.controlSize(.large).primaryAction()
                    } else {
                        Button("Check Everything…") { model.sheet = .wizard(.install) }.secondaryAction()
                    }
                }
                .padding(.horizontal, -28).padding(.top, -28)
                if !model.rosettaInstalled { rosettaCard }
                EngineCard()
                componentsCard
                d3dMetalCard
                storesCard
                SetupCard(symbol: "slider.horizontal.3", title: "Graphics Guide", status: "Guide", ready: true) {
                    Text("Six short steps: which graphics mode to pick, and what to change in the game's own settings.")
                        .foregroundStyle(.secondary)
                    HStack { Spacer(); Button("Open the Graphics Guide") { model.sheet = .guide }.secondaryAction() }
                }
            }
            .padding(28)
        }
        .onAppear { if model.manifest == nil { model.loadManifest() } }
        .alert("Install \(confirmStore?.displayName ?? "")?", isPresented: Binding(get: { confirmStore != nil }, set: { if !$0 { confirmStore = nil } }),
               presenting: confirmStore) { store in
            Button("Install") { model.installStore(store) }
            Button("Cancel", role: .cancel) {}
        } message: { store in
            Text(installMessage(store))
        }
    }

    var rosettaCard: some View {
        SetupCard(symbol: "arrow.triangle.2.circlepath.circle.fill", title: "Rosetta 2", status: "Required", ready: false) {
            Text("The game engine is built for Intel processors and runs through Rosetta 2, Apple's free translator. This Mac doesn't have it yet.")
                .foregroundStyle(.secondary)
            HStack {
                if model.installingRosetta { ProgressView().controlSize(.small); Text("Installing Rosetta 2…").foregroundStyle(.secondary) }
                Spacer()
                Button("Install Rosetta…") { confirmRosetta = true }
                    .disabled(model.installingRosetta).controlSize(.large).primaryAction(Theme.accent)
            }
        }
        .alert("Install Rosetta 2?", isPresented: $confirmRosetta) {
            Button("Agree and Install") { model.installRosetta() }
            Button("Read the Licence") { NSWorkspace.shared.open(Rosetta.licenceURL) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Rosetta 2 is Apple software. Choosing “Agree and Install” means you accept Apple's licence for it, and macOS downloads it from Apple. macOS may ask for your password.")
        }
    }

    var componentsCard: some View {
        SetupCard(symbol: "puzzlepiece.extension.fill", title: "Windows components",
                  status: model.settings.autoInstallComponents ? "Automatic" : "Manual",
                  ready: model.settings.autoInstallComponents) {
            Text("Parts of Windows that some games need. Alloy installs them for each game by itself, before its first start.")
                .foregroundStyle(.secondary)
            ForEach(WindowsComponent.allCases) { component in
                Label { VStack(alignment: .leading, spacing: 2) {
                    Text(component.displayName).bold()
                    Text(component.summary).font(.callout).foregroundStyle(.secondary)
                } } icon: { Icon("checkmark.circle").foregroundStyle(Theme.accentAlt) }
            }
            Toggle("Install Windows components games need automatically", isOn: Binding(
                get: { model.settings.autoInstallComponents },
                set: { model.settings.autoInstallComponents = $0; model.saveSettings() }))
        }
    }

    var d3dMetalCard: some View {
        let has = model.hasD3DMetal
        let version = D3DMetalVersion.display(model.d3dMetalVersion)
        let offersNewer = model.offersNewerD3DMetal
        let macOS = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        return SetupCard(symbol: "cpu", title: has ? "D3DMetal (optional)" : "Add D3DMetal (optional)",
                         status: has ? (version.map { "D3DMetal \($0)" } ?? "Installed") : "Not installed", ready: has) {
            // Short once it is there; the steps only while they are still to do.
            Text("D3DMetal is Apple's own translator that turns a Windows game's DirectX 11 and 12 graphics into Metal, the graphics system of your Mac. "
                 + (model.runtimes.contains { $0.hasDXMTD3D12 }
                    ? "Alloy Game Engine DirectX 1–12 already runs DirectX 12 games by itself; D3DMetal is a second way to run them, worth having for a game that doesn't run well on Alloy's engine."
                    : "DirectX 12 games need it on this engine: without it they use Wine's vkd3d, which is experimental."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(has ? "D3DMetal\(version.map { " \($0)" } ?? "") is added. Pick it for a game on its page: More settings › Graphics backend."
                     : "Apple doesn't allow it to be shared, so you add it yourself: download "
                        + (offersNewer ? "“\(D3DMetalVersion.recommendedDownloadName)”" : "“Evaluation environment for Windows games” (version 4 needs macOS 15 or later)")
                        + " from Apple (free; Apple asks you to sign in with your Apple Account), open the disk image, accept Apple's licence, then click Add D3DMetal. If Game Porting Toolkit is already installed or its disk image is open, Alloy finds it by itself.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if has && offersNewer {
                Text("Apple's newer D3DMetal \(D3DMetalVersion.recommended.description) runs DirectX 12 on Metal 4 and can turn a game's NVIDIA DLSS Frame Generation into MetalFX frame generation. To use it, download “\(D3DMetalVersion.recommendedDownloadName)”, open the disk image, then click Replace D3DMetal.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if !has || offersNewer {
                    Link(macOS >= D3DMetalVersion.minimumMacOSForVersion4 && offersNewer ? "Get D3DMetal \(D3DMetalVersion.recommended.description) from Apple" : "Get It from Apple",
                         destination: D3DMetalVersion.downloadPage)
                }
                if model.importingD3DMetal { ProgressView().controlSize(.small); Text("Adding D3DMetal…").foregroundStyle(.secondary) }
                Spacer()
                Button(has ? "Replace D3DMetal…" : "Add D3DMetal…") { model.importD3DMetal() }.disabled(model.importingD3DMetal).secondaryAction()
            }
        }
    }

    func installMessage(_ store: GameStore) -> String { store.installMessage }

    /// Steam, Epic and the other stores: install each one's own app, and see whether this network lets it sign in.
    var storesCard: some View {
        let installed = GameStore.allCases.filter { model.storeEntry($0) != nil }
        return SetupCard(symbol: "bag.fill", title: "Game stores (optional)",
                         status: installed.isEmpty ? "None installed" : "\(installed.count) installed", ready: !installed.isEmpty) {
            Text("Buy, download and update games in each store’s own app. Games you install in Steam or the Epic Games Launcher appear in your library.")
                .foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(GameStore.allCases) { store in
                    storeRow(store)
                    if store != GameStore.allCases.last { Divider().opacity(0.4) }
                }
            }
            ForEach(model.customStores) { game in
                Divider().opacity(0.4)
                HStack(spacing: 12) {
                    CustomStoreBadge(size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(game.name).font(.headline)
                        Text("Added by you").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("In your library").font(.callout.bold()).foregroundStyle(Theme.success)
                }
                .padding(.vertical, 9)
            }
            if let status = model.customStoreStatus {
                HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(status).font(.callout).foregroundStyle(.secondary) }
            }
            HStack {
                if model.checkingStores { ProgressView().controlSize(.small); Text("Checking this network…").foregroundStyle(.secondary) }
                Spacer()
                Button("Add Another Store…") { model.addingCustomStore = true }
                    .disabled(!model.hasGameEngine || model.customStoreStatus != nil).secondaryAction()
                Button("Check Network") { model.checkStoreConnectivity() }.disabled(model.checkingStores).secondaryAction()
            }
        }
        .onAppear { if model.storeConnectivity.isEmpty { model.checkStoreConnectivity() } }
    }

    func storeRow(_ store: GameStore) -> some View {
        let installed = model.storeEntry(store) != nil
        let status = model.storeInstallStatus[store]
        let network = model.storeConnectivity[store]
        return HStack(alignment: .top, spacing: 12) {
            StoreLogo(store: store, installed: installed, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(store.displayName).font(.headline)
                Text(store.note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let network, network != .reachable {
                    Label { Text(network == .offline ? "No internet connection" : "Blocked by this network: sign-in will fail") } icon: { Icon("exclamationmark.triangle.fill") }
                        .font(.callout.bold()).foregroundStyle(Theme.warning)
                        .help(StoreConnectivity.explanation(network, store: store) ?? "")
                }
                if let status {
                    HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(status).font(.callout).foregroundStyle(.secondary) }
                }
            }
            Spacer()
            if installed {
                Text("In your library").font(.callout.bold()).foregroundStyle(Theme.success).padding(.top, 2)
            } else {
                Button("Install…") { confirmStore = store }
                    .disabled(!model.hasGameEngine || status != nil).secondaryAction()
            }
        }
        .padding(.vertical, 9)
    }
}

/// The game engine: installed version, or a one-click download with progress.
struct EngineCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let ready = model.hasGameEngine
        SetupCard(symbol: "bolt.fill", title: "Game engine",
                  status: ready ? "Installed" : model.runtimesScanned ? "Required" : "Checking…", ready: ready) {
            Text("Runs Windows games on your Mac by turning their DirectX graphics into Apple's Metal. Open source.")
                .foregroundStyle(.secondary)
            if let progress = model.engineProgress {
                ProgressView(value: progress.fraction) { Text(progress.status).font(.callout) }
            } else if model.runtimesScanned, let package = model.manifest?.runtimes.first,
                      // With a newer engine installed than the website lists, the card is about the installed one.
                      !ready || model.installedPackages[package.id] != nil || model.engineDownloadUpdate != nil {
                let installed = model.installedPackages[package.id] != nil
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(package.name).bold()
                        Text(installed ? "Installed. Version \(package.version)."
                             : "\(RuntimeInstaller.megabytes(package.downloadBytes)) download, \(RuntimeInstaller.megabytes(package.installedBytes)) on disk.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !installed {
                        Button(ready ? "Install Update" : "Install") { model.installEngine(package) }
                            .controlSize(.large).primaryAction(Theme.accent)
                    }
                }
            } else if let error = model.manifestError, !(ready && model.settings.componentsURL == nil) {
                // A build without a download address has nothing to retry; with an engine installed it has nothing to say.
                Text(error).font(.callout).foregroundStyle(ready ? Color.secondary : Theme.warning)
                HStack {
                    if model.settings.componentsURL != nil { Button("Try Again") { model.loadManifest() } }
                    Spacer()
                    Button("Install from Package File…") {
                        if let file = AppModel.chooseFile(types: ["xz"], prompt: "Install") { model.installEngine(fromArchive: file) }
                    }
                }
            } else if !ready {
                HStack { ProgressView().controlSize(.small); Text("Checking for the latest game engine…").foregroundStyle(.secondary) }
            }
            if ready, let runtime = model.newestRuntime(where: { model.backend.capabilities(of: $0).status(of: .dxmt).isUsable }) {
                // "Alloy Game Engine DirectX 1–12, version 3.0 (Wine 11.0)".
                let parts = runtime.displayName.components(separatedBy: " · ")
                let wine = parts.dropFirst().filter { $0.hasPrefix("Wine ") }
                let rest = parts.dropFirst().filter { !$0.hasPrefix("Wine ") }
                Label { Text(([parts[0]] + rest).joined(separator: ", ") + (wine.isEmpty ? "" : " (\(wine.joined(separator: ", ")))")) } icon: { Icon("checkmark.seal.fill") }.font(.callout).foregroundStyle(Theme.success)
            }
        }
    }
}

struct SetupCard<Content: View>: View {
    let symbol: String
    let title: String
    let status: String
    let ready: Bool
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Icon(symbol).font(.title3).foregroundStyle(.white.opacity(0.92))
                .frame(width: 42, height: 42)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(0.1)))
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title).font(.title3.bold())
                    Spacer()
                    Text(status).font(.callout.bold()).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill((ready ? Theme.success : Theme.warning).opacity(0.16)))
                        .foregroundStyle(ready ? Theme.success : Theme.warning)
                }
                content
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22)
    }
}

/// Environments, diagnostics and settings: everything a first-time user does not need.
struct AdvancedView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            AdvancedTabs().padding(.top, 8)
            Group {
                switch model.advancedTab {
                case .environments: EnvironmentsView()
                case .diagnostics: DiagnosticsView()
                case .settings: SettingsView()
                }
            }
            // A narrower column than the other pages: these are lists of rows with a button at the end, which read
            // badly stretched across a wide window. Rows scroll away under the tabs with a soft edge, not a cut.
            .centeredColumn(880)
            .mask(VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .bottom).frame(height: 18)
                Color.white
                LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18)
            })
            .padding(.top, 6)
            .frame(maxHeight: .infinity)
        }
    }
}

/// Environments, Diagnostics and Settings, as a smaller glass capsule under the main tabs.
private struct AdvancedTabs: View {
    @EnvironmentObject var model: AppModel
    @Namespace private var tabs

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AdvancedTab.allCases) { tab in
                let selected = model.advancedTab == tab
                Button { withAnimation(.smooth(duration: 0.25)) { model.advancedTab = tab } } label: {
                    Text(tab.title).font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.white : Color.white.opacity(0.65))
                        .padding(.horizontal, 14).frame(height: 28)
                        .background { if selected { Capsule().fill(Color.white.opacity(0.16)).matchedGeometryEffect(id: "tab", in: tabs) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.flat)
            }
        }
        .padding(3)
        .liquidGlass(Capsule(), tint: .black.opacity(0.2))
    }
}

extension GameStore {
    /// What installing this store's app does, for the question asked before it starts.
    var installMessage: String {
        let how = !installerIsSilent
            ? "runs it there; follow its steps, then sign in."
            : self == .steam
                ? "installs it there. On its first start Steam updates itself twice (about \(SteamSelfUpdate.firstStartMegabytes) MB in all, shown in its own “Updating Steam…” window), then asks you to sign in."
                : "installs it there. On first start it may download an update, then asks you to sign in."
        let size = self == .steam ? " (about 2 MB)" : self == .ea ? " (about 2 MB)" : ""
        let gecko = installerNeedsWineGecko
            ? " \(vendor)'s installer draws its window with Windows' HTML component, so Alloy also downloads Wine Gecko (\(WineGecko.approximateMegabytes) MB) from WineHQ and adds it there first."
            : installerNeedsWineMono
                ? " \(vendor)'s installer is a .NET program, so Alloy also downloads Wine Mono (\(WineMono.approximateMegabytes) MB) from WineHQ and adds it there first. The installer then downloads \(displayName) itself (about 330 MB)."
                : appNeedsWineMono
                    ? " \(vendor)'s app installs Epic Online Services with a .NET program, so Alloy also downloads Wine Mono (\(WineMono.approximateMegabytes) MB) from WineHQ and adds it there first."
                    : ""
        return "Alloy downloads \(installerFileName)\(size) from \(vendor), makes a “\(environmentName)” environment on the game engine and \(how) Games you install there appear in your library.\(gecko)"
    }
}
