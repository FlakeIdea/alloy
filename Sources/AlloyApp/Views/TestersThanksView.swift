import AppKit
import SwiftUI
import AlloyCore

/// Over the whole window, once after the update, for people who used Alloy before it (`TestersThanks`): thanks for
/// testing the day-one engine, where the fixes are listed, and the invitation to try Alloy's engine again. Like the
/// setup wizard it is a panel over the dimmed window, not a sheet, so Alloy can still be quit from it.
struct TestersThanksOverlay: View {
    @EnvironmentObject var model: AppModel
    /// The games ticked to go back on Alloy's engine: all of the ones that can, until the person unticks one.
    @State private var chosen: Set<UUID> = []
    @State private var candidates: [Game] = []

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        ZStack {
            ZStack {
                Theme.canvas
                GraphiteBackdrop()
            }
            .ignoresSafeArea()
            panel
                .frame(width: 760)
                .background(Color(red: 0.085, green: 0.085, blue: 0.09).opacity(0.97), in: shape)
                .clipShape(shape)
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.04)],
                                                           startPoint: .top, endPoint: .bottom)))
                .shadow(color: .black.opacity(0.55), radius: 40, y: 16)
                .padding(.vertical, 24)
        }
        .onAppear {
            MainWindow.enlargeForReading()
            candidates = model.alloyEngineTrialCandidates
            chosen = Set(candidates.map(\.id))
        }
    }

    private var panel: some View {
        // As tall as what it says: a scroll view here took the whole window's height and left the panel half empty.
        // Only the list of games scrolls, when there are many.
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                thanks
                Rectangle().fill(.white.opacity(0.06)).frame(height: 1).padding(.vertical, 24)
                trial
            }
            .padding(.horizontal, 44).padding(.top, 38).padding(.bottom, 28)
            Rectangle().fill(.white.opacity(0.06)).frame(height: 1)
            footer.controlSize(.large).padding(.horizontal, 28).padding(.vertical, 20)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var thanks: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 16) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 84, height: 84)
                    .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
                VStack(alignment: .leading, spacing: 4) {
                    Text("ALLOY \(TestersThanks.version)").font(.system(size: 11, weight: .semibold)).tracking(1.2).foregroundStyle(.secondary)
                    Text(TestersThanks.title).font(.display(38)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, 4)
            ForEach(TestersThanks.paragraphs, id: \.self) { paragraph in
                Text(paragraph).font(.system(size: 17)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 14) {
                Button { NSWorkspace.shared.open(TestersThanks.noticeBoard) } label: {
                    Label { Text(TestersThanks.noticeBoardButton) } icon: { Icon(.export) }
                }
                .secondaryAction()
                .help("Opens the Alloy notice board on flake.co.in in your browser.")
                Spacer()
                Text("— \(TestersThanks.signature)").font(.system(size: 17, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.top, 4)
        }
    }

    private var trial: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(candidates.isEmpty ? TestersThanks.noTrialTitle : TestersThanks.trialTitle).font(.system(size: 22, weight: .bold))
            HStack(alignment: .center, spacing: 14) {
                GlyphView(glyph: .bolt, size: 20).foregroundStyle(Theme.gradient).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(TestersThanks.performanceTitle).font(.system(size: 17, weight: .semibold))
                    Text(TestersThanks.performanceText).font(.system(size: 15)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accent.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.accent.opacity(0.3)))
            Text(candidates.isEmpty ? TestersThanks.noTrialText : TestersThanks.trialText)
                .font(.system(size: 17)).lineSpacing(4).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !listed.isEmpty {
                let list = VStack(alignment: .leading, spacing: 10) {
                    ForEach(listed) { game in
                        if candidates.contains(where: { $0.id == game.id }) {
                            Toggle(isOn: Binding(get: { chosen.contains(game.id) },
                                                 set: { if $0 { chosen.insert(game.id) } else { chosen.remove(game.id) } })) {
                                HStack(spacing: 8) {
                                    Text(game.name).font(.system(size: 15))
                                    Text("now on \(game.graphics.backend.shortName)").font(.callout).foregroundStyle(.secondary)
                                }
                            }
                            .toggleStyle(.checkbox)
                        } else {
                            // Already on Alloy's engine: said, with nothing to tick.
                            HStack(spacing: 8) {
                                GlyphView(glyph: .check, size: 11).foregroundStyle(Theme.success).frame(width: 14)
                                Text(game.name).font(.system(size: 15))
                                Text(TestersThanks.onAlloyEngine).font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    // More than five games: the list scrolls inside the panel, so the buttons stay on screen.
                    if listed.count > 5 { ScrollView { list }.frame(height: 180) } else { list }
                }
                .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.1)))
            }
            Text(TestersThanks.reportText).font(.system(size: 15)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The games that can switch (to tick), then the ones already on Alloy's engine.
    private var listed: [Game] {
        candidates + model.thanksGames.filter { $0.graphics.backend == .dxmt }
    }

    private var footer: some View {
        HStack {
            if candidates.isEmpty {
                Spacer()
                Button(TestersThanks.closeButton) { model.closeTestersThanks() }
                    .keyboardShortcut(.defaultAction).primaryAction()
            } else {
                Button(TestersThanks.keepButton) { model.closeTestersThanks() }.secondaryAction()
                Spacer()
                Button(TestersThanks.switchButton(chosen.count)) {
                    let moved = model.tryAlloyEngineAgain(chosen)
                    model.closeTestersThanks()
                    if moved > 0 {
                        model.showDone(moved == 1 ? "1 game now uses Alloy's engine" : "\(moved) games now use Alloy's engine",
                                       "Thank you. Play, and tell me how it goes. You can switch a game back on its page at any time.")
                    }
                }
                .keyboardShortcut(.defaultAction).primaryAction().disabled(chosen.isEmpty)
            }
        }
    }
}

/// On a game's page while the game is on Alloy's engine again at the person's wish: thanks, and the way back.
struct AlloyEngineTrialNote: View {
    @EnvironmentObject var model: AppModel
    let game: Game

    var body: some View {
        if let previous = model.alloyEngineTrialPrevious(game) {
            HStack(alignment: .center, spacing: 12) {
                Text(TestersThanks.trialNote(previous: previous.shortName))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button("Switch Back to \(previous.shortName)") { model.endAlloyEngineTrial(game) }.secondaryAction()
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accent.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.accent.opacity(0.25)))
        }
    }
}
