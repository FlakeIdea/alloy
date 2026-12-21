import SwiftUI
import AlloyCore

/// A game's own cover and background, under More settings, with a preview of how they look: the library's banner
/// (also the game's page and its Jump back in card), the cover (the game's icon on the shelf and its page), and the
/// shortcut's icon in the Dock when the game has one. A picked picture is saved straight away.
struct ArtworkCard: View {
    @EnvironmentObject private var model: AppModel
    let game: Game
    @State private var problem: String?
    @State private var dockIcon: NSImage?

    var body: some View {
        let images = model.cover(for: game)
        Panel("Cover & background") {
            Text("Use your own pictures for \(game.name). They're saved as soon as you pick them and used everywhere in Alloy, in place of the art Alloy finds.")
                .caption()
            HStack(alignment: .top, spacing: 26) {
                VStack(alignment: .leading, spacing: 10) {
                    label("In the library")
                    LibraryBannerPreview(game: game, images: images)
                        .frame(width: 320, height: 180)
                    buttons(.background)
                }
                VStack(alignment: .leading, spacing: 10) {
                    label("Game icon")
                    CoverArtView(images: images, name: game.name)
                        .frame(width: 120, height: 180)
                        .clipShape(MacIconShape())
                        .overlay(MacIconShape().strokeBorder(.white.opacity(0.15)))
                    buttons(.cover)
                }
                if let dockIcon {
                    VStack(alignment: .leading, spacing: 10) {
                        label("In the Dock")
                        Image(nsImage: dockIcon).resizable().interpolation(.high).frame(width: 72, height: 72)
                            .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
                        Text("The shortcut's icon follows the cover.").caption().frame(width: 120, alignment: .leading)
                    }
                }
                Spacer(minLength: 0)
            }
            if let problem {
                Label { Text(problem) } icon: { Icon("exclamationmark.triangle.fill") }
                    .foregroundStyle(Theme.warning).font(.callout)
            }
        }
        .task(id: "\(images.portrait?.path ?? "")|\(images.hero?.path ?? "")") {
            dockIcon = model.shortcut(for: game) == nil ? nil
                : model.shortcutIconPreview(for: game, badge: model.shortcutBadge(for: game))
        }
    }

    private func label(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(1.2).foregroundStyle(.secondary)
    }

    private func buttons(_ kind: CustomArtwork.Kind) -> some View {
        HStack(spacing: 8) {
            Button("Choose \(kind.title)…") { choose(kind) }
                .buttonStyle(GlassCapsule(height: 30))
            if model.hasCustomArtwork(kind, for: game) {
                Button("Use Default") { problem = nil; model.resetCustomArtwork(kind, for: game) }
                    .buttonStyle(GlassCapsule(height: 30))
                    .help("Go back to the art Alloy finds for \(game.name)")
            }
        }
    }

    private func choose(_ kind: CustomArtwork.Kind) {
        guard let url = AppModel.chooseFile(types: CustomArtwork.fileTypes, prompt: "Use as \(kind.title)") else { return }
        problem = model.setCustomArtwork(kind, from: url, for: game)
    }
}

/// The library's banner for a game, made small: its background with the logo or name over it, as in the library.
struct LibraryBannerPreview: View {
    let game: Game
    let images: CoverArt.Images

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            BannerImage(images: images, name: game.name)
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .bottom, endPoint: .center)
            LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .leading, endPoint: .center)
            VStack(alignment: .leading, spacing: 6) {
                Text("CONTINUE PLAYING").font(.system(size: 7, weight: .semibold)).tracking(1).foregroundStyle(.white.opacity(0.75))
                if let art = CoverImages.logo(images.logo) {
                    Image(nsImage: art.image).resizable().aspectRatio(art.shape, contentMode: .fit)
                        .frame(maxWidth: 110, maxHeight: 40, alignment: .leading)
                        .shadow(color: .black.opacity(0.5), radius: 6)
                } else {
                    Text(game.name).font(.system(size: 18, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.6)
                        .shadow(color: .black.opacity(0.4), radius: 6)
                }
                HStack(spacing: 4) {
                    GlyphView(glyph: .play, size: 6)
                    Text("Play").font(.system(size: 8, weight: .semibold))
                }
                .foregroundStyle(Theme.onFill)
                .padding(.horizontal, 9).frame(height: 18)
                .background(Capsule().fill(Color.white.opacity(0.92)))
            }
            .padding(14)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.12)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of \(game.name) in the library")
    }
}
