import Foundation
import CryptoKit

/// Microsoft's .NET Desktop Runtime (.NET 6 and later), for games and launchers built on modern .NET. Such a program
/// carries a small starter that looks for the runtime and, when there is none, shows "You must install .NET Desktop
/// Runtime to run this application" and ends (ESCAPEAWAY!, 16 Dec: "Failed to resolve hostfxr.dll"). Wine Mono and
/// .NET Framework 4.8 are a different thing and don't help. The installer comes from Microsoft and is accepted only
/// with the SHA-512 Microsoft publishes for it (release-metadata/<major>.0/releases.json, read 17 Dec 2026). It is
/// installed beside whatever .NET the environment already has, and only when the player asks.
public enum DotNetDesktopRuntime {
    public struct Release: Sendable, Equatable {
        public let major: Int
        public let version: String
        let x64SHA512: String
        let x86SHA512: String

        public func fileName(x86: Bool) -> String { "windowsdesktop-runtime-\(version)-win-\(x86 ? "x86" : "x64").exe" }
        public func url(x86: Bool) -> URL {
            URL(string: "https://builds.dotnet.microsoft.com/dotnet/WindowsDesktop/\(version)/\(fileName(x86: x86))")!
        }
        func sha512(x86: Bool) -> String { x86 ? x86SHA512 : x64SHA512 }
    }

    /// The newest patch of each major version on 17 Dec 2026. A program built for an older patch runs on a newer one.
    static let releases: [Release] = [
        Release(major: 6, version: "6.0.36",
                x64SHA512: "86fa63997e7e0dc6f3bf609e00880388dcf8d985c8f6417d07ebbbb1ecc957bf90214c8ff93f559a0e762b5626ba8c56c581f4d506aa4de7555f9792c2da254d",
                x86SHA512: "a18351aabfe1590e58af79e57ac2414254ba80cb7a1fef19545a6b8418575c735fc1dc164c3c7fed426c4698f099991487fa4f443bab93afd41d1563845fbcf4"),
        Release(major: 8, version: "8.0.34",
                x64SHA512: "e5d9049668425fdf88029005b33b563cd4793d5afc6841c9b9e1622119a06466536a60cb09708e0b6d58457c1c0c49ac415decba47ec7a06ebdf828aff903f62",
                x86SHA512: "85172b8067f0201b6a4907c27e005947865859bd1be7bd17c9383474a68e7d5ec36ad2751d4fc5c10d4cce03a70fc03ee52a6652217c6f9eaa3ea683e1e71b7b"),
        Release(major: 9, version: "9.0.23",
                x64SHA512: "a68fe700452b90fb419d6fd7980453387a60d7dba53850a19d26d1c8b0999c031b918a7406689c91cec41ad797c7d2902d40c0f33aedfd52d40769d355b0a272",
                x86SHA512: "a728178da6c01241f8f84bd68c4b070a4b23b4fdc89a77304be7cdffe7ec742eb5aa997205c80119f2f97ec532a6672131623affa0f8feda86ab960c2bcf0248"),
        Release(major: 10, version: "10.0.16",
                x64SHA512: "1e4789b5cae57483bf4f2f1e8fe7580e0fec466fb440eefd39230765b2eed77f32bcbe661ca3bc68450446ffb082798c3e628a0388f53096a738a464bf13d58d",
                x86SHA512: "3adf9d9441361e5cc1dc220ab89cc94cdf11a0edfa81991a8c7f543da555f6a30ed1f024cd873f70267b5d18e20c2ad22ca2833f39aa80ae40afe571f377e91d"),
        Release(major: 11, version: "11.0.1",
                x64SHA512: "67b50fb87a8df58cdd7e346575f89567ce89812af7bca319583868cc6f48fd75472d98477392a5f2a488c9d7819f5b880e15d8426b528fe4f51359cc4f3ab9ad",
                x86SHA512: "15e4b87531d7bebbd3f82cf095a098728c9536f92f831614b799d6fcb5a0d80382aa91d3bac222c1b4ef31aa9a0ad1e792951069ed325942d29586a9bd4bbde3"),
    ]

    /// Download size of one installer, for confirmation text.
    public static let approximateMegabytes = 60

    /// What a program that couldn't start asked for.
    public struct Need: Equatable, Sendable {
        public let major: Int
        public let x86: Bool
        public init(major: Int, x86: Bool) { self.major = major; self.x86 = x86 }
        /// The finding's subject: "dotnet-desktop-9-x64".
        public var subject: String { "dotnet-desktop-\(major)-\(x86 ? "x86" : "x64")" }
        public var name: String { ".NET \(major) Desktop Runtime\(x86 ? " (32-bit)" : "")" }
    }

