import SwiftUI
import AlloyCore

/// Installs a game through Steam or Epic from its store link: the store app opens at the game and does the rest.
struct StoreGameSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var confirmStore: GameStore?
    /// Opened to choose a store (none installed yet): stays the store list while open, even once one finishes
    /// installing, so a second store can be added without the sheet changing under the pointer.
    @State private var choosingStore: Bool?
    /// Steam libraries found in CrossOver's bottles, once the person asked (nil before).
    @State private var crossOver: [CrossOverSteam.Library]?
    @State private var crossOverResult: (ok: Bool, message: String)?
    @State private var searchingCrossOver = false
    /// Where the libraries listed came from: "CrossOver", or the name of a folder the person chose.
    @State private var crossOverSource = "CrossOver"

    var body: some View {
        let link = StoreGameLink.parse(text)
        let stores = (choosingStore ?? model.gameInstallStores.isEmpty) ? [] : model.gameInstallStores
        VStack(alignment: .leading, spacing: 16) {
            Text(stores.isEmpty ? "Install a store" : "Install from Steam or Epic").font(.title2.bold())
            if stores.isEmpty {
                // Every store Alloy knows, as the library's "A store" card promises: before, only Steam and Epic were
                // offered here and the others were only on the Games page, which an empty library doesn't show.
                Text("Choose a store. Alloy sets it up in its own environment; sign in there, and the games you install through it appear in your library.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if model.hasGameEngine {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(GameStore.allCases) { store in
                            let installed = model.storeEntry(store).map { !model.storeAppIsGone($0) } ?? false
                            Button {
                                if installed, let entry = model.storeEntry(store) { model.selectedGameID = entry.id; dismiss() }
                                else if model.storeInstallStatus[store] == nil { confirmStore = store }
                            } label: {
                                StoreShelfTile(title: store.displayName,
                                               subtitle: model.storeInstallStatus[store] ?? (installed ? "Installed" : "Install…"),
                                               installed: installed || model.storeInstallStatus[store] == nil) {
                                    StoreLogo(store: store, installed: true)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(installed ? "Open \(store.displayName)" : "Install \(store.displayName)")
                            .help(installed ? "Open \(store.displayName)" : "Install \(store.displayName)")
                        }
                        // Any other launcher, as on the Games page's store shelf.
                        Button {
                            guard model.customStoreStatus == nil else { return }
                            dismiss()
                            // One sheet closes before the next opens, or macOS drops the second.
                            Task { @MainActor in try? await Task.sleep(for: .seconds(0.6)); model.addingCustomStore = true }
                        } label: {
                            StoreShelfTile(title: "Add Another Store", subtitle: model.customStoreStatus == nil ? "Any launcher" : "Installing…",
                                           installed: true, dashed: true) {
                                GlyphView(glyph: .add, size: 16).frame(width: 40, height: 40)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("Install a store or launcher that isn't listed")
                    }
                } else {
                    Label { Text("The game engine comes first: one download.") } icon: { Icon("exclamationmark.triangle") }
                        .font(.callout).foregroundStyle(Theme.warning)
                }
                HStack {
                    Spacer()
                    Button("Close") { dismiss() }
                    if !model.hasGameEngine {
                        Button("Install the Game Engine…") { dismiss(); model.offerSetupInPlace() }.primaryAction(Theme.accent)
                    }
                }
            } else {
                Text("Paste the game's store page link or its Steam app ID. \(stores.map(\.displayName).joined(separator: " or ")) opens at the game: choose Install there. The store checks that you own it and downloads it; Alloy shows the progress and adds the game to your library when it's done.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                TextField("store.steampowered.com/app/… or store.epicgames.com/p/…", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { if let link, stores.contains(link.store) { install(link) } }
                Group {
                    if text.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text(verbatim: "Examples: store.steampowered.com/app/620/Portal_2/, 620, store.epicgames.com/p/fortnite")
                            .foregroundStyle(.secondary)
                    } else if let link {
                        if stores.contains(link.store) {
                            Label { Text(link.summary) } icon: { Icon("checkmark.circle.fill") }.foregroundStyle(Theme.accentAlt)
                        } else {
                            Label { Text("\(link.summary). Install \(link.store.displayName) from Setup first.") } icon: { Icon("exclamationmark.triangle") }
                                .foregroundStyle(Theme.warning)
                        }
                    } else {
                        Label { Text("Not a Steam or Epic Games Store link.") } icon: { Icon("questionmark.circle") }.foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                HStack {
                    Spacer()
                    Button("Close") { dismiss() }
                    Button(link.map { "Install with \($0.store == .epic ? "Epic" : "Steam")" } ?? "Install") {
                        if let link { install(link) }
                    }
                    .primaryAction(Theme.accent)
                    .disabled(link.map { !stores.contains($0.store) } ?? true)
                }
            }
            if stores.contains(.steam) {
                Divider()
                crossOverSection
            }
            if !model.storeDownloads.isEmpty {
                Divider()
                Text("Downloading").font(.headline)
                ForEach(model.storeDownloads) { StoreDownloadRow(download: $0, compact: false) }
            }
        }
        .padding(24)
        .frame(width: 540)
        .alert("Install \(confirmStore?.displayName ?? "")?", isPresented: Binding(get: { confirmStore != nil }, set: { if !$0 { confirmStore = nil } }),
               presenting: confirmStore) { store in
            Button("Install") { model.installStore(store) }
            Button("Cancel", role: .cancel) {}
        } message: { store in
            Text(store.installMessage)
        }
        .onAppear {
            if choosingStore == nil { choosingStore = model.gameInstallStores.isEmpty }
            model.refreshStoreDownloads()
        }
    }

    /// Steam games already downloaded in CrossOver or another Wine wrapper (NotProton, Whisky, a Wine prefix): Steam
    /// in Alloy can use the same files.
    @ViewBuilder var crossOverSection: some View {
        Text("Already downloaded on this Mac?").font(.headline)
        Text("Steam games you downloaded in CrossOver or another Wine app (such as NotProton or Whisky) can start through Steam in Alloy without downloading them again. Alloy only reads those folders and changes nothing there.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if let crossOver {
            if crossOver.isEmpty {
                Text(crossOverSource == "CrossOver"
                     ? "No installed Steam games found in CrossOver on this Mac's disk."
                     : "No installed Steam games found in “\(crossOverSource)”. Choose the folder that holds the other app's Steam, its steamapps folder, or its bottle or prefix.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(crossOver, id: \.folder) { library in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(library.bottle): \(library.games.count) game\(library.games.count == 1 ? "" : "s")").font(.callout.weight(.semibold))
                        Text(library.games.joined(separator: ", ")).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                    }
                }
                if let result = crossOverResult {
                    Label { Text(result.message).fixedSize(horizontal: false, vertical: true) }
                        icon: { Icon(result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill") }
                        .font(.callout).foregroundStyle(result.ok ? Theme.accentAlt : .orange)
                }
            }
        }
        HStack {
            Spacer()
            if searchingCrossOver { ProgressView().controlSize(.small) }
            Button("Find Steam Games in CrossOver") {
                searchingCrossOver = true
                crossOverResult = nil
                Task { crossOver = await model.findCrossOverSteamGames(); crossOverSource = "CrossOver"; searchingCrossOver = false }
            }
            .secondaryAction().disabled(searchingCrossOver)
            Button("Choose a Folder…") {
                guard let folder = AppModel.chooseFolder(prompt: "Look for Steam Games Here") else { return }
                searchingCrossOver = true
                crossOverResult = nil
                Task { crossOver = await model.findSteamGames(in: folder); crossOverSource = folder.lastPathComponent; searchingCrossOver = false }
            }
            .secondaryAction().disabled(searchingCrossOver)
            if let crossOver, !crossOver.isEmpty {
                Button("Add to Steam in Alloy") { crossOverResult = model.addCrossOverSteamGames(crossOver, from: crossOverSource) }
                    .primaryAction(Theme.accent)
            }
        }
    }

    func install(_ link: StoreGameLink) {
        model.installThroughStore(link)
        text = ""
    }
}

struct StoreDownloadRow: View {
    let download: StoreDownload
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(compact ? "\(download.store.displayName): \(download.name)" : download.name).lineLimit(1)
                Spacer()
                Text(status).foregroundStyle(.secondary).monospacedDigit()
            }
            .font(compact ? .callout : .body)
            if let fraction = download.fraction {
                ProgressView(value: fraction)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
        }
    }

    var status: String {
        if download.paused { return "Paused" }
        guard let fraction = download.fraction else { return "Installing" }
        let percent = "\(Int(fraction * 100))%"
        guard let done = download.doneBytes, let total = download.totalBytes else { return percent }
        let gb = { (b: Int64) in String(format: "%.1f", Double(b) / 1_000_000_000) }
        return "\(percent) · \(gb(done)) of \(gb(total)) GB"
    }
}
