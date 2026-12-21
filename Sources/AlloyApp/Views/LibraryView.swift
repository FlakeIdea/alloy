import AppKit
import SwiftUI
import AlloyCore

struct LibraryView: View {
    @EnvironmentObject var model: AppModel
    @State private var dropTargeted = false

    var body: some View {
        if let game = model.game(model.selectedGameID) {
            GameDetailView(game: game)
        } else {
            let stores = model.games.filter(isStoreApp)
            let apps = model.games.filter { $0.isApp && !isStoreApp($0) }
            let games = model.games.filter { !$0.isApp && !isStoreApp($0) }
            Group {
                if model.games.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        PageHeader(title: "Your games", subtitle: "Library")
                        if !model.hasGameEngine && model.runtimesScanned { WelcomeCard().padding(.horizontal, 36) } else { EmptyShelf() }
                        Spacer()
                    }
                    .padding(.top, WindowChrome.barHeight + 14)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            HeroCarousel(games: model.featuredGames.isEmpty ? latestOpened(stores + apps) : model.featuredGames)
                            VStack(alignment: .leading, spacing: 34) {
                                if model.setupStepsLeft > 0 || model.runningSetup { WelcomeCard() }
                                activity
                                let recent = sorted(games).filter { $0.lastPlayed != nil }
                                if !recent.isEmpty {
                                    shelf(title: "Jump back in", count: recent.count) {
                                        ScrollView(.horizontal, showsIndicators: false) {
                                            HStack(spacing: 18) {
                                                ForEach(recent.prefix(10)) { game in
                                                    LandscapeCard(game: game).onTapGesture { withAnimation(.smooth) { model.selectedGameID = game.id } }
                                                }
                                            }
                                            .padding(.vertical, 12).padding(.horizontal, 2)
                                        }
                                        .padding(.vertical, -12)
                                    }
                                }
                                if !games.isEmpty {
                                    shelf(title: "All games", count: games.count) {
                                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 148, maximum: 188), spacing: 24, alignment: .top)],
                                                  alignment: .leading, spacing: 30) {
                                            ForEach(sorted(games)) { game in
                                                CoverCard(game: game).onTapGesture { withAnimation(.smooth) { model.selectedGameID = game.id } }
                                            }
                                        }
                                    }
                                }
                                if !apps.isEmpty {
                                    shelf(title: "Apps", count: apps.count) {
                                        ScrollView(.horizontal, showsIndicators: false) {
                                            HStack(spacing: 14) {
                                                ForEach(apps) { game in
                                                    StoreTile(game: game).onTapGesture { model.selectedGameID = game.id }
                                                }
                                            }
                                        }
                                    }
                                }
                                if model.hasGameEngine || !stores.isEmpty {
                                    shelf(title: "Stores", count: stores.count) { StoresShelf() }
                                }
                            }
                            .padding(.horizontal, 36).padding(.top, 28).padding(.bottom, 110)
                            .centeredColumn(1320)
                        }
                    }
                    .ignoresSafeArea(edges: .top)
                }
            }
            .overlay {
                if dropTargeted {
                    RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                        .overlay(Text("Drop to add this game").font(.system(size: 22, weight: .heavy)))
                        .background(RoundedRectangle(cornerRadius: 16).fill(Theme.canvas.opacity(0.8)))
                        .padding(16)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first(where: \.isFileURL) else { return false }
                model.handleDrop(url)
                return true
            } isTargeted: { dropTargeted = $0 }
        }
    }

    /// With no games yet the banner shows a store or app: the one opened last (the first one when none has been opened),
    /// not always the first store.
    private func latestOpened(_ entries: [Game]) -> [Game] {
        entries.max { ($0.lastPlayed ?? .distantPast) < ($1.lastPlayed ?? .distantPast) }.map { [$0] } ?? []
    }

    private func isStoreApp(_ game: Game) -> Bool {
        game.isCustomStore || (GameStore.store(for: game) != nil && !StoreLibraryScanner.startsAGame(game))
    }

    /// Most recently played first, then by name.
    private func sorted(_ games: [Game]) -> [Game] {
        games.sorted {
            switch ($0.lastPlayed, $1.lastPlayed) {
            case let (a?, b?): return a > b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
    }

    /// Installs and store downloads in progress.
    @ViewBuilder private var activity: some View {
        if let status = model.setupInstallStatus ?? model.customStoreStatus ?? model.storeInstallStatus.values.first {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
            }
            .padding(14).glassCard()
        } else if let download = model.storeDownloads.first {
            Button { model.sheet = .storeGame } label: { StoreDownloadRow(download: download, compact: true) }
                .buttonStyle(.flat).padding(14).glassCard()
        }
    }

    private func shelf<Content: View>(title: String, count: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.system(size: 20, weight: .bold)).tracking(-0.3)
                Text("\(count)").font(.system(size: 12, weight: .medium)).foregroundStyle(.tertiary)
                Rectangle().fill(Theme.hairline).frame(height: 1).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] }
            }
            content()
        }
    }
}

