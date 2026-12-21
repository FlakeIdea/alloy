import Foundation

/// Microsoft's .NET Framework 4.8, for .NET programs Wine Mono can't run: mixed C++/.NET assemblies such as the CEF3
/// browser in Assetto Corsa's launcher fail under Mono with "Could not load file or assembly" (WineHQ bug 58033).
/// The steps are winetricks' dotnet40 + dotnet48: remove Wine Mono, install 4.0 as Windows XP, then 4.8 as Windows 7,
/// and use Microsoft's mscoree.dll. Both installers come from Microsoft and are accepted only with the SHA-256
/// winetricks pins. It replaces Wine Mono for the whole environment, so it is only installed when the player asks.
public enum DotNetFramework {
    public struct Installer: Sendable {
        public let fileName: String
        public let url: URL
        public let sha256: String
        public let arguments: [String]
        /// The Windows version the installer expects while it runs.
        public let windowsVersion: String
    }

    static let installers: [Installer] = [
        Installer(fileName: "dotNetFx40_Full_x86_x64.exe",
                  url: URL(string: "https://download.microsoft.com/download/9/5/A/95A9616B-7A37-4AF6-BC36-D6EA96C8DAAE/dotNetFx40_Full_x86_x64.exe")!,
                  sha256: "65e064258f2e418816b304f646ff9e87af101e4c9552ab064bb74d281c38659f",
                  arguments: ["/q", "/c:install.exe /q"], windowsVersion: "winxp64"),
        Installer(fileName: "ndp48-x86-x64-allos-enu.exe",
                  url: URL(string: "https://download.visualstudio.microsoft.com/download/pr/7afca223-55d2-470a-8edc-6a1739ae3252/abd170b4b0ec15ad0222a809b761a036/ndp48-x86-x64-allos-enu.exe")!,
                  sha256: "95889d6de3f2070c07790ad6cf2000d33d9a1bdfc6a381725ab82ab1c314fd53",
                  arguments: ["/sfxlang:1027", "/q", "/norestart"], windowsVersion: "win7"),
    ]

    /// Download size of both installers, for confirmation text.
    public static let approximateMegabytes = 118

    /// .NET Framework 4.8's release number; the registry's Release value is at least this once it is installed.
    static let release48 = 528040

    /// Written by Alloy once 4.8 is installed and checked.
    static let marker = "drive_c/windows/alloy-dotnet48.installed"

