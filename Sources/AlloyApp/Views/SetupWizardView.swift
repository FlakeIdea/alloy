import AppKit
import SwiftUI
import AlloyCore

/// The setup wizard: Welcome, Terms, Install (the Mac check, Rosetta 2, the game engine and the Windows components,
/// with one button) and Ready. First launch starts at Welcome; after the .pkg installer (which showed the terms) and
/// from Setup it starts at Install. Until the terms are accepted it can only be left by agreeing or quitting.
struct SetupWizardPanel: View {
    @EnvironmentObject var model: AppModel
    @State private var page: WizardPage
    /// The room the window leaves for the panel: the terms page grows into it, so they are read at a comfortable size.
    let room: CGSize

    init(start: WizardPage, room: CGSize = CGSize(width: 680, height: 620)) {
        _page = State(initialValue: start)
        self.room = room
    }

    /// 680 × 620 for the short pages; the terms take as much of the window as reads well.
    private var size: CGSize {
        guard page == .terms else { return CGSize(width: 680, height: 620) }
        return CGSize(width: max(680, min(940, room.width - 80)), height: max(620, min(920, room.height - 56)))
    }

    var body: some View {
        VStack(spacing: 0) {
            WizardSteps(current: page)
                .padding(.top, 26).padding(.bottom, 18)
                .frame(maxWidth: .infinity)
            Rectangle().fill(.white.opacity(0.06)).frame(height: 1)
            Group {
                switch page {
                case .welcome: welcome
                case .terms: terms
                case .location: location
                case .install: install
                case .done: done
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Rectangle().fill(.white.opacity(0.06)).frame(height: 1)
            footer.controlSize(.large).padding(.horizontal, 24).padding(.vertical, 20)
        }
        .frame(width: size.width, height: size.height)
        .onAppear {
            model.refreshSetupStates()
            if model.manifest == nil, model.settings.componentsURL != nil { model.loadManifest() }
        }
    }

    // MARK: Pages

    var welcome: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
            Text("Welcome to Alloy").font(.display(40))
            MadeByFlake(size: 12)
            Text("Alloy runs Windows games on your Mac. Setup takes a few minutes: read the terms, then one button "
                 + "installs the game engine and the Windows parts games need.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 470).padding(.top, 8)
            Text("Alloy never moves or changes your game files, and nothing runs until you press Play.")
                .font(.callout).foregroundStyle(.tertiary).multilineTextAlignment(.center)
                .frame(maxWidth: 470)
        }
        .padding(32)
        .padding(.top, 12)
    }

    var terms: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.acceptedOlderTerms ? "Our terms and privacy policy have changed" : Terms.title).font(.display(30))
                Text("Version \(Terms.version), last updated \(Terms.updated)").font(.system(size: 15)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 36).padding(.top, 24).padding(.bottom, 14)
            // What changed and the terms scroll together, at reading size: the box used to take the whole page and
            // leave the terms a strip two lines high.
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if model.acceptedOlderTerms {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("What changed").font(.system(size: 18, weight: .bold))
                            ForEach(Terms.changes, id: \.self) {
                                Text($0).font(.system(size: 16)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                            }
                            Toggle(isOn: Binding(
                                get: { model.settings.sendDiagnosticsWhenGamesRunBadly },
                                set: { model.settings.sendDiagnosticsWhenGamesRunBadly = $0; model.saveSettings() })) {
                                Text("Send diagnostics to Flake when a game doesn't run well").font(.system(size: 16))
                            }
                            .padding(.top, 4)
                        }
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 16).fill(.white.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.1)))
                    }
                    TermsText(reading: true)
                }
                .padding(.horizontal, 36).padding(.top, 4).padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// Where games and their Windows files are kept: a page of its own, before anything is installed, so someone
    /// short on space picks an external drive first. It can be changed later in Settings › Locations.
    var location: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Where should games be kept?").font(.title2.bold())
                Text("Games that stores install, and each game’s Windows files and saves, go here. They take the most space, often 50 GB or more a game.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .center, spacing: 14) {
                Icon("square.and.arrow.down").font(.title).foregroundStyle(Theme.gradient).frame(width: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.storageSummary).font(.headline)
                    Text(model.settings.prefixStorageLocation.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(.callout).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                }
                Spacer()
                Button("Choose Another Place…") {
                    if let dir = AppModel.chooseFolder(prompt: "Keep Games Here") { model.planEnvironmentMove(to: dir) }
                }
                .buttonStyle(GlassCapsule(height: 32))
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08)))
            VStack(alignment: .leading, spacing: 10) {
                numbered(1, "This Mac is the default", "Nothing to do: press Continue.")
                numbered(2, "An external drive or another folder", "Choose it here. The drive must be Mac formatted (APFS or Mac OS Extended) and connected whenever you play.")
                numbered(3, "You can change it later", "Settings › Locations moves everything; a game’s page has Move for one game. Alloy checks a drive’s speed and warns about slow ones.")
            }
            HStack(alignment: .center, spacing: 14) {
                Icon("cpu").font(.title).foregroundStyle(Theme.gradient).frame(width: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Alloy’s game engine (about 1 GB)").font(.headline)
                    Text(model.engineLocationSummary + " Best left on this Mac: on another drive, no game starts without that drive.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    EngineMoveProgress()
                }
                Spacer()
                Button("Choose Another Place…") { model.chooseEngineFolder() }
                    .buttonStyle(GlassCapsule(height: 32)).disabled(model.engineMove != nil)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08)))
            .modifier(EngineMoveQuestion())
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28).padding(.vertical, 22)
    }

    var install: some View {
        let states = model.setupStates
        // The list scrolls when it is taller than the sheet (long texts, large text sizes), so the steps above and
        // the buttons below always keep their place; what the person must see (diagnostics, the licence) stays put.
        return VStack(alignment: .leading, spacing: 14) {
          ScrollView {
           VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(allDone ? "Everything is installed" : "Install what games need").font(.title2.bold())
                Text(allDone ? "Your Mac is ready for Windows games." : "One click installs everything below. Already installed items are skipped.")
                    .foregroundStyle(.secondary)
            }
            ForEach(SetupRunner.Step.allCases) { step in
                SetupStepRow(step: step, state: states[step] ?? .waiting, detail: detail(for: step))
            }
           }
           .frame(maxWidth: .infinity, alignment: .leading)
          }
          .scrollBounceBehavior(.basedOnSize)
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Send diagnostics to Flake when a game doesn't run well", isOn: Binding(
                    get: { model.settings.sendDiagnosticsWhenGamesRunBadly },
                    set: { model.settings.sendDiagnosticsWhenGamesRunBadly = $0; model.saveSettings() }))
                Text("When you answer that a game didn't run well, its diagnostic report goes with your answer, with your home folder path and passwords removed. You can change this in Settings.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if needsRosetta && !macFailed {
                HStack(spacing: 6) {
                    Text("Rosetta 2 is Apple software. Installing it means you accept Apple's licence for it.")
                    Button("Read Apple's licence") { NSWorkspace.shared.open(Rosetta.licenceURL) }
                        .buttonStyle(.flat).foregroundStyle(Theme.accentAlt)
                }
                .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 20)
    }

    var done: some View {
        VStack(spacing: 16) {
            Icon("checkmark").font(.system(size: 30, weight: .bold)).foregroundStyle(Theme.onFill)
                .frame(width: 68, height: 68).background(Circle().fill(Theme.fill))
            Text("You're ready to play").font(.display(40))
            VStack(alignment: .leading, spacing: 16) {
                numbered(1, "Add a game", "Games → Add Game, or drag a game's folder, .exe or setup file onto the Games page.")
                numbered(2, "Press Play", "The first start shows exactly which file will run.")
                numbered(3, "Pick a graphics mode", "Balanced suits most games. “Which should I choose?” on the game page explains the rest.")
            }
            .frame(maxWidth: 500)
            .padding(.top, 10)
        }
        .padding(32)
    }

    func numbered(_ n: Int, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(n)").font(.headline.monospacedDigit()).foregroundStyle(Theme.onFill)
                .frame(width: 30, height: 30).background(Circle().fill(Theme.fill))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Buttons

    @ViewBuilder var footer: some View {
        HStack {
            switch page {
            case .welcome:
                if !model.termsAccepted { Button("Quit") { NSApplication.shared.terminate(nil) } }
                Spacer()
                Button("Continue") { page = model.termsAccepted ? .location : .terms }
                    .keyboardShortcut(.defaultAction).primaryAction()
            case .terms:
                Button("Back") { page = .welcome }
                Text("Choosing “Agree” means you accept these terms.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                Button("Agree") {
                    let upgrading = model.acceptedOlderTerms
                    model.acceptTerms()
                    // Someone updating Alloy who already has everything installed goes straight back to their games.
                    if upgrading && allDone { model.sheet = nil } else { page = .location }
                }
                    .keyboardShortcut(.defaultAction).primaryAction()
            case .location:
                Button("Back") { page = .welcome }
                Spacer()
                Button("Continue") { page = .install }.keyboardShortcut(.defaultAction).primaryAction()
            case .install:
                if model.runningSetup {
                    Text("Setup keeps going if you hide this. The Setup tab shows its progress.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Hide") { model.sheet = nil }
                } else if allDone {
                    Spacer()
                    Button("Continue") { page = .done }.keyboardShortcut(.defaultAction).primaryAction()
                } else {
                    Spacer()
                    Button("Later") { model.sheet = nil }
                    Button(needsRosetta ? "Agree and Install Everything" : "Install Everything") { model.installEverything() }
                        .keyboardShortcut(.defaultAction).primaryAction().disabled(macFailed)
                }
            case .done:
                Spacer()
                Button("Graphics Guide") { model.sheet = .guide }
                Button("Start Playing") { model.sheet = nil; model.selection = .library }
                    .keyboardShortcut(.defaultAction).primaryAction()
            }
        }
    }

    // MARK: State

    var macFailed: Bool { if case .failed = model.setupStates[.mac] { true } else { false } }
    var allDone: Bool { SetupRunner.Step.allCases.allSatisfy { model.setupStates[$0]?.isFinished == true } }
    var needsRosetta: Bool { !(model.setupStates[.rosetta]?.isFinished ?? false) }

    func detail(for step: SetupRunner.Step) -> String {
        switch step {
        case .mac:
            "Apple silicon, macOS 14 or later and \(SystemCheck.gigabytes(SystemCheck.requiredFreeBytes)) free."
        case .rosetta:
            "Apple's free translator. The game engine is built for Intel processors and runs through it."
        case .engine:
            "Wine with Alloy's engine for DirectX 10 and 11 games, experimental DirectX 12, video playback and MetalFX upscaling."
                + (model.manifest?.runtimes.first.map { " \(RuntimeInstaller.megabytes($0.downloadBytes)) download." } ?? "")
        case .components:
            "Visual C++ from Microsoft and .NET support from WineHQ, about \(ComponentDownloads.approximateMegabytes) MB. "
                + "Downloaded now and added to each game when it first starts."
        }
    }
}