/// No games yet: where they come from.
private struct EmptyShelf: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            way("01", "A game folder", "Already installed on a drive, or copied from your PC. Drag the folder or its .exe here.") {
                model.pendingAdd = AppModel.chooseFolder(prompt: "Add Game")
            }
            way("02", "A store", "Steam, Epic, EA, Ubisoft, GOG, Battle.net or Amazon. Alloy installs the store, then you download games in it.") {
                model.sheet = .storeGame
            }
            way("03", "A setup file", "An offline installer (setup.exe or .msi), or an app package (.msix or .appx). Alloy installs it in a new environment.") {
                model.pendingSetup = AppModel.chooseFile(types: InstallGameSheet.fileTypes, prompt: "Choose")
            }
        }
        .padding(.horizontal, 36).padding(.top, 8)
    }

    private func way(_ number: String, _ title: String, _ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Text(number).font(.system(size: 12, weight: .medium)).foregroundStyle(.tertiary)
                Text(title).font(.system(size: 17, weight: .bold))
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                HStack(spacing: 6) { GlyphView(glyph: .add, size: 11); Text("Add") }.font(.system(size: 12, weight: .semibold))
            }
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading)
            .glassCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.flat)
    }
}

struct AddGameMenu: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button {
            popUpMenu(Self.choices(model))
        } label: {
            HStack(spacing: 6) { GlyphView(glyph: .add, size: 11, weight: 2); Text("Add Game") }
        }
        .buttonStyle(PrimaryCapsule())
        .controlSize(.small)
        .fixedSize()
    }

    @MainActor static func choices(_ model: AppModel) -> [MenuChoice] {
        [
            MenuChoice(title: "Add Installed Game Folder…") { model.addingApp = false; model.pendingAdd = AppModel.chooseFolder(prompt: "Add Game") },
            MenuChoice(title: "Install from Setup File or Package…", enabled: model.hasGameEngine && model.setupInstallStatus == nil) {
                model.pendingSetup = AppModel.chooseFile(types: InstallGameSheet.fileTypes, prompt: "Choose")
            },
            MenuChoice(title: "Install from Steam, Epic or Another Store…") { model.sheet = .storeGame },
            MenuChoice(title: "Add Windows App…", separatorBefore: true) {
                model.addingApp = true; model.pendingAdd = AppModel.chooseFolder(prompt: "Add App")
            },
        ]
    }
}

/// The one thing to do before games run, done where the person is: the library, or a game's page. The button
/// installs Rosetta 2 (if missing), the game engine and the Windows components, and the card shows the progress.
/// Nothing here opens the Setup page.
struct WelcomeCard: View {
    @EnvironmentObject var model: AppModel
    /// On a game's page: no app icon, and the words are about this game.
    var onGamePage = false

