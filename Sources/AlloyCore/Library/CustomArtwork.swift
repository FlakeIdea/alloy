import Foundation
import ImageIO

/// A cover or background the person picks for a game. The picture is checked and copied into Alloy's folder, so the
/// game keeps it when the original is moved or deleted (the game only pointed at the picked file before).
///
/// Before 3.1 the cover was picked under More settings › Artwork and only took effect after Save Changes, with nothing
/// said in between, and the wide background couldn't be changed at all, so most of the library looked unchanged
/// (report, 21 Dec: "there is no prompt telling me what is happening").
public enum CustomArtwork {
    public enum Kind: String, CaseIterable, Sendable {
        case cover, background
        var fileStem: String { self == .cover ? "custom-cover" : "custom-background" }
        public var title: String { self == .cover ? "Cover" : "Background" }
    }

    public enum Failure: Error, Equatable, LocalizedError {
        case unreadable
        case notAnImage
        case tooLarge(megabytes: Int)
        case tooSmall(width: Int, height: Int)

        public var errorDescription: String? {
            switch self {
            case .unreadable: return "Alloy couldn't open that file. Check it is still there and that it isn't on a drive that was disconnected."
            case .notAnImage: return "That file isn't a picture Alloy can show. Use a PNG, JPEG, HEIC, WebP, GIF, TIFF, BMP or ICO image."
            case .tooLarge(let mb): return "That picture is \(mb) MB. Use one under \(CustomArtwork.largestMegabytes) MB."
            case .tooSmall(let w, let h): return "That picture is only \(w)×\(h) pixels, so it would look blurry. Use one at least \(CustomArtwork.smallestSide) pixels on each side."
            }
        }
    }

    /// Image types the picker offers. ImageIO reads all of them.
    public static let fileTypes = ["png", "jpg", "jpeg", "heic", "webp", "gif", "tif", "tiff", "bmp", "ico"]
    public static let largestMegabytes = 40
    public static let smallestSide = 64

    /// Pixel size of a picture, or why it can't be used.
    public static func check(_ url: URL, fileManager: FileManager = .default) -> Result<(width: Int, height: Int), Failure> {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let bytes = (attributes[.size] as? NSNumber)?.intValue, fileManager.isReadableFile(atPath: url.path) else {
            return .failure(.unreadable)
        }
        if bytes > largestMegabytes * 1_000_000 { return .failure(.tooLarge(megabytes: bytes / 1_000_000)) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, width > 0, height > 0 else {
            return .failure(.notAnImage)
        }
        if width < smallestSide || height < smallestSide { return .failure(.tooSmall(width: width, height: height)) }
        return .success((width, height))
    }

    /// Copies a checked picture into the game's folder in Alloy's Artwork folder and returns where it now is. Each
    /// copy gets a new name, so pictures shown from memory are never the old one, and the game's earlier custom
    /// picture of that kind is removed (it is Alloy's own copy, never the person's file).
    public static func importImage(_ source: URL, kind: Kind, gameID: UUID, supportDirectory: URL,
                                   fileManager: FileManager = .default, now: Date = Date()) -> Result<URL, Failure> {
        if case .failure(let failure) = check(source, fileManager: fileManager) { return .failure(failure) }
        let folder = OnlineArtwork.folder(for: gameID, supportDirectory: supportDirectory)
        let ext = source.pathExtension.lowercased()
        let safeExt = fileTypes.contains(ext) ? ext : "img"
        let target = folder.appendingPathComponent("\(kind.fileStem)-\(Int(now.timeIntervalSince1970 * 1000)).\(safeExt)")
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let old = copies(of: kind, in: folder, fileManager: fileManager)
            try fileManager.copyItem(at: source, to: target)
            for file in old where file != target { try? fileManager.removeItem(at: file) }
        } catch {
            return .failure(.unreadable)
        }
        return .success(target)
    }

    /// Removes the game's own picture of this kind (Alloy's copy). The game goes back to the art Alloy finds.
    public static func remove(_ kind: Kind, gameID: UUID, supportDirectory: URL, fileManager: FileManager = .default) {
        let folder = OnlineArtwork.folder(for: gameID, supportDirectory: supportDirectory)
        for file in copies(of: kind, in: folder, fileManager: fileManager) { try? fileManager.removeItem(at: file) }
    }

    /// Whether a picture is one of Alloy's copies (so removing it never touches the person's own files).
    public static func isAlloysCopy(_ url: URL, gameID: UUID, supportDirectory: URL) -> Bool {
        let folder = OnlineArtwork.folder(for: gameID, supportDirectory: supportDirectory).standardizedFileURL.path
        return url.standardizedFileURL.deletingLastPathComponent().path == folder
            && Kind.allCases.contains { url.lastPathComponent.hasPrefix($0.fileStem + "-") }
    }

    static func copies(of kind: Kind, in folder: URL, fileManager: FileManager) -> [URL] {
        ((try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(kind.fileStem + "-") }
    }
}
