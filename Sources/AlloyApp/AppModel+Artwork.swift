import AppKit
import AlloyCore

/// A game's own cover and background (`CustomArtwork`), set from the Cover & background card under More settings.
/// Saved the moment a picture is picked, with no Save Changes step, and the game's shortcut icon follows.
extension AppModel {
    /// Uses the picture for the game's cover or background. Returns why it can't, in words for the person, or nil.
    @discardableResult
    func setCustomArtwork(_ kind: CustomArtwork.Kind, from source: URL, for game: Game) -> String? {
        switch CustomArtwork.importImage(source, kind: kind, gameID: game.id, supportDirectory: AppSettings.supportDirectory) {
        case .failure(let failure):
            return failure.errorDescription
        case .success(let copy):
            guard var current = self.game(game.id) else { return nil }
            switch kind {
            case .cover: current.artwork = copy
            case .background: current.heroArtwork = copy
            }
            applyArtwork(current)
            return nil
        }
    }

    /// Back to the art Alloy finds: a picture in the game's folder for the cover, else Steam's or the one found online.
    func resetCustomArtwork(_ kind: CustomArtwork.Kind, for game: Game) {
        guard var current = self.game(game.id) else { return }
        CustomArtwork.remove(kind, gameID: game.id, supportDirectory: AppSettings.supportDirectory)
        switch kind {
        case .cover: current.artwork = ArtworkFinder.find(in: current.folder)
        case .background: current.heroArtwork = nil
        }
        applyArtwork(current)
    }

    /// Whether the game shows a picture the person picked (not one Alloy found).
    func hasCustomArtwork(_ kind: CustomArtwork.Kind, for game: Game) -> Bool {
        guard let url = kind == .cover ? game.artwork : game.heroArtwork else { return false }
        // A cover in the game's own folder is one Alloy found when the game was added; any other was picked (before
        // 3.1 the picked file itself was used, not a copy).
        return kind == .background || CustomArtwork.isAlloysCopy(url, gameID: game.id, supportDirectory: AppSettings.supportDirectory)
            || !url.standardizedFileURL.path.hasPrefix(game.folder.standardizedFileURL.path + "/")
    }

    private func applyArtwork(_ game: Game) {
        covers[game.id] = nil
        save(game)
        if shortcut(for: game) != nil { remakeShortcut(for: game) }
    }
}