    /// The address the starter prints for the missing runtime (Wine logs it from the Windows event log):
    /// "https://aka.ms/dotnet-core-applaunch?missing_runtime=true&arch=x64&rid=win-x64&os=win10&apphost_version=9.0.12",
    /// or with "framework=Microsoft.WindowsDesktop.App&framework_version=8.0.0" when another version is installed.
    /// The group is the address's query, which `need(query:)` reads.
    static let launchFailure = #"dotnet-core-applaunch\?([A-Za-z0-9_.=&%-]+)"#

    /// The version's first number in such a query: the framework's when it names one, else the starter's own.
    static func major(inQuery query: String) -> String? {
        let pairs = Dictionary(query.split(separator: "&").compactMap { pair -> (String, String)? in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }, uniquingKeysWith: { a, _ in a })
        return (pairs["framework_version"] ?? pairs["apphost_version"])?.split(separator: ".").first.map(String.init)
    }

    public static func need(query: String) -> Need? {
        guard let major = major(inQuery: query) else { return nil }
        return need(arch: query.contains("arch=x86") ? "x86" : "x64", major: major)
    }

    public static func need(arch: String, major: String) -> Need? {
        guard let major = Int(major), major >= 5 else { return nil }
        return Need(major: major, x86: arch.lowercased() == "x86")
    }

    public static func need(subject: String) -> Need? {
        let parts = subject.split(separator: "-")
        guard parts.count == 4, parts[0] == "dotnet", parts[1] == "desktop" else { return nil }
        return need(arch: String(parts[3]), major: String(parts[2]))
    }

    /// The pinned release for a major version; nil for one Alloy has no checksum for (5 and 7, long out of support).
    public static func release(for need: Need) -> Release? { releases.first { $0.major == need.major } }

    /// True once the environment holds a Desktop Runtime of that major version.
    public static func isInstalled(_ need: Need, in prefix: WinePrefix, fileManager: FileManager = .default) -> Bool {
        let folder = prefix.path.appendingPathComponent("drive_c/\(need.x86 ? "Program Files (x86)" : "Program Files")/dotnet/shared/Microsoft.WindowsDesktop.App")
        let versions = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        return versions.contains { $0.hasPrefix("\(need.major).") }
    }

    static func sha512(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA512()
        while let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Downloads the installer from Microsoft (unless a verified copy is in `downloads`), runs it silently and checks
    /// that the runtime is there afterwards.
    public static func install(_ need: Need, into prefix: WinePrefix, runtime: WineRuntime, backend: WineBackend, downloads: URL,
                               progress: @Sendable (String) -> Void) async throws {
        guard prefix.isInitialized() else { throw AlloyError.prefixNotInitialized(name: prefix.name) }
        guard let release = release(for: need) else {
            throw AlloyError.downloadFailed("Alloy has no checked download for Microsoft's \(need.name).")
        }
        let fm = FileManager.default
        let name = release.fileName(x86: need.x86)
        let file = downloads.appendingPathComponent(name)
        if sha512(of: file) != release.sha512(x86: need.x86) {
            progress("Downloading \(name) from Microsoft…")
            try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
            try? fm.removeItem(at: file)
            let temporary = try await Downloader.download(release.url(x86: need.x86)) { _ in }
            guard sha512(of: temporary) == release.sha512(x86: need.x86) else {
                try? fm.removeItem(at: temporary)
                throw AlloyError.downloadFailed("The downloaded \(name) does not match Microsoft's published file, so it was not used.")
            }
            try fm.moveItem(at: temporary, to: file)
        }
        progress("Installing Microsoft \(need.name) in \(prefix.name)…")
        let temp = prefix.path.appendingPathComponent("drive_c/windows/temp")
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        let copy = temp.appendingPathComponent(name)
        try? fm.removeItem(at: copy)
        try fm.copyItem(at: file, to: copy)
        defer { try? fm.removeItem(at: copy) }
        let command = try backend.wineToolCommand([#"C:\windows\temp\"# + name, "/install", "/quiet", "/norestart"],
                                                  prefix: prefix, runtime: runtime)
        let session = LaunchSession(command: command, logFile: nil)
        try session.start()
        let state = session.waitUntilExit(timeout: 1800)
        guard isInstalled(need, in: prefix) else {
            throw AlloyError.downloadFailed("Microsoft's installer ended (\(state.summary.lowercased())), but \(need.name) is not in \(prefix.name).")
        }
    }
}
