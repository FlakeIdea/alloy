import AlloyCore
import SwiftUI

/// A conversation with Flake in the list under Messages: who, what was said last, when, and how many are unread.
struct ConversationListRow: View {
    @EnvironmentObject var model: AppModel
    let thread: SupportThread

    var body: some View {
        Button { withAnimation(.snappy) { model.openThread = thread.ref } } label: {
            HStack(alignment: .top, spacing: 12) {
                FlakeBadge(size: 30)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(thread.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(ChatText.ago(thread.lastActivity)).font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                    HStack(alignment: .top) {
                        Text(thread.preview).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        if thread.unread > 0 { MessagesBadge(count: thread.unread) }
                    }
                }
            }
            .padding(12)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(thread.title). \(thread.unread > 0 ? "\(thread.unread) unread. " : "")\(thread.preview)")
    }
}

/// The round mark beside Flake's name.
struct FlakeBadge: View {
    var size: CGFloat = 26

    var body: some View {
        Circle().fill(LinearGradient(colors: [Theme.accent.opacity(0.95), Theme.accent.opacity(0.55)], startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay(GlyphView(glyph: .message, size: size * 0.48).foregroundStyle(.white))
    }
}

enum ChatText {
    static func ago(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 60 { return "now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: now)
    }

    static func time(_ iso: String) -> String {
        guard let date = SupportMessage.date(iso) else { return "" }
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = Calendar.current.isDateInToday(date) ? .none : .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

/// One conversation with Flake: what was said, Flake's boxes, and a line to write in. `ref` "new" is a message not
/// sent yet.
struct ChatView: View {
    static let new = "new"

    @EnvironmentObject var model: AppModel
    let ref: String
    @State private var text = ""
    @State private var sending = false
    @State private var problem: String?
    @State private var aboutGame: UUID?
    @FocusState private var writing: Bool

    private var thread: SupportThread? { model.thread(ref) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.6)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let thread { conversation(thread) } else { newMessageHint }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(14)
                }
                .frame(height: 430)
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: thread?.messages.count) { _, _ in withAnimation(.snappy) { proxy.scrollTo("end", anchor: .bottom) } }
            }
            Divider().opacity(0.6)
            footer
        }
        .onAppear { writing = true }
    }

    private var header: some View {
        ZStack {
            VStack(spacing: 1) {
                Text(thread == nil ? "New message" : "Flake").font(.system(size: 15, weight: .semibold))
                if let thread, !thread.game.isEmpty {
                    Text("About \(thread.game)").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, 60)
            HStack {
                Button { withAnimation(.snappy) { model.openThread = nil } } label: { GlyphView(glyph: .back, size: 14) }
                    .buttonStyle(GlassCapsule(height: 32)).help("All messages").accessibilityLabel("All messages")
                Spacer()
                if let thread {
                    Menu {
                        Button("Remove This Conversation") { model.removeConversation(thread) }
                    } label: { GlyphView(glyph: .more, size: 14) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("More").accessibilityLabel("More")
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    @ViewBuilder private func conversation(_ thread: SupportThread) -> some View {
        if let opening = thread.opening, !opening.isEmpty {
            Bubble(text: opening, mine: true, caption: "With your answer that \(thread.game) didn't work well")
        }
        ForEach(thread.messages) { message in
            MessageView(message: message, thread: thread)
        }
        let after = model.sendsAfterRun(thread)
        if !after.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                GlyphView(glyph: .export, size: 12).foregroundStyle(.secondary).padding(.top, 2)
                Text("After the next run of \(ListFormatter.localizedString(byJoining: after.map(\.name))), Alloy sends that run's diagnostics to Flake here, as the box said.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("Don't Send") { model.stopSendingAfterRun(in: thread.ref) }.controlSize(.small)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
        }
        if thread.closed {
            Text("This conversation has ended.").font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding(.top, 4)
        }
    }

    private var newMessageHint: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                FlakeBadge(size: 30)
                Text("Write to Flake").font(.system(size: 14, weight: .semibold))
            }
            Text("A question, a problem, an idea. Flake answers here, under Messages.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("What is sent: your message, Alloy's version and, if you pick one below, the game's name. Nothing else about you or your Mac. A random key kept on this Mac lets only this Alloy read the answers.")
                .font(.system(size: 11)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            if !model.gamesForCards.isEmpty {
                Picker("About", selection: $aboutGame) {
                    Text("No game in particular").tag(UUID?.none)
                    ForEach(model.gamesForCards) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                .font(.system(size: 12)).frame(maxWidth: 300, alignment: .leading)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.08)))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let problem {
                Text(problem).font(.system(size: 12)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
            }
            if thread?.closed != true {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(thread == nil ? "Tell Flake what you need" : "Reply to Flake", text: $text, axis: .vertical)
                        .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...5)
                        .focused($writing)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.1)))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.14)))
                        .onChange(of: text) { _, new in
                            if new.count > SupportReplies.maxMessageLength { text = String(new.prefix(SupportReplies.maxMessageLength)) }
                        }
                        .onSubmit(send)
                    Button(action: send) {
                        Group {
                            if sending { ProgressView().controlSize(.small) } else { GlyphView(glyph: .play, size: 13) }
                        }
                        .frame(width: 14, height: 14)
                    }
                    .buttonStyle(GlassCapsule(prominent: true, height: 36))
                    .disabled(sending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Send").accessibilityLabel("Send")
                }
            }
            Text("Only this Mac can read this conversation.").font(.system(size: 11)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func send() {
        let message = text
        guard !sending, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        sending = true
        problem = nil
        Task {
            if let thread {
                problem = await model.sendReply(message, in: thread)
            } else {
                problem = await model.startChat(message, about: model.game(aboutGame))
            }
            if problem == nil { text = "" }
            sending = false
        }
    }
}

/// A line of the conversation: a bubble, and under Flake's the box it carries.
private struct MessageView: View {
    @EnvironmentObject var model: AppModel
    let message: SupportMessage
    let thread: SupportThread

