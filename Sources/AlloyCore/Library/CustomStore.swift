import Foundation

/// A game store or launcher Alloy doesn't list, installed from an installer the person chose: a file on the Mac or
/// a download link. The installer only runs after the person said they trust where it came from.
public enum CustomStore {
    public enum Source: Equatable, Sendable {
        case file(URL)
        case link(URL)
    }

    /// Why a name or source can't be used, or nil when it can.
    public static func problem(name: String, source: Source?) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Give the store a name." }
        if trimmed.count > 60 { return "Use a shorter name." }
        if trimmed.contains("/") || trimmed.contains(":") { return "The name can't contain / or :." }
        switch source {
        case nil:
            return "Choose the store's installer, or paste its download link."
        case .file(let url):
            guard ["exe", "msi"].contains(url.pathExtension.lowercased()) else { return "The installer must be an .exe or .msi file." }
            guard FileManager.default.isReadableFile(atPath: url.path) else { return "That installer file can't be read." }
        case .link(let url):
            guard url.scheme?.lowercased() == "https", url.host?.isEmpty == false else {
                return "Use the store's https:// download link."
            }
        }
        return nil
    }

    /// A link typed or pasted by the person, or nil when it isn't an https address.
    public static func link(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "https", url.host?.isEmpty == false else { return nil }
        return url
    }

    /// True when the file starts like a Windows program ("MZ") or an .msi package (a compound file).
    public static func looksLikeInstaller(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 8)) ?? Data()
        return head.starts(with: [0x4D, 0x5A]) || head.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
    }

    /// The file name for a download: the server's, else the link's, made safe and given an .exe or .msi extension.
    public static func fileName(suggested: String?, link: URL, isMSI: Bool) -> String {
        let raw = suggested ?? link.lastPathComponent
        var name = raw.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == "/" { name = "Setup" }
        let ext = (name as NSString).pathExtension.lowercased()
        if ext != "exe" && ext != "msi" { name += isMSI ? ".msi" : ".exe" }
        return name
    }

    /// Largest installer Alloy downloads; store installers are small bootstrappers.
    public static let maxDownloadBytes: Int64 = 2_000_000_000

    /// Downloads the installer over HTTPS to `folder` and checks it looks like one.
    public static func download(_ link: URL, to folder: URL, session: URLSession = AlloyHTTP.session) async throws -> URL {
        let (temporary, response) = try await session.download(from: link)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw AlloyError.downloadFailed("The server answered with HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0).")
        }
        guard http.url?.scheme?.lowercased() == "https" else {
            throw AlloyError.downloadFailed("The download was redirected to an address without HTTPS, so it was not used.")
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: temporary.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0, size <= maxDownloadBytes else { throw AlloyError.downloadFailed("The download is empty or too large to be an installer.") }
        guard looksLikeInstaller(temporary) else {
            throw AlloyError.downloadFailed("What that link downloaded isn't a Windows installer (.exe or .msi). Check it's the store's direct download link.")
        }
        let isMSI = (try? FileHandle(forReadingFrom: temporary).read(upToCount: 1))??.first == 0xD0
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(fileName(suggested: http.suggestedFilename, link: link, isMSI: isMSI))
        try? fm.removeItem(at: destination)
        try fm.moveItem(at: temporary, to: destination)
        return destination
    }
}
