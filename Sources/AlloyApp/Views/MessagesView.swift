import AlloyCore
import SwiftUI

/// The question along the bottom of the window: "Did the game work well?" first, since the game just closed, then
/// the oldest nudge. Only one shows at a time so they never stack on top of each other.
struct BottomQuestion: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let pending = model.pendingFeedback {
            FeedbackBar(pending: pending).id(pending.id)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if model.feedbackThanked {
            FeedbackThanks()
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else {
            NudgeBar()
        }
    }
}

/// Next to Ready in the top bar. Opens the questions put off with Not Now.
struct MessagesButton: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        let count = model.messageCount
        Button { model.showingMessages.toggle() } label: {
            HStack(spacing: 7) {
                GlyphView(glyph: .message, size: 14)
                // With an update offered too, the bar is short of room at the smallest window size.
                if updater.available == nil { Text("Messages").font(.system(size: 12, weight: .medium)) }
                if count > 0 {
                    Text("\(count)").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.onFill)
                        .frame(minWidth: 16, minHeight: 16).background(Circle().fill(Color.white))
                }
            }
        }
        .buttonStyle(GlassCapsule(height: 32))
        .help(count == 0 ? "Messages from Alloy" : "Messages from Alloy: \(count) waiting")
        .accessibilityLabel(count == 0 ? "Messages from Alloy" : "Messages from Alloy, \(count) waiting")
        .popover(isPresented: $model.showingMessages, arrowEdge: .bottom) {
            MessagesPopover().environmentObject(model)
        }
    }
}

struct MessagesPopover: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Messages from Alloy").font(.system(size: 15, weight: .semibold))
                Text("Replies from Flake to diagnostics you sent, and questions you put off with Not Now.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            Divider()
            if model.messageCount == 0 && model.visibleThreads.isEmpty {
                VStack(spacing: 8) {
                    GlyphView(glyph: .message, size: 22).foregroundStyle(.secondary)
                    Text("No messages").font(.system(size: 13, weight: .medium))
                    Text("You're all caught up.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 28)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(model.visibleThreads) { ConversationRow(thread: $0) }
                        ForEach(model.waitingQuestions) { QuestionRow(question: $0) }
                        ForEach(model.messages) { MessageRow(message: $0) }
                    }
                    .padding(12)
                    .animation(.snappy, value: model.messages.map(\.id))
                    .animation(.snappy, value: model.waitingQuestions.map(\.id))
                }
                .frame(maxHeight: 460)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 440)
        .task {
            await model.checkForReplies(soon: true)
            model.markRepliesSeen()
        }
        .onChange(of: model.unreadReplies) { _, unread in if unread > 0 { model.markRepliesSeen() } }
        // Frosted rather than clear glass, so the art behind tints the panel without showing through the text.
        .presentationBackground { ZStack { Rectangle().fill(.thinMaterial); Color.black.opacity(0.25) } }
        .environment(\.colorScheme, .dark)
    }
}

private struct MessageCard<Content: View>: View {
    let glyph: Glyph
    var warning = false
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            GlyphView(glyph: glyph, size: 16).foregroundStyle(warning ? Theme.warning : .primary)
                .frame(width: 22).padding(.top, 1)
            VStack(alignment: .leading, spacing: 8) { content }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.1)))
        .transition(.opacity.combined(with: .scale(scale: 0.97)))
    }
}

private struct MessageRow: View {
    @EnvironmentObject var model: AppModel
    let message: Nudge

    var body: some View {
        MessageCard(glyph: NudgeBar.icon(message.kind), warning: message.kind == .crashing) {
            Text(message.title).font(.system(size: 13, weight: .semibold))
            Text(message.message).font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button(AppModel.declineLabel(for: message.kind, count: message.engineIDs.count)) { model.decline(message) }
                if message.kind == .crashing, let game = model.game(message.gameID) {
                    Button("Email Instead") {
                        model.decline(message)
                        model.emailDiagnostics(for: game, note: "\(game.name) didn't open several times in a row.")
                    }
                }
                Button(message.action) { model.accept(message) }.buttonStyle(SolidGlassButton(prominent: true))
            }
            .controlSize(.small)
        }
    }
}

private struct QuestionRow: View {
    @EnvironmentObject var model: AppModel
    let question: PendingFeedback
    @State private var writing = false
    @State private var review = ""

    var body: some View {
        MessageCard(glyph: .play) {
            Text("Did \(question.gameName) work well?").font(.system(size: 13, weight: .semibold))
            Text("Your answer goes to Flake with the game's name\(writing ? " and what you write" : ""). Nothing else is sent.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if writing {
                TextField("What went wrong? (optional)", text: $review, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(2...5)
                    .onChange(of: review) { _, text in
                        if text.count > GameReport.maxReviewLength { review = String(text.prefix(GameReport.maxReviewLength)) }
                    }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Dismiss") { model.decline(question) }
                if writing {
                    Button("Send") { model.answerFeedback(question, worked: false, review: review) }
                        .buttonStyle(SolidGlassButton(prominent: true))
                } else {
                    Button("No") { withAnimation(.snappy) { writing = true } }
                    Button("Yes") { model.answerFeedback(question, worked: true, review: nil) }
                        .buttonStyle(SolidGlassButton(prominent: true))
                }
            }
            .controlSize(.small)
        }
    }
}

/// A conversation with Flake about diagnostics sent from this Mac, with a box to answer.
struct ConversationRow: View {
    @EnvironmentObject var model: AppModel
    let thread: SupportThread
    @State private var reply = ""
    @State private var sending = false
    @State private var problem: String?

    var body: some View {
        MessageCard(glyph: .message) {
            Text("Flake about \(thread.game)").font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(thread.messages) { message in
                    VStack(alignment: message.fromFlake ? .leading : .trailing, spacing: 2) {
                        Text(message.fromFlake ? "Flake" : "You").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        Text(message.body).font(.system(size: 12)).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(message.fromFlake ? Color.white.opacity(0.12) : Color(red: 0.35, green: 0.55, blue: 1.0).opacity(0.32)))
                    }
                    .frame(maxWidth: .infinity, alignment: message.fromFlake ? .leading : .trailing)
                }
            }
            if thread.closed {
                Text("This conversation has ended.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                TextField("Reply to Flake", text: $reply, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...5)
                    .onChange(of: reply) { _, text in
                        if text.count > SupportReplies.maxMessageLength { reply = String(text.prefix(SupportReplies.maxMessageLength)) }
                    }
                if let problem { Text(problem).font(.system(size: 11)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true) }
            }
            HStack(spacing: 8) {
                Text("Only this Mac can read this conversation.").font(.system(size: 10)).foregroundStyle(.tertiary)
                Spacer()
                Button("Remove") { model.removeConversation(thread) }
                if !thread.closed {
                    Button(sending ? "Sending\u{2026}" : "Send") {
                        sending = true
                        problem = nil
                        Task {
                            problem = await model.sendReply(reply, in: thread)
                            if problem == nil { reply = "" }
                            sending = false
                        }
                    }
                    .buttonStyle(SolidGlassButton(prominent: true))
                    .disabled(sending || reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .controlSize(.small)
        }
    }
}
