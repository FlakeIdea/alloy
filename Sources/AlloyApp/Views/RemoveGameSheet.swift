import AlloyCore
import SwiftUI

/// Removing a game from Alloy, with the choice to delete its environment in the same step: how much space the
/// environment takes and what is lost with it, so the choice is an informed one. The environment is kept unless the
/// person ticks the box, and a deleted one goes to the Trash.
struct RemoveGameSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let game: Game
    @State private var deleteEnvironment = false
    @State private var environmentSize: Int64?
    @State private var gameSize: Int64?

    /// The game's own environment; nil when it has none, it isn't Alloy's, or other games use it too.
    var environment: WinePrefix? { model.unsharedEnvironment(of: game) }
    var shared: WinePrefix? { environment == nil ? model.prefix(game.prefixID) : nil }
    var othersInShared: Int { shared.map { p in model.games.filter { $0.id != game.id && $0.prefixID == p.id }.count } ?? 0 }

    /// True when the game's files are inside its environment (games installed with a store or setup in Alloy).
    var gameInsideEnvironment: Bool {
        guard let environment else { return false }
        return game.folder.standardizedFileURL.path.hasPrefix(environment.path.standardizedFileURL.path + "/")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Remove \(game.name)?").font(.display(26))
                Text(intro).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let environment {
                environmentChoice(environment)
            } else if let shared, othersInShared > 0 {
                note("Its environment “\(shared.name)” stays, because \(othersInShared == 1 ? "another game uses" : "\(othersInShared) other games use") it.")
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(deleteEnvironment ? "Remove and Delete Environment" : "Remove") {
                    model.remove(game, deletingEnvironment: deleteEnvironment && environment != nil)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .primaryAction(Theme.danger)
            }
            .controlSize(.large)
        }
        .padding(26)
        .frame(width: 580)
        .task {
            guard let environment else { return }
            let folder = environment.path, gameFolder = game.folder, inside = gameInsideEnvironment
            let sizes = await Task.detached(priority: .userInitiated) {
                (AppModel.folderSize(folder), inside ? AppModel.folderSize(gameFolder) : nil)
            }.value
            environmentSize = sizes.0
            gameSize = sizes.1
        }
    }

    var intro: String {
        if gameInsideEnvironment {
            return "Alloy removes it from your library. Its files are kept unless you also delete its environment, below."
        }
        return "Alloy removes it from your library. The game's own files stay where they are."
    }

    private func environmentChoice(_ environment: WinePrefix) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Toggle(isOn: $deleteEnvironment) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Also delete its environment").font(.headline)
                        Text("“\(environment.name)”").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if let environmentSize {
                        Text(Self.format(environmentSize)).font(.system(size: 20, weight: .bold)).monospacedDigit()
                        Text(gameSize.map { "includes the game, \(Self.format($0))" } ?? "on this Mac")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                        Text("Measuring…").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Text("If you delete it").font(.system(size: 11, weight: .semibold)).tracking(0.8).textCase(.uppercase)
                    .foregroundStyle(.secondary)
                if gameInsideEnvironment {
                    point(.alert, "The game itself is inside it, so it's deleted too. To play again you'd download or install it again.")
                }
                point(.box, model.settings.backsUpSaves
                      ? "Saves kept inside it are deleted. Alloy backs up the saves it finds first, but saves in unusual places can be missed."
                      : "Saves kept inside it are deleted. Save backups are off in Settings, so they aren't backed up.")
                point(.lock, "Sign-ins and settings of anything in it, such as a store or launcher, are lost.")
                point(.restart, "If you add the game back, Alloy sets up a new environment and downloads its Windows components again, so the first start takes longer.")
                point(.trash, "It goes to the Trash, so you can put it back until you empty the Trash. The space is freed when you do.")
            }
            Text("Keep it if you might play again: saves, sign-ins and setup stay ready, and you can delete it later on the Environments page.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(deleteEnvironment ? Theme.danger.opacity(0.6) : Color.white.opacity(0.1)))
        .animation(.smooth(duration: 0.2), value: deleteEnvironment)
    }

    private func point(_ glyph: Glyph, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            GlyphView(glyph: glyph, size: 12).foregroundStyle(.secondary).frame(width: 18).padding(.top, 2)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
    }

    static func format(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