    public static func isInstalled(in prefix: WinePrefix) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: prefix.path.appendingPathComponent(marker).path)
            && fm.fileExists(atPath: prefix.path.appendingPathComponent("drive_c/windows/Microsoft.NET/Framework/v4.0.30319/clr.dll").path)
    }

    /// A .NET program failed to load one of its assemblies. Under Wine Mono that is usually an assembly Mono can't
    /// load at all (mixed C++/.NET), which Microsoft's .NET Framework can. The group is the assembly's name.
    static let assemblyFailure = #"(?:TypeLoadException|FileNotFoundException|BadImageFormatException|FileLoadException).*Could not load file or assembly '([^,']+)"#

    public static func verifiedInstaller(_ installer: Installer, in downloads: URL) -> URL? {
        let file = downloads.appendingPathComponent(installer.fileName)
        return RuntimeInstaller.sha256(of: file) == installer.sha256 ? file : nil
    }

    static func download(_ installer: Installer, to downloads: URL) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        let file = downloads.appendingPathComponent(installer.fileName)
        try? fm.removeItem(at: file)
        let temporary = try await Downloader.download(installer.url) { _ in }
        guard RuntimeInstaller.sha256(of: temporary) == installer.sha256 else {
            try? fm.removeItem(at: temporary)
            throw AlloyError.downloadFailed("The downloaded \(installer.fileName) does not match Microsoft's published file, so it was not used.")
        }
        try fm.moveItem(at: temporary, to: file)
        return file
    }

    /// Wine Mono's entries in `uninstaller --list` output: "{GUID}|||Wine Mono Runtime".
    static func monoEntries(inUninstallerList text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.components(separatedBy: "|||")
            guard parts.count >= 2, parts[1].hasPrefix("Wine Mono") else { return nil }
            let id = parts[0].trimmingCharacters(in: .whitespaces)
            return id.hasPrefix("{") ? id : nil
        }
    }

    /// The Release value in `reg query … /v Release` output ("Release    REG_DWORD    0x80ea8").
    static func release(inRegQuery text: String) -> Int? {
        guard let r = text.range(of: #"Release\s+REG_DWORD\s+0x([0-9a-fA-F]+)"#, options: .regularExpression) else { return nil }
        return Int(text[r].split(separator: "x").last.map(String.init) ?? "", radix: 16)
    }

    /// Downloads both installers (unless verified copies are in `downloads`) and installs .NET 4.8 in the prefix.
    public static func install(into prefix: WinePrefix, runtime: WineRuntime, backend: WineBackend, downloads: URL,
                               progress: @escaping @Sendable (String) -> Void) async throws {
        guard prefix.isInitialized() else { throw AlloyError.prefixNotInitialized(name: prefix.name) }
        var files: [URL] = []
        for installer in installers {
            if let file = verifiedInstaller(installer, in: downloads) { files.append(file); continue }
            progress("Downloading \(installer.fileName) from Microsoft…")
            files.append(try await download(installer, to: downloads))
        }
        let fm = FileManager.default
        @discardableResult
        func run(_ arguments: [String], fusionBuiltin: Bool = false, timeout: TimeInterval = 300) throws -> LaunchSession {
            var command = try backend.wineToolCommand(arguments, prefix: prefix, runtime: runtime)
            if fusionBuiltin { command.environment["WINEDLLOVERRIDES"] = "fusion=b" }
            let session = LaunchSession(command: command, logFile: nil)
            try session.start()
            _ = session.waitUntilExit(timeout: timeout)
            return session
        }
        let previous = WindowsVersion.current(in: prefix) ?? .win10

        progress("Removing Wine Mono from \(prefix.name)…")
        // The list is read again before each removal: removing "Wine Mono Runtime" takes "Wine Mono Windows Support"
        // with it, and asking Wine to remove an entry that is gone puts up an error box ("The application with GUID
        // ... was not found") that waits for a click and held the whole install up (19 Dec).
        var monoIDs: [String] = []
        while true {
            let list = try run(["uninstaller", "--list"], timeout: 120)
            guard let id = monoEntries(inUninstallerList: list.fullLog).first(where: { !monoIDs.contains($0) }) else { break }
            monoIDs.append(id)
            try run(["uninstaller", "--remove", id], timeout: 300)
        }
        if !monoIDs.isEmpty {
            for key in [#"HKLM\Software\Microsoft\NET Framework Setup\NDP\v3.5"#, #"HKLM\Software\Microsoft\NET Framework Setup\NDP\v4"#] {
                try run(["reg", "delete", key, "/f"], timeout: 60)
            }
        }
        for folder in ["system32", "syswow64"] {
            let dll = prefix.path.appendingPathComponent("drive_c/windows/\(folder)/mscoree.dll")
            if fm.fileExists(atPath: dll.path), !BinaryScan.find(["WINE_MONO_OVERRIDES"], in: dll).isEmpty {
                try? fm.removeItem(at: dll)
            }
        }

        let temp = prefix.path.appendingPathComponent("drive_c/windows/temp")
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? run(["winecfg", "-v", previous.rawValue], timeout: 120) }
        for (installer, file) in zip(installers, files) {
            let copy = temp.appendingPathComponent(installer.fileName)
            try? fm.removeItem(at: copy)
            try fm.copyItem(at: file, to: copy)
            defer { try? fm.removeItem(at: copy) }
            try run(["winecfg", "-v", installer.windowsVersion], timeout: 120)
            progress(installer === installers.first
                ? "Installing Microsoft .NET Framework 4.0 in \(prefix.name) (this takes several minutes)…"
                : "Installing Microsoft .NET Framework 4.8 in \(prefix.name) (this takes several minutes)…")
            try run([#"C:\windows\temp\"# + installer.fileName] + installer.arguments, fusionBuiltin: true, timeout: 3600)
            if installer === installers.first {
                let full = #"HKLM\Software\Microsoft\NET Framework Setup\NDP\v4\Full"#
                try run(["reg", "add", #"HKCU\Software\Wine\DllOverrides"#, "/v", "mscoree", "/d", "native", "/f"], timeout: 60)
                try run(["reg", "add", full, "/v", "Install", "/t", "REG_DWORD", "/d", "1", "/f"], timeout: 60)
                try run(["reg", "add", full, "/v", "Version", "/t", "REG_SZ", "/d", "4.0.30319", "/f"], timeout: 60)
                for key in [#"HKLM\Software\Microsoft\.NETFramework"#, #"HKLM\Software\Wow6432Node\.NETFramework"#] {
                    try run(["reg", "add", key, "/v", "OnlyUseLatestCLR", "/t", "REG_DWORD", "/d", "1", "/f"], timeout: 60)
                }
            }
        }
        let query = try run(["reg", "query", #"HKLM\Software\Microsoft\NET Framework Setup\NDP\v4\Full"#, "/v", "Release"], timeout: 60)
        guard let release = release(inRegQuery: query.fullLog), release >= release48 else {
            throw AlloyError.downloadFailed("Microsoft's .NET Framework 4.8 installer ended, but \(prefix.name) does not report .NET 4.8.")
        }
        try Data().write(to: prefix.path.appendingPathComponent(marker))
    }
}

private extension DotNetFramework.Installer {
    static func === (a: Self, b: Self?) -> Bool { a.fileName == b?.fileName }
}