    var body: some View {
        let progress = model.setupProgress
        let failure = model.setupFailure
        HStack(alignment: .center, spacing: 20) {
            if !onGamePage {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 64, height: 64)
            }
            VStack(alignment: .leading, spacing: 6) {
                Kicker(text: progress != nil ? "Installing" : "First, one download")
                Text(onGamePage ? "Install the game engine to play" : "Welcome to Alloy")
                    .font(.system(size: onGamePage ? 18 : 22, weight: .heavy))
                if let progress {
                    Group {
                        if let fraction = progress.fraction { ProgressView(value: fraction) } else { ProgressView().progressViewStyle(.linear) }
                    }
                    .frame(maxWidth: 420)
                    Text(progress.status).font(.callout).foregroundStyle(.secondary)
                    Text("You can keep using Alloy. Play works when this finishes.").font(.callout).foregroundStyle(.tertiary)
                } else {
                    Text(onGamePage
                         ? "One download, right here. Then press Play: Alloy picks the fastest graphics and installs what the game needs."
                         : "Install the game engine once (one download), then add your Windows games and press Play. Alloy picks the fastest graphics and installs what each game needs.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let failure {
                        Label { Text(failure) } icon: { Icon("exclamationmark.triangle.fill") }
                            .font(.callout).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                    }
                    if model.setupNeedsRosetta {
                        HStack(spacing: 6) {
                            Text("Includes Rosetta 2, Apple software. Installing it means you accept Apple's licence for it.")
                            Button("Read Apple's licence") { NSWorkspace.shared.open(Rosetta.licenceURL) }
                                .buttonStyle(.flat).foregroundStyle(Theme.accentAlt)
                        }
                        .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            if progress == nil {
                Button(failure != nil ? "Try Again" : model.setupNeedsRosetta ? "Agree and Install" : "Install") { model.installEverything() }
                    .primaryAction(Theme.accent)
            }
        }
        .padding(onGamePage ? 18 : 22)
        .glassCard(cornerRadius: onGamePage ? 20 : 24)
        .onAppear { if model.manifest == nil, model.settings.componentsURL != nil { model.loadManifest() } }
    }
}

struct ArtworkView: View {
    let url: URL?
    let name: String
    /// Off where the game's name is already shown large over the artwork.
    var showsInitials = true
    /// Shown instead of initials, for store apps.
    var symbol: String? = nil

    var body: some View {
        ZStack {
            if let url, let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: Self.tone(for: name), startPoint: .topLeading, endPoint: .bottomTrailing)
                if showsInitials {
                    if let symbol {
                        Icon(symbol).font(.system(size: 46, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                    } else {
                        Text(initials).font(.system(size: 42, weight: .heavy)).foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
        }
        .clipped()
    }

    var initials: String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }

    /// Graphite, slate and stone greys, picked from the name so a game keeps its look between launches.
    static let tones: [[Color]] = [
        [Color(white: 0.52), Color(white: 0.08)],
        [Color(white: 0.42), Color(white: 0.06)],
        [Color(red: 0.44, green: 0.47, blue: 0.52), Color(white: 0.07)],
        [Color(white: 0.34), Color(white: 0.04)],
        [Color(red: 0.50, green: 0.48, blue: 0.46), Color(white: 0.07)],
    ]

    static func tone(for name: String) -> [Color] {
        tones[name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % tones.count]
    }
}

// MARK: - Add game

struct AddGameSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    /// A dropped or chosen folder, or a game's .exe (its folder is used and the file preselected).
    var initial: URL? = nil
    /// Adding a Windows app rather than a game.
    var isApp = false
    @State private var folder: URL?
    @State private var preferredExe: String?
    @State private var candidates: [ExecutableScanner.Candidate] = []
    @State private var selectedExe: String?
    @State private var name = ""
    @State private var prefixChoice: PrefixChoice = .new
    @State private var scanning = false
    @State private var showAdvanced = false

    enum PrefixChoice: Hashable {
        case new, existing(UUID)
        var existingID: UUID? { if case .existing(let id) = self { return id }; return nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isApp ? "Add a Windows App" : "Add a Windows Game").font(.title2.bold())
            Text(isApp ? "Choose the folder the app is installed in. Alloy finds the program to start and gives it its own environment. Many Windows apps work; some, especially ones that need drivers or Microsoft services, don't."
                       : "Choose the folder the game is installed in. Alloy finds the program to start and sets up everything else.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(folder.map { LogRedactor.redact($0.path) } ?? "No folder selected")
                    .foregroundStyle(folder == nil ? .secondary : .primary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Choose Folder…") { pickFolder() }
            }
            if scanning { ProgressView("Scanning for executables…") }
            if folder != nil && !scanning {
                Text("Main executable").font(.headline)
                if candidates.isEmpty {
                    Text("No .exe files found in this folder.").foregroundStyle(Theme.warning)
                } else {
                    List(candidates, id: \.relativePath, selection: $selectedExe) { c in
                        HStack {
                            Text(c.relativePath).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(c.machine?.rawValue ?? "Not a valid PE").font(.callout)
                                .foregroundStyle(c.machine?.isSupportedByWineOnMac == true ? Color.secondary : Theme.danger)
                        }
                        .tag(c.relativePath)
                    }
                    .frame(height: 180)
                    Text("The top entry is Alloy’s best guess. For Unreal Engine games, the launcher in the game’s root folder is usually right.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                TextField("Name", text: $name)
                if let selectedExe, GameNaming.looksLikeInstaller(URL(fileURLWithPath: selectedExe).lastPathComponent), let folder {
                    // A setup program added as a game runs the setup every time and the installed game never shows up
                    // (a World of Warships installer added as "PC Games", 16 Dec).
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Label { Text("This looks like a setup program, not the game itself. Install it instead, and Alloy adds the game it installs.") } icon: { Icon("exclamationmark.circle") }
                            .font(.callout).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Install It Instead") {
                            let setup = folder.appendingPathComponent(selectedExe)
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { model.pendingSetup = setup }
                        }.secondaryAction()
                    }
                }
                if !isApp, let selectedExe, let folder, SteamLibrary.isInSteamLibrary(folder.appendingPathComponent(selectedExe)) {
                    // The most common reason a game closed at once in the reports: a Steam game from another app's
                    // bottle, added by its program, started with no Steam beside it.
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Label { Text("This is a Steam game. Most Steam games close within seconds unless Steam is running beside them. Alloy can add it to Steam in Alloy instead, without downloading it again.") } icon: { Icon("exclamationmark.circle") }
                            .font(.callout).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Use Steam in Alloy…") {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { model.sheet = .storeGame }
                        }.secondaryAction()
                    }
                }
                Disclosure(title: "Advanced", isExpanded: $showAdvanced, font: .body) {
                    GlassPicker("Environment", selection: $prefixChoice) {
                        Text("Create a new environment for this game").tag(PrefixChoice.new)
                        ForEach(model.ownPrefixes) { Text($0.name).tag(PrefixChoice.existing($0.id)) }
                    }
                    .padding(.top, 6)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") { add() }
                    .keyboardShortcut(.defaultAction)
                    .primaryAction(Theme.accent)
                    .disabled(folder == nil || selectedExe == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 620)
        .onAppear {
            guard folder == nil, let initial else { return }
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: initial.path, isDirectory: &isFolder)
            if isFolder.boolValue { use(initial) } else {
                // The game's folder, not the program's own when that is only bin/x64_dx12 (GameNaming.gameFolder).
                let home = GameNaming.gameFolder(forProgram: initial)
                preferredExe = home.relativePath
                use(home.folder)
            }
        }
    }

    func pickFolder() {
        guard let url = AppModel.chooseFolder(prompt: "Select Game Folder") else { return }
        use(url)
    }

    func use(_ url: URL) {
        folder = url
        // Not the folder's own name when that is only "x64_dx12", "Win64" or "PC Games" (GameNaming).
        name = GameNaming.suggestedName(folder: url, executable: preferredExe)
        scanning = true
        Task.detached {
            let found = ExecutableScanner.scan(folder: url)
            await MainActor.run {
                candidates = found
                selectedExe = found.first(where: { $0.relativePath.caseInsensitiveCompare(preferredExe ?? "") == .orderedSame })?.relativePath
                    ?? found.first(where: { $0.score >= 0 })?.relativePath ?? found.first?.relativePath
                // A folder many things share (Downloads, Games) is no name: the program found in it names the game.
                if preferredExe == nil, folder == url, name == GameNaming.suggestedName(folder: url), let exe = selectedExe {
                    name = GameNaming.suggestedName(folder: url, executable: (exe as NSString).lastPathComponent)
                }
                scanning = false
            }
        }
    }

    func add() {
        guard let folder, let exe = selectedExe else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        var game = Game(name: trimmed, folder: folder, executableRelativePath: exe, artwork: ArtworkFinder.find(in: folder))
        let choice = model.graphicsDefault(for: game, existingPrefixID: prefixChoice.existingID)
        switch prefixChoice {
        case .new: game.prefixID = model.createPrefix(name: trimmed, runtime: choice.runtime)?.id
        case .existing(let id): game.prefixID = id
        }
        game.graphics.backend = choice.backend
        game.graphics.forceDX11 = choice.forceDX11
        game.graphics.dlss = isApp ? false : choice.dlss
        game.isApp = isApp
        game.notes = game.notes.isEmpty ? "Graphics default: \(choice.reason)" : game.notes
        model.add(game)
        dismiss()
    }
}

// MARK: - Install from a setup program

struct InstallGameSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    var initial: URL? = nil
    @State private var setup: URL?
    @State private var name = ""
    /// For an app package: what its manifest says, or why it can't be installed.
    @State private var package: Result<AppPackage.Info, Error>?
    @State private var reading = false
    @State private var isApp = true
    @State private var trusted = false

    static let fileTypes = ["exe", "msi"] + AppPackage.fileExtensions

    var isPackage: Bool { setup.map(AppPackage.isPackage) ?? false }
    var packageInfo: AppPackage.Info? { if case .success(let info)? = package { return info }; return nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Install a Windows Game or App").font(.title2.bold())
            Text("For games that come as a setup program (setup.exe or .msi), such as offline installers, and for apps that developers hand out as .msix or .appx packages. Alloy makes a new environment, installs it there and adds it to your library.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(setup.map { LogRedactor.redact($0.path) } ?? "No file selected")
                    .foregroundStyle(setup == nil ? .secondary : .primary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Choose File…") {
                    if let url = AppModel.chooseFile(types: Self.fileTypes, prompt: "Choose") { use(url) }
                }
            }
            if !isPackage || packageInfo != nil {
                TextField(isPackage ? "Name" : "Game name", text: $name)
            }
            if isPackage {
                packageDetails
            } else {
                Label { Text("The setup runs with your user permissions, never as administrator. Only install software you trust. When it asks where to install, keep the folder it suggests.") } icon: { Icon("exclamationmark.shield") }.font(.callout).foregroundStyle(Theme.warning)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Install") {
                    let trimmed = name.trimmingCharacters(in: .whitespaces)
                    if let setup {
                        if let info = packageInfo { model.installPackage(from: setup, info: info, name: trimmed, isApp: isApp) }
                        else if !isPackage { model.installGame(from: setup, name: trimmed) }
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .primaryAction(Theme.accent)
                .disabled(setup == nil || name.trimmingCharacters(in: .whitespaces).isEmpty || !model.hasGameEngine
                          || (isPackage && (packageInfo == nil || !trusted)))
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear { if setup == nil, let initial { use(initial) } }
    }

    @ViewBuilder private var packageDetails: some View {
        if reading {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading the package…").foregroundStyle(.secondary) }
        } else if case .failure(let error)? = package {
            Label { Text(error.localizedDescription).fixedSize(horizontal: false, vertical: true) } icon: { Icon(.alert) }
                .font(.callout).foregroundStyle(Theme.warning)
        } else if let info = packageInfo {
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Publisher", value: info.publisher)
                LabeledContent("Version", value: info.version)
                LabeledContent("Program", value: (info.executable as NSString).lastPathComponent)
                Picker("Add to", selection: $isApp) {
                    Text("Apps").tag(true)
                    Text("Games").tag(false)
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            .font(.callout)
            VStack(alignment: .leading, spacing: 6) {
                Text("Alloy unpacks the program and adds it; nothing runs until you start it. Alloy can't check the package's signature, so the publisher shown is what the package says about itself. Some packaged apps rely on Windows features Wine doesn't have and may not start.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !info.dependencies.isEmpty {
                    Text("It also asks for: \(info.dependencies.joined(separator: ", ")). If it doesn't start, a missing Microsoft package may be why.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Toggle("I trust where this package comes from", isOn: $trusted)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.warning.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.warning.opacity(0.35)))
        }
    }

    func use(_ url: URL) {
        setup = url
        trusted = false
        package = nil
        guard AppPackage.isPackage(url) else {
            name = GameInstaller.suggestedName(for: url)
            return
        }
        name = ""
        reading = true
        Task.detached {
            let result = Result { try AppPackage.inspect(url) }
            await MainActor.run {
                guard setup == url else { return }
                package = result
                reading = false
                if case .success(let info) = result { name = info.displayName }
            }
        }
    }
}
