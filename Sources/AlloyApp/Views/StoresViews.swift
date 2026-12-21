import AppKit
import SwiftUI
import AlloyCore

/// Every store on the Games page: installed ones in full, the rest greyed out until installed, then any the person
/// added, and a tile to add another.
struct StoresShelf: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmStore: GameStore?

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 14)], alignment: .leading, spacing: 14) {
            Group {
                ForEach(GameStore.allCases) { store in
                    // A store whose app its own update removed shows as not installed, so a click installs it again.
                    let found = model.storeEntry(store)
                    let entry = found.flatMap { model.storeAppIsGone($0) ? nil : $0 }
                    // A real button, so VoiceOver and the keyboard reach it (a tap gesture alone did not).
                    Button {
                        if let entry { model.selectedGameID = entry.id }
                        else if model.storeInstallStatus[store] == nil { confirmStore = store }
                    } label: {
                        StoreShelfTile(title: store.displayName,
                                       subtitle: model.storeInstallStatus[store] != nil ? "Installing…"
                                           : entry.map { model.state(of: $0.id).isRunning ? "Open" : "Installed" }
                                           ?? (found != nil ? "Not found: install again" : "Not installed"),
                                       installed: entry != nil) {
                            StoreLogo(store: store, installed: entry != nil)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(entry == nil ? "Install \(store.displayName)" : "Open \(store.displayName)")
                    .help(entry == nil ? "Install \(store.displayName)" : "Open \(store.displayName)'s page")
                }
                ForEach(model.customStores) { game in
                    Button { model.selectedGameID = game.id } label: {
                        StoreShelfTile(title: game.name, subtitle: model.state(of: game.id).isRunning ? "Open" : "Added by you", installed: true) {
                            CustomStoreBadge(size: 40)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Button { if model.customStoreStatus == nil { model.addingCustomStore = true } } label: {
                    StoreShelfTile(title: "Add Another Store", subtitle: model.customStoreStatus == nil ? "Any launcher" : "Installing…",
                                   installed: true, dashed: true) {
                        GlyphView(glyph: .add, size: 16).frame(width: 40, height: 40)
                    }
                }
                .buttonStyle(.plain)
                .help("Install a store or launcher that isn't listed")
            }
        }
        .alert("Install \(confirmStore?.displayName ?? "")?", isPresented: Binding(get: { confirmStore != nil }, set: { if !$0 { confirmStore = nil } }),
               presenting: confirmStore) { store in
            Button("Install") { model.installStore(store) }
            Button("Cancel", role: .cancel) {}
        } message: { store in
            Text(store.installMessage)
        }
    }
}

struct StoreShelfTile<Logo: View>: View {
    let title: String
    let subtitle: String
    var installed: Bool
    var dashed = false
    @ViewBuilder var logo: Logo
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        HStack(spacing: 12) {
            logo
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(.white.opacity(installed ? 1 : 0.55))
                Text(subtitle).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(.white.opacity(installed ? 0.65 : 0.45))
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(shape.fill(Color.white.opacity(hovering ? 0.15 : 0.1)))
        .overlay(shape.strokeBorder(Color.white.opacity(dashed ? 0.22 : 0.1),
                                    style: StrokeStyle(lineWidth: 1, dash: dashed ? [5, 4] : [])))
        .contentShape(shape)
        .steadyHover($hovering)
        .animation(.smooth(duration: 0.15), value: hovering)
    }
}

/// The badge for a store the person added: Alloy has no logo for it.
struct CustomStoreBadge: View {
    var size: CGFloat = 40
    var body: some View {
        GlyphView(glyph: .store, size: size * 0.45)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(MacIconShape()
                .fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.13)], startPoint: .top, endPoint: .bottom)))
            .overlay(MacIconShape().strokeBorder(.white.opacity(0.1)))
    }
}

/// Install a store or launcher that Alloy doesn't list, from its installer file or download link, after a warning.
struct CustomStoreSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var fromLink = false
    @State private var file: URL?
    @State private var link = ""
    @State private var trusted = false

    var source: CustomStore.Source? {
        if fromLink { return CustomStore.link(from: link).map(CustomStore.Source.link) }
        return file.map(CustomStore.Source.file)
    }

    var body: some View {
        let problem = CustomStore.problem(name: name, source: source)
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add Another Store").font(.display(28))
                Text("Install a game store or launcher Alloy doesn't list, from its official installer. It gets its own environment, and games you install in it run there.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Form {
                TextField("Name", text: $name, prompt: Text("For example: itch.io"))
                Picker("Installer", selection: $fromLink) {
                    Text("File on this Mac").tag(false)
                    Text("Download link").tag(true)
                }
                .pickerStyle(.segmented)
                if fromLink {
                    TextField("Link", text: $link, prompt: Text("https://…"))
                    Text("Paste the direct download link from the store's own website. Alloy downloads it over HTTPS and checks it is a Windows installer before anything runs.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    HStack {
                        Text(file?.lastPathComponent ?? "No installer chosen").foregroundStyle(file == nil ? .secondary : .primary)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Choose Installer…") {
                            if let url = AppModel.chooseFile(types: ["exe", "msi"], prompt: "Choose") {
                                file = url
                                if name.isEmpty { name = GameInstaller.suggestedName(for: url) }
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .padding(.horizontal, -20)

            HStack(alignment: .top, spacing: 12) {
                Icon(.alert).font(.title3).foregroundStyle(Theme.warning)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Only install software you trust").font(.headline)
                    Text("Alloy can't check what this installer or the store does. Windows programs run as you: through Wine they can read and change files in your home folder, and anything they download runs the same way. Get the installer from the store's official website, never from a link in an email, advert or post you aren't sure about.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Toggle("I trust where this installer comes from", isOn: $trusted)
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.warning.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.warning.opacity(0.35)))

            HStack {
                if let problem, !(name.isEmpty && source == nil) {
                    Text(problem).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Install") {
                    guard let source else { return }
                    model.installCustomStore(name: name, source: source)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .primaryAction()
                .disabled(problem != nil || !trusted || model.customStoreStatus != nil)
            }
            .controlSize(.large)
        }
        .padding(26)
        .frame(width: 560)
    }
}
