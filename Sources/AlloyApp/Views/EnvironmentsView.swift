import AppKit
import SwiftUI
import AlloyCore

/// Every environment and game engine on this Mac. Nothing is set up here: games set up their own environment when
/// they first start, and the game page switches engines and graphics.
struct EnvironmentsView: View {
    @EnvironmentObject var model: AppModel
    @State private var prefixToTrash: WinePrefix?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "Environments", subtitle: "\(model.ownPrefixes.count) environments · \(model.runtimes.count) engines") {
                    Button { model.refreshRuntimes(); model.refreshPrefixes() } label: { Label { Text("Rescan") } icon: { Icon("arrow.clockwise") } }
                        .secondaryAction()
                }
                .padding(.horizontal, -28)

                Text("Every game runs in an environment: its own Windows setup with a C: drive, registry and saves. Alloy makes and sets them up by itself when you add or start a game, so you rarely need this page. Use the ⋯ button on a row to open its folder, run Windows tools or move it to the Trash.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                if let id = model.backingUpSaves {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Backing up the game saves in \(model.prefix(id)?.name ?? "the environment")…")
                    }
                }

                Panel("Environments") {
                    if model.ownPrefixes.isEmpty {
                        Text("None yet. Each game gets one when you add it.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(model.ownPrefixes.enumerated()), id: \.element.id) { index, prefix in
                        if index > 0 { Divider() }
                        PrefixRow(prefix: prefix, onTrash: { prefixToTrash = prefix })
                    }
                }

                Panel("Game engines") {
                    if model.runtimes.isEmpty {
                        Text("None installed. Setup installs the game engine.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(model.runtimes.enumerated()), id: \.element.id) { index, runtime in
                        if index > 0 { Divider() }
                        RuntimeRow(runtime: runtime)
                    }
                }
            }
            .padding(28)
        }
        .confirmationDialog("Move \(prefixToTrash?.name ?? "") to the Trash?",
                            isPresented: Binding(get: { prefixToTrash != nil }, set: { if !$0 { prefixToTrash = nil } })) {
            Button("Move to Trash", role: .destructive) {
                if let p = prefixToTrash { model.trashPrefix(p) }
                prefixToTrash = nil
            }
        } message: {
            Text("Programs and saves installed inside this environment go with it. You can restore it from the Trash. Game folders you added are not affected.")
        }
    }
}

struct RuntimeRow: View {
    @EnvironmentObject var model: AppModel
    let runtime: WineRuntime

    var body: some View {
        let caps = model.backend.capabilities(of: runtime)
        let replaced = model.replacedEngines.contains(runtime)
        // "Alloy Game Engine (DXMT 0.80) · build 10 · Wine 11.0": the name in bold, the rest on one line under it.
        let parts = runtime.displayName.components(separatedBy: " · ")
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(parts[0]).font(.headline)
                    if parts.count > 1 {
                        Text(parts.dropFirst().joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                    }
                }
                // Only a chosen default: with "Best for each game" each new game gets the engine that suits it.
                if model.settings.defaultRuntimeID == runtime.id {
                    Tag(text: "Default")
                }
                if replaced { Tag(text: "Older build", color: Theme.warning) }
                Spacer()
                Button { NSWorkspace.shared.activateFileViewerSelecting([runtime.root]) } label: { Text("Reveal") }.secondaryAction()
            }
            FlowLayout(spacing: 6) {
                ForEach(GraphicsBackendKind.allCases.filter { caps.status(of: $0).isUsable }) { kind in
                    Tag(text: kind.shortName, color: .secondary).help("\(kind.displayName): \(kind.directXVersions)")
                }
            }
            Text(LogRedactor.redact(runtime.wineBinary.path)).font(.callout).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
        }
        .padding(.vertical, 6)
    }
}