    var body: some View {
        switch message.card?.kind {
        case .event?, .report?:
            // What this Alloy told Flake by itself: said plainly, in the middle, not as something the person wrote.
            HStack(spacing: 6) {
                GlyphView(glyph: message.card?.kind == .report ? .export : .check, size: 11)
                Text(message.body).font(.system(size: 11))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .frame(maxWidth: .infinity)
        default:
            VStack(alignment: .leading, spacing: 8) {
                Bubble(text: message.body, mine: !message.fromFlake,
                       caption: message.fromFlake ? (message.auto == true ? "Flake · automatic reply" : "Flake") + " · " + ChatText.time(message.createdAt)
                                                  : ChatText.time(message.createdAt))
                if message.fromFlake, let card = message.usableCard {
                    CardBox(message: message, card: card, thread: thread)
                }
            }
        }
    }
}

private struct Bubble: View {
    let text: String
    let mine: Bool
    var caption = ""

    var body: some View {
        VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
            Text(text).font(.system(size: 13)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(mine ? Theme.accent.opacity(0.42) : Color.white.opacity(0.12)))
            if !caption.isEmpty { Text(caption).font(.system(size: 10)).foregroundStyle(.tertiary).padding(.horizontal, 4) }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .padding(mine ? .leading : .trailing, 44)
    }
}

// MARK: Boxes

/// The frame every box shares: a title, what it does, a note on whether it can be undone, and its buttons.
private struct BoxFrame<Content: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.14)))
    }
}

private struct Chip: View {
    let text: String
    var color: Color = Theme.accent

    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.16)))
    }
}

/// "Show exactly what changes": closed until asked for.
private struct Details<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.snappy) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    GlyphView(glyph: .back, size: 9).rotationEffect(.degrees(open ? -90 : 180))
                    Text(title).font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(.secondary).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open { content.padding(.leading, 15) }
        }
    }
}

private struct BoxButtons: View {
    let yes: String
    var no: String? = "No"
    var disabled = false
    let onYes: () -> Void
    var onNo: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Button(yes, action: onYes).buttonStyle(SolidGlassButton(prominent: true, height: 32)).disabled(disabled)
            if let no { Button(no, action: onNo).buttonStyle(SolidGlassButton(height: 32)) }
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }
}

private struct CardBox: View {
    @EnvironmentObject var model: AppModel
    let message: SupportMessage
    let card: SupportCard
    let thread: SupportThread

    private var state: CardState { thread.state(of: message) }

    var body: some View {
        switch card.kind {
        case .setting: SettingBox(card: card, thread: thread)
        case .engine: EngineBox(message: message, card: card, thread: thread, state: state)
        case .settings: SettingsBox(message: message, card: card, thread: thread, state: state)
        case .diagnostics: DiagnosticsBox(message: message, card: card, thread: thread, state: state)
        case .update: UpdateBox(card: card)
        default: EmptyView()
        }
    }
}

/// A box put aside with No: one line, and a way to bring it back.
private struct DeclinedBox: View {
    let title: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button("Show Again", action: undo).controlSize(.small)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}

