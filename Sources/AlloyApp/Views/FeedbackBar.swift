import AlloyCore
import SwiftUI

/// "Did the game work well?" along the bottom of the window once a game has closed. Yes sends at once; No opens a
/// box to say what went wrong; Not Now sends nothing and keeps the question under Messages from Alloy.
struct FeedbackBar: View {
    @EnvironmentObject var model: AppModel
    let pending: PendingFeedback
    @State private var writing: Bool
    @State private var review = ""
    @FocusState private var reviewFocused: Bool

    init(pending: PendingFeedback) {
        self.pending = pending
        _writing = State(initialValue: pending.opensReview)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Icon("gamecontroller").frame(width: 22, height: 22).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Did the game work well?").font(.headline)
                    Text(pending.gameName).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                Button("Not Now") { model.dismissFeedback() }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                if !writing {
                    Button("No") { withAnimation(.snappy) { writing = true }; reviewFocused = true }
                        .secondaryAction()
                    Button("Yes") { model.answerFeedback(pending, worked: true, review: nil) }
                        .primaryAction(Theme.accent)
                }
            }
            if writing {
                HStack(alignment: .bottom, spacing: 10) {
                    TextField("What went wrong? For example: crashes when a level loads, black screen, no sound (optional)",
                              text: $review, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(2...6)
                        .focused($reviewFocused)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
                        .onChange(of: review) { _, text in
                            if text.count > GameReport.maxReviewLength { review = String(text.prefix(GameReport.maxReviewLength)) }
                        }
                    Button("Send") { model.answerFeedback(pending, worked: false, review: review) }
                        .primaryAction(Theme.accent)
                }
            }
            Text("Your answer goes to Flake with the game's name\(writing ? " and what you write" : ""). Nothing else is sent. You can turn this off in Settings.")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(maxWidth: 760)
        .liquidGlass(RoundedRectangle(cornerRadius: 22, style: .continuous), tint: .black.opacity(0.5))
        .shadow(color: .black.opacity(0.3), radius: 20, y: 8)
    }
}

/// Shown for a moment after an answer is sent.
struct FeedbackThanks: View {
    var body: some View {
        HStack(spacing: 10) {
            Icon("checkmark").frame(width: 16, height: 16)
            Text("Thanks. Your answer helps Flake fix the games that need it.").font(.callout)
            Spacer()
        }
        .padding(14)
        .frame(maxWidth: 760)
        .liquidGlass(RoundedRectangle(cornerRadius: 22, style: .continuous), tint: .black.opacity(0.5))
    }
}
