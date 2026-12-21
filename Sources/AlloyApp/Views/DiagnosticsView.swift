import AppKit
import SwiftUI
import AlloyCore

struct DiagnosticsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Diagnostics", subtitle: "Logs and troubleshooting") {
                HStack {
                    GamePicker()
                    Button("Open Logs Folder") {
                        try? FileManager.default.createDirectory(at: model.logsDirectory, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(model.logsDirectory)
                    }
                }
            }
            Text("Nothing leaves your Mac unless you send it.")
                .font(.callout).foregroundStyle(.secondary)
                .padding(.horizontal, 28).padding(.bottom, 10)
            if let game = model.game(model.selectedGameID) {
                let runtime = model.runtime(for: game)
                let prefix = model.prefix(game.prefixID)
                let findings = model.findings[game.id] ?? DiagnosticService.preflight(game: game, runtime: runtime, prefix: prefix)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Panel("Summary") {
                            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                                GridRow { Text("Result").foregroundStyle(.secondary); StatusPill(state: model.state(of: game.id)) }
                                GridRow { Text("Runtime").foregroundStyle(.secondary); Text(runtime?.displayName ?? "None") }
                                GridRow { Text("Environment").foregroundStyle(.secondary); Text(prefix?.name ?? "None") }
                                GridRow { Text("Graphics").foregroundStyle(.secondary); Text("\(game.graphics.backend.displayName(on: model.runtime(for: game))) (requested)") }
                            }
                        }
                        Panel("Findings") {
                            if findings.isEmpty {
                                Label { Text("No problems detected") } icon: { Icon("checkmark.seal.fill") }.foregroundStyle(Theme.accent)
                            }
                            ForEach(findings) { FindingRow(finding: $0.offering(fixes: model.fixes(for: $0, game: game).count)); Divider() }
                        }
                        SendDiagnosticsCard(game: game).id(game.id)
                        Panel("Last session log") {
                            GameLogConsole(store: model.logStore, gameID: game.id).frame(height: 320)
                        }
                        HStack {
                            if model.state(of: game.id).isRunning {
                                Button { model.saveThreadBacktraces(game) } label: {
                                    Label { Text("Save Thread Backtraces") } icon: { Icon("list.bullet.indent") }
                                }
                                .help("For a game that has stopped responding: saves where each of its threads is waiting to the Logs folder.")
                            }
                            Spacer()
                            Button {
                                if let url = AppModel.chooseSaveLocation(name: "Alloy-\(game.name)-report.md") {
                                    model.exportReport(for: game, to: url)
                                }
                            } label: { Label { Text("Export Diagnostic Report…") } icon: { Icon("square.and.arrow.up") } }
                            .primaryAction(Theme.accent)
                        }
                        Text("Reports redact your home folder path and credential-looking values. Review before sharing.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(28)
                }
            } else {
                EmptyStateView(symbol: "stethoscope", title: "Select a game",
                               message: "Pick a game to see its last launch result, detected problems and log.")
            }
        }
    }
}

/// After the checks: whether to send the details to Flake so the developers can fix the problem.
private struct SendDiagnosticsCard: View {
    @EnvironmentObject var model: AppModel
    let game: Game
    @State private var note = ""
    @State private var hidden = false
    @State private var preview: String?
    @State private var confirmingCheckedRun = false

    var body: some View {
        if !hidden {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    Icon(.export).font(.title3).frame(width: 26)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Send these details to Alloy?").font(.headline)
                        Text("Flake can reply to you here in Alloy, under Messages.")
                            .font(.callout).foregroundStyle(.secondary)
                        Text("Sends your Mac's model and macOS version, Alloy's version, this game's settings, engine, findings and logs to support@flake.co.in, with a random key that lets only this Mac read Flake's replies. Your name and home folder are left out. Preview shows all of it.")
                            .font(.callout).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                if model.settings.sendAdvancedDiagnostics {
                    // Said here too: with the switch on, Send carries far more than the lines above describe.
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Advanced diagnostics is on").font(.callout.weight(.semibold))
                            Text("This report also carries the complete logs of the game's recent runs, the names and sizes of the files in its folder, and every setting. Preview shows all of it. Turn it off in Settings.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        Button("Run Once With Checks…") { confirmingCheckedRun = true }
                            .secondaryAction()
                            .disabled(model.state(of: game.id).isRunning)
                            .help(AdvancedDiagnostics.checkedRunExplanation)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.accent.opacity(0.25)))
                    .alert("Run \(game.name) once with checks?", isPresented: $confirmingCheckedRun) {
                        Button("Run and Send") { model.runWithChecks(game) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(AdvancedDiagnostics.checkedRunExplanation)
                    }
                }
                switch model.diagnosticsSent[game.id] {
                case .sending?:
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Sending…").font(.callout) }
                case .sent?:
                    Label { Text("Sent. Thanks! If Flake replies, you'll find it under Messages.") } icon: { Icon(.check) }
                        .font(.callout).foregroundStyle(Theme.success)
                case .failed(let reason)?:
                    HStack {
                        Text(reason).font(.callout).foregroundStyle(Theme.warning)
                        Spacer()
                        Button("Email Instead") { model.emailDiagnostics(for: game, note: note) }.secondaryAction()
                        Button("Try Again") { model.sendDiagnostics(for: game, note: note, sentBy: .player) }.primaryAction()
                    }
                case nil:
                    TextField("What happened? (optional)", text: $note, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.plain)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
                    HStack {
                        Button("Not Now") { withAnimation(.snappy) { hidden = true } }.secondaryAction()
                        Spacer()
                        Button("Preview") {
                            if model.settings.sendAdvancedDiagnostics {
                                // Everything that would be sent, read off the main thread.
                                Task {
                                    let body = await model.advancedSupportReport(for: game, note: note, checkedRun: false).body
                                    // A report of this size is too much text for the window to lay out at once.
                                    let shown = 150_000
                                    preview = body.count > shown
                                        ? String(body.prefix(shown)) + "\n\n[… \(body.count - shown) more characters are sent too: the rest of the file list and the complete logs. Export Diagnostic Report… does not include them; they are only in what is sent.]"
                                        : body
                                }
                            } else {
                                preview = model.supportReport(for: game, note: note).body
                            }
                        }.secondaryAction()
                        Button("Send to Alloy") { model.sendDiagnostics(for: game, note: note, sentBy: .player) }.primaryAction()
                    }
                }
            }
            .padding(20)
            .glassCard()
            .sheet(isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } })) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("What Alloy sends").font(.title3.bold())
                    ScrollView {
                        Text(preview ?? "").font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 420)
                    HStack { Spacer(); Button("Done") { preview = nil }.keyboardShortcut(.defaultAction).primaryAction() }
                }
                .padding(24).frame(width: 640)
            }
        }
    }
}