/// Which of the library's games, when the box doesn't say or names one that isn't here.
private struct ChatGamePicker: View {
    @EnvironmentObject var model: AppModel
    @Binding var chosen: Set<UUID>
    var single = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(model.gamesForCards) { game in
                Toggle(isOn: Binding(get: { chosen.contains(game.id) }, set: { on in
                    if single { chosen = on ? [game.id] : [] }
                    else if on { chosen.insert(game.id) } else { chosen.remove(game.id) }
                })) {
                    Text(game.name).font(.system(size: 12)).lineLimit(1)
                }
                .toggleStyle(.checkbox)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.18)))
    }
}

/// Shows where a switch is by showing the switch itself.
private struct SettingBox: View {
    @EnvironmentObject var model: AppModel
    let card: SupportCard
    let thread: SupportThread

    var body: some View {
        if let item = card.setting.flatMap(AppSwitch.init(rawValue:)) {
            BoxFrame(title: item.title, detail: item == .advancedDiagnostics ? AdvancedDiagnostics.summary : nil) {
                HStack(spacing: 10) {
                    Toggle("", isOn: Binding(get: { model.isOn(item) }, set: { on in
                        // Advanced diagnostics goes on only through its question, as in Settings.
                        if item == .advancedDiagnostics, on { model.showingMessages = false; model.sheet = .advancedDiagnostics }
                        else { model.set(item, to: on) }
                    }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    Text(model.isOn(item) ? "On" : "Off").font(.system(size: 12, weight: .medium))
                    Spacer(minLength: 0)
                    Button("Show Me Where") { model.showingMessages = false; model.showAdvanced(.settings) }
                        .buttonStyle(SolidGlassButton(height: 30))
                }
                Text("You'll find it under \(item.place).").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        } else if let setting = card.setting.flatMap(GameSetting.init(rawValue:)) {
            let games = model.games(for: card, in: thread)
            BoxFrame(title: setting.title,
                     detail: games.isEmpty ? "This switch is on each game's page. Open a game, then Game Page." : nil) {
                ForEach(games) { game in
                    HStack(spacing: 10) {
                        Toggle("", isOn: Binding(get: { model.isOn(setting, for: game) }, set: { model.set(setting, to: $0, for: game) }))
                            .toggleStyle(.switch).labelsHidden().controlSize(.small)
                        Text(game.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        Button("Show Me Where") { model.showingMessages = false; model.selection = .library; model.selectedGameID = game.id }
                            .buttonStyle(SolidGlassButton(height: 30))
                    }
                }
                if !games.isEmpty {
                    Text("You'll find it on the game's page.").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
            }
        }
    }
}

private struct EngineBox: View {
    @EnvironmentObject var model: AppModel
    let message: SupportMessage
    let card: SupportCard
    let thread: SupportThread
    let state: CardState
    @State private var chosen: Set<UUID> = []
    @State private var picking = false
    @State private var waiting: [Game] = []

    var body: some View {
        let backend = card.offeredBackend ?? .dxmt
        if state.declined {
            DeclinedBox(title: "You said no to switching to \(backend.shortName).") { model.decline(message, in: thread.ref, false) }
        } else if state.applied {
            BoxFrame(title: "Switched to \(backend.shortName)",
                     detail: "\(ListFormatter.localizedString(byJoining: state.saved.map(\.gameName))). Start the game again to play on it.") {
                HStack(spacing: 8) {
                    Chip(text: "In use", color: Theme.success)
                    Spacer(minLength: 0)
                    Button("Revert") { model.revert(message, in: thread.ref) }.buttonStyle(SolidGlassButton(height: 30))
                }
                waitingNote
            }
        } else {
            BoxFrame(title: "Switch engine to \(backend.shortName)?",
                     detail: picking ? "Which games need it? Each keeps its other settings."
                                     : "Flake suggests running this on \(backend.shortName). Alloy remembers the engine each game uses now, so the same box puts it back. Flake is told when you use or undo it.") {
                HStack(spacing: 8) {
                    Chip(text: "Can be undone")
                    if card.sendAfter == true { Chip(text: "Then sends diagnostics", color: Theme.warning) }
                }
                if card.sendAfter == true { SendAfterNote() }
                if picking { ChatGamePicker(chosen: $chosen) }
                waitingNote
                BoxButtons(yes: picking ? "Switch \(chosen.count == 1 ? "1 Game" : "\(chosen.count) Games")" : "Yes, Choose Games",
                           disabled: picking && chosen.isEmpty,
                           onYes: {
                               if picking {
                                   waiting = model.useEngine(message, in: thread.ref, for: model.gamesForCards.filter { chosen.contains($0.id) })
                                   picking = false
                               } else {
                                   chosen = Set(model.games(for: card, in: thread).map(\.id))
                                   withAnimation(.snappy) { picking = true }
                               }
                           },
                           onNo: { model.decline(message, in: thread.ref) })
            }
        }
    }

    @ViewBuilder private var waitingNote: some View {
        if !waiting.isEmpty {
            Text("Not switched yet: \(ListFormatter.localizedString(byJoining: waiting.map(\.name))). Alloy has to add that engine first and has opened the step for it. When it is done, use this box again.")
                .font(.system(size: 11)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SendAfterNote: View {
    var body: some View {
        Text("If you say yes, Alloy also sends the diagnostics of the next run to Flake in this conversation, so Flake can see whether it helped. You can stop that here before you play.")
            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct SettingsBox: View {
    @EnvironmentObject var model: AppModel
    let message: SupportMessage
    let card: SupportCard
    let thread: SupportThread
    let state: CardState
    @State private var chosen: Set<UUID> = []

    var body: some View {
        let named = model.games(for: card, in: thread)
        let targets = named.isEmpty ? model.gamesForCards.filter { chosen.contains($0.id) } : named
        let recommended = card.changes ?? [:]
        if state.declined {
            DeclinedBox(title: "You said no to the recommended settings.") { model.decline(message, in: thread.ref, false) }
        } else if state.applied {
            BoxFrame(title: "Recommended settings in use",
                     detail: "\(ListFormatter.localizedString(byJoining: state.saved.map(\.gameName))). Start the game again to play with them.") {
                HStack(spacing: 8) {
                    Chip(text: "In use", color: Theme.success)
                    Spacer(minLength: 0)
                    Button("Revert") { model.revert(message, in: thread.ref) }.buttonStyle(SolidGlassButton(height: 30))
                }
                Details(title: "Show what was changed") {
                    ForEach(state.saved, id: \.gameID) { saved in
                        ForEach((saved.before ?? [:]).keys.sorted(), id: \.self) { key in
                            if let setting = GameSetting(rawValue: key), let before = saved.before?[key], let after = recommended[key] {
                                ChangeLine(title: setting.title, before: setting.describe(before), after: setting.describe(after))
                            }
                        }
                    }
                }
            }
        } else {
            let title = named.count == 1 ? "Use the recommended settings for \(named[0].name)?" : "Use the recommended settings?"
            let changes = targets.first.map { RecommendedSettings.changes(recommended, for: $0) } ?? []
            let nothingToDo = !targets.isEmpty && targets.allSatisfy { RecommendedSettings.changes(recommended, for: $0).isEmpty }
            BoxFrame(title: title,
                     detail: nothingToDo ? "The game already has these settings."
                                         : "Flake suggests these for the game. Alloy saves what you have now, so the same box puts it back. Flake is told when you use or undo it.") {
                HStack(spacing: 8) {
                    Chip(text: "Can be undone")
                    if card.sendAfter == true { Chip(text: "Then sends diagnostics", color: Theme.warning) }
                }
                if card.sendAfter == true { SendAfterNote() }
                if named.isEmpty {
                    Text("Which game?").font(.system(size: 12, weight: .medium))
                    ChatGamePicker(chosen: $chosen, single: true)
                }
                Details(title: "Show exactly what changes") {
                    if targets.isEmpty {
                        ForEach(GameSetting.allCases.filter { recommended[$0.rawValue] != nil }, id: \.rawValue) { setting in
                            ChangeLine(title: setting.title, before: nil, after: setting.describe(recommended[setting.rawValue]!))
                        }
                    } else if changes.isEmpty {
                        Text("Nothing: it has them already.").font(.system(size: 12)).foregroundStyle(.secondary)
                    } else {
                        ForEach(changes) { ChangeLine(title: $0.title, before: $0.before, after: $0.after) }
                    }
                }
                BoxButtons(yes: "Yes, Use Them", disabled: targets.isEmpty || nothingToDo,
                           onYes: { model.useSettings(message, in: thread.ref, for: targets) },
                           onNo: { model.decline(message, in: thread.ref) })
            }
        }
    }
}

private struct ChangeLine: View {
    let title: String
    let before: String?
    let after: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 12, weight: .medium))
            Text(before.map { "\($0)  \u{2192}  \(after)" } ?? after).font(.system(size: 12)).foregroundStyle(.secondary)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct DiagnosticsBox: View {
    @EnvironmentObject var model: AppModel
    let message: SupportMessage
    let card: SupportCard
    let thread: SupportThread
    let state: CardState
    @State private var chosen: Set<UUID> = []

    var body: some View {
        let named = model.games(for: card, in: thread)
        let game = named.first ?? model.gamesForCards.first { chosen.contains($0.id) }
        if state.declined {
            DeclinedBox(title: "You said no to sending diagnostics.") { model.decline(message, in: thread.ref, false) }
        } else {
            BoxFrame(title: game.map { "Send \($0.name)'s diagnostics to Flake?" } ?? "Send a game's diagnostics to Flake?",
                     detail: "Sends your Mac's model and macOS version, Alloy's version, the game's settings, engine, findings and the log of its last run. Home-folder paths and anything that looks like a password are removed first.") {
                if model.settings.sendAdvancedDiagnostics {
                    Text("Advanced diagnostics is on, so the report also carries the complete logs of recent runs, the names and sizes of the files in the game's folder, and every setting.")
                        .font(.system(size: 11)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                } else if card.advanced == true {
                    HStack(alignment: .top, spacing: 8) {
                        Text("Flake would find the advanced kind more useful here. It is off. Turning it on is your choice, and Alloy explains what it adds first.")
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button("Read More\u{2026}") { model.showingMessages = false; model.sheet = .advancedDiagnostics }.controlSize(.small)
                    }
                }
                if named.isEmpty {
                    Text("Which game?").font(.system(size: 12, weight: .medium))
                    ChatGamePicker(chosen: $chosen, single: true)
                }
                switch game.flatMap({ model.diagnosticsSent[$0.id] }) {
                case .sending?:
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Sending\u{2026}").font(.system(size: 12)) }
                case .failed(let reason)? where !state.sent:
                    Text(reason).font(.system(size: 12)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                    buttons(game, again: true)
                default:
                    if state.sent {
                        HStack(spacing: 8) {
                            Chip(text: "Sent", color: Theme.success)
                            Spacer(minLength: 0)
                            if let game { Button("Send Again") { model.sendDiagnostics(message, in: thread.ref, for: game) }.controlSize(.small) }
                        }
                    } else {
                        buttons(game, again: false)
                    }
                }
            }
        }
    }

    private func buttons(_ game: Game?, again: Bool) -> some View {
        BoxButtons(yes: again ? "Try Again" : "Yes, Send Them", disabled: game == nil,
                   onYes: { if let game { model.sendDiagnostics(message, in: thread.ref, for: game) } },
                   onNo: { model.decline(message, in: thread.ref) })
    }
}

/// "Click here to update": Alloy's own updater, started from the conversation.
private struct UpdateBox: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var updater = Updater.shared
    let card: SupportCard

    var body: some View {
        let current = Flake.version
        let hasIt = card.version.map { !AppUpdate.isNewer($0, than: current) } ?? false
        BoxFrame(title: hasIt ? "You have this update" : "Update Alloy" + (card.version.map { " to \($0)" } ?? ""),
                 detail: hasIt ? "This is Alloy \(Flake.displayVersion)." : "You have Alloy \(Flake.displayVersion). The update keeps your games and settings.") {
            if !hasIt {
                switch updater.state {
                case .checking:
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Looking for the update\u{2026}").font(.system(size: 12)) }
                case .downloading(_, let fraction):
                    ProgressView(value: fraction).controlSize(.small)
                    Text("Downloading\u{2026} \(Int(fraction * 100))%").font(.system(size: 12)).foregroundStyle(.secondary)
                case .installing:
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Installing\u{2026} Alloy restarts by itself.").font(.system(size: 12)) }
                case .ready(let release):
                    Text("Downloaded. It goes in when Alloy quits, or now:").font(.system(size: 12)).foregroundStyle(.secondary)
                    BoxButtons(yes: "Restart and Update", no: nil, onYes: { updater.restartNow(release, gamesRunning: model.gameIsRunning) })
                case .upToDate(let latest):
                    Text("Alloy's update check says \(latest) is the newest, and you have it.").font(.system(size: 12)).foregroundStyle(.secondary)
                case .needsNewerMacOS(let release):
                    Text("Alloy \(release.version) needs a newer macOS than this Mac has.").font(.system(size: 12)).foregroundStyle(Theme.warning)
                case .failed(let reason, _):
                    Text(reason).font(.system(size: 12)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                    BoxButtons(yes: "Try Again", no: nil, onYes: update)
                case .available, .idle:
                    BoxButtons(yes: "Click Here to Update", no: nil, onYes: update)
                }
            }
        }
    }

    private func update() {
        Task {
            if updater.available == nil { await updater.check() }
            if case .available(let release) = updater.state { await updater.install(release, gamesRunning: model.gameIsRunning) }
        }
    }
}