/// A small label in a capsule.
struct Tag: View {
    let text: String
    var color: Color = Theme.accent
    var body: some View {
        Text(text).font(.system(size: 12, weight: .semibold)).lineLimit(1).fixedSize().padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.16))).foregroundStyle(color)
    }
}

struct PrefixRow: View {
    @EnvironmentObject var model: AppModel
    let prefix: WinePrefix
    let onTrash: () -> Void
    @State private var confirmVisualCpp = false

    var body: some View {
        let state = model.state(of: prefix.id)
        let initialized = prefix.isInitialized()
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(prefix.name).font(.headline)
                Text(prefix.architecture).font(.callout).foregroundStyle(.secondary)
                if PrefixManager.hasDXVKInstalled(prefix) { CapabilityTag(status: .experimental("DXVK")).overlay(Text("")) }
                Spacer()
                if state.isRunning || model.settingUp.contains(prefix.id) {
                    ProgressView().controlSize(.small)
                    Text(model.settingUp.contains(prefix.id) ? "Setting up…" : "Working…").font(.callout)
                }
                Button {
                    let hasDXVK = PrefixManager.hasDXVKInstalled(prefix)
                    popUpMenu([
                        MenuChoice(title: "Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([prefix.path]) },
                        MenuChoice(title: "Stop all programs in this environment") { model.stopAll(in: prefix) },
                    ] + model.environmentMenu(for: prefix).enumerated().map { index, choice in
                        var choice = choice; choice.separatorBefore = index == 0; return choice
                    } + [
                        hasDXVK
                            ? MenuChoice(title: "Remove DXVK (restore original DLLs)", separatorBefore: true) { model.uninstallDXVK(from: prefix) }
                            : MenuChoice(title: "Install DXVK-macOS DLLs…", enabled: initialized, separatorBefore: true) { model.installDXVK(into: prefix) },
                        MenuChoice(title: "Install Visual C++ Runtime…",
                                   enabled: initialized && model.visualCppVersion(in: prefix) == nil && model.componentStatus[prefix.id] == nil) { confirmVisualCpp = true },
                        MenuChoice(title: "Move to Trash…", destructive: true, separatorBefore: true, action: onTrash),
                    ])
                } label: { GlyphView(glyph: .more, size: 15) }
                .buttonStyle(GlassCircle(size: 30))
                .help("More")
            }
            Text([model.runtimes.first { $0.id == prefix.runtimeID }?.displayName,
                  initialized ? nil : "Set up when a game first starts in it"].compactMap { $0 }.joined(separator: " · "))
                .font(.callout).foregroundStyle(.secondary)
            if let status = model.componentStatus[prefix.id] {
                Text(status).font(.callout).foregroundStyle(.secondary)
            } else if let version = model.visualCppVersion(in: prefix) {
                Text("Visual C++ runtime \(version)").font(.callout).foregroundStyle(.secondary)
            }
            let users = model.games.filter { $0.prefixID == prefix.id }.map(\.name)
            Text(users.isEmpty ? "Not used by any game" : "Used by \(users.joined(separator: ", "))")
                .font(.callout).foregroundStyle(users.isEmpty ? .tertiary : .secondary)
            if model.engineUpdate(for: prefix) != nil {
                HStack {
                    Text("Runs on an older game engine. Updating keeps its games, saves and settings.")
                        .font(.callout).foregroundStyle(Theme.warning)
                    Button("Update Game Engine") { model.moveToNewestEngine(prefix) }.controlSize(.small)
                }
            }
            if case .exited(let code) = state, code != 0 {
                Text("Last operation exited with code \(code). See Diagnostics.").font(.callout).foregroundStyle(Theme.danger)
            }
        }
        .sheet(isPresented: $confirmVisualCpp) {
            VStack(alignment: .leading, spacing: 14) {
                VisualCppRow(prefix: prefix)
                HStack { Spacer(); Button("Done") { confirmVisualCpp = false }.keyboardShortcut(.defaultAction).primaryAction() }
            }
            .padding(24).frame(width: 520)
        }
    }
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