/// The steps along the top of the wizard, drawn like the timeline on the Flake website: the line grows to the
/// current page and each circle fills in as it is reached.
private struct WizardSteps: View {
    let current: WizardPage

    var body: some View {
        TimelineSteps(stops: WizardPage.allCases.map { .init(id: $0.rawValue, label: $0.title) },
                      current: current.rawValue, ticks: true, dot: 16)
            .frame(width: 520)
    }
}

private struct SetupStepRow: View {
    let step: SetupRunner.Step
    let state: SetupRunner.State
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Icon(symbol).font(.title2).foregroundStyle(Theme.gradient).frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    badge
                }
                // Once a step is ready its result says what is there; the description of what would be installed
                // is left out, which also keeps the whole list on one page.
                if !isDone {
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                status
            }
        }
    }

    var isDone: Bool { if case .done(let text) = state { return !text.isEmpty } else { return false } }

    var title: String {
        switch step {
        case .mac: "This Mac"
        case .rosetta: "Rosetta 2"
        case .engine: "Game engine"
        case .components: "Windows components"
        }
    }

    var symbol: String {
        switch step {
        case .mac: "laptopcomputer"
        case .rosetta: "arrow.triangle.2.circlepath"
        case .engine: "bolt.fill"
        case .components: "puzzlepiece.extension.fill"
        }
    }

    @ViewBuilder var badge: some View {
        switch state {
        case .waiting: Label { Text("To install") } icon: { Icon("circle") }.foregroundStyle(.secondary)
        case .working: ProgressView().controlSize(.small)
        case .done: Label { Text("Ready") } icon: { Icon("checkmark.circle.fill") }.foregroundStyle(Theme.success)
        case .failed: Label { Text("Problem") } icon: { Icon("exclamationmark.triangle.fill") }.foregroundStyle(Theme.warning)
        case .skipped: Label { Text("Skipped") } icon: { Icon("minus.circle") }.foregroundStyle(.secondary)
        }
    }

    @ViewBuilder var status: some View {
        switch state {
        case .waiting: EmptyView()
        case .working(let text, let fraction):
            if let fraction { ProgressView(value: fraction) { Text(text).font(.callout) } } else { Text(text).font(.callout).foregroundStyle(.secondary) }
        case .done(let text): Text(text).font(.callout).foregroundStyle(Theme.success)
        case .failed(let text): Text(text).font(.callout).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
        case .skipped(let text): Text(text).font(.callout).foregroundStyle(.secondary)
        }
    }
}
