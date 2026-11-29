import Foundation

/// Windows app packages (.msix and .appx, and bundles of them) that developers hand out as files outside the Microsoft
/// Store. Alloy reads the package's manifest, unpacks the program into its own environment and adds it to the library.
/// Nothing in the package runs until the person starts it.
///
/// Encrypted packages are refused: Microsoft Store and Xbox / Game Pass downloads are encrypted and tied to a Microsoft
/// licence, and Alloy doesn't decrypt them. Universal Windows (UWP) apps are refused too, because Wine has no Windows
/// Runtime to run them.
public enum AppPackage {
    public static let fileExtensions = ["msix", "appx", "msixbundle", "appxbundle"]
    /// Encrypted package files: Store and Xbox downloads.
    static let encryptedExtensions: Set<String> = ["emsix", "eappx", "emsixbundle", "eappxbundle", "msixvc", "xvc"]
    /// Package bookkeeping that isn't part of the program.
    static let metadataFiles: Set<String> = ["[content_types].xml", "appxblockmap.xml", "appxsignature.p7x"]

    public struct Info: Equatable, Sendable {
        public var identityName: String
        public var displayName: String
        public var publisher: String
        public var version: String
        /// x64, x86 or neutral.
        public var architecture: String
        /// The program to start, relative to the package, with "/" between folders.
        public var executable: String
        /// Other packages this one needs, such as Microsoft.VCLibs.
        public var dependencies: [String]
        /// For a bundle: the package inside it that suits this Mac.
        public var innerPackage: String?
    }

    public enum Problem: Error, LocalizedError, Equatable {
        case encrypted
        case notAPackage
        case architecture(String)
        case universalApp
        case noProgram
        case unsafePath(String)
        case alreadyInstalled(String)
        case unpackFailed(String)

        public var errorDescription: String? {
            switch self {
            case .encrypted:
                return "This package is encrypted. Microsoft Store and Xbox / Game Pass downloads are encrypted and tied to a Microsoft licence, so Alloy can't install them. Packages that developers hand out as files on their own website work."
            case .notAPackage:
                return "This isn't a Windows app package Alloy can read (.msix, .appx or a bundle of them)."
            case .architecture(let arch):
                return "This package is built for \(arch) Windows only. Alloy runs Windows programs built for Intel and AMD processors (x64 or x86). Ask the developer for an x64 package."
            case .universalApp:
                return "This is a Universal Windows app (UWP). Those need the Windows Runtime, which Wine doesn't have, so it can't run in Alloy. Ask the developer for a desktop (Win32) version."
            case .noProgram:
                return "This package doesn't contain a program to start. It may be a framework or language pack that other apps use."
            case .unsafePath(let name):
                return "The package was not installed: it contains a file that would be unpacked outside its folder (\(name))."
            case .alreadyInstalled(let name):
                return "\(name) is already installed in this environment."
            case .unpackFailed(let message):
                return "The package could not be unpacked: \(message)"
            }
        }
    }

    public static func isPackage(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return fileExtensions.contains(ext) || encryptedExtensions.contains(ext)
    }

    // MARK: Reading a package

    /// Reads the package's manifest without unpacking it. Throws a `Problem` when Alloy can't install it.
    public static func inspect(_ url: URL) throws -> Info {
        let ext = url.pathExtension.lowercased()
        if encryptedExtensions.contains(ext) { throw Problem.encrypted }
        guard fileExtensions.contains(ext) else { throw Problem.notAPackage }
        // Plain packages are ZIP files. Encrypted ones start with their own header instead.
        guard isZip(url) else { throw Problem.encrypted }
        let entries = try list(url)
        guard let bundleManifest = entries.first(where: { decoded($0)?.lowercased() == "appxmetadata/appxbundlemanifest.xml" }) else {
            return try inspectPackage(url, entries: entries)
        }
        let manifest = try readEntry(bundleManifest, of: url)
        let reader = try ManifestReader.parse(manifest)
        guard reader.root == "Bundle" else { throw Problem.notAPackage }
        let file = try chooseFromBundle(reader.bundlePackages)
        guard let entry = entries.first(where: { decoded($0) == file }) else { throw Problem.notAPackage }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("alloy-package-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let inner = try extractEntry(entry, from: url, to: temporary)
        var info = try inspectPackage(inner, entries: try list(inner))
        info.innerPackage = entry
        return info
    }

    static func inspectPackage(_ url: URL, entries: [String]) throws -> Info {
        guard isZip(url) else { throw Problem.encrypted }
        guard let manifestEntry = entries.first(where: { decoded($0)?.lowercased() == "appxmanifest.xml" }) else {
            throw Problem.notAPackage
        }
        return try info(fromManifest: try readEntry(manifestEntry, of: url), entries: entries)
    }

    /// The package details from AppxManifest.xml; `entries` are the package's file names, to check the program is there.
    static func info(fromManifest data: Data, entries: [String]) throws -> Info {
        let reader = try ManifestReader.parse(data)
        guard reader.root == "Package", let identityName = reader.identity["Name"], !identityName.isEmpty else { throw Problem.notAPackage }
        let architecture = (reader.identity["ProcessorArchitecture"] ?? "neutral").lowercased()
        guard ["x64", "x86", "neutral"].contains(architecture) else { throw Problem.architecture(architecture.uppercased()) }
        guard !reader.applications.isEmpty else { throw Problem.noProgram }
        // Desktop programs in a package say so; anything else is a UWP app.
        let desktop = reader.applications.first { app in
            app["EntryPoint"] == "Windows.FullTrustApplication"
                || ["win32App", "packagedClassicApp"].contains(app["RuntimeBehavior"] ?? "")
        }
        guard let app = desktop else { throw Problem.universalApp }
        guard let raw = app["Executable"], let executable = safeRelativePath(raw, percentEncoded: false),
              executable.lowercased().hasSuffix(".exe") else { throw Problem.noProgram }
        let names = Set(entries.compactMap { decoded($0)?.lowercased() })
        guard names.contains(executable.lowercased()) else { throw Problem.noProgram }

        let fallbackName = identityName.split(separator: ".").last.map(String.init) ?? identityName
        let displayName = usable(reader.displayName) ?? fallbackName
        let publisher = usable(reader.publisherDisplayName) ?? commonName(reader.identity["Publisher"] ?? "") ?? "Unknown"
        return Info(identityName: identityName, displayName: displayName, publisher: publisher,
                    version: reader.identity["Version"] ?? "", architecture: architecture, executable: executable,
                    dependencies: reader.dependencies, innerPackage: nil)
    }

    /// The bundle's package for this Mac: an app package for x64, else x86, else any processor.
    static func chooseFromBundle(_ packages: [[String: String]]) throws -> String {
        let apps = packages.filter { ($0["Type"] ?? "application").lowercased() == "application" }
        for arch in ["x64", "x86", "neutral"] {
            if let file = apps.first(where: { ($0["Architecture"] ?? "neutral").lowercased() == arch })?["FileName"],
               let safe = safeRelativePath(file, percentEncoded: false), !safe.contains("/") {
                return safe
            }
        }
        if let other = apps.first?["Architecture"] { throw Problem.architecture(other.uppercased()) }
        throw Problem.noProgram
    }

    // MARK: Installing

    /// Unpacks the program into `Program Files` in the environment and returns its library entry. The package's own
    /// bookkeeping files are left out, and any file whose name would land outside the folder stops the install
    /// before anything is unpacked. Nothing is run.
    public static func install(_ package: URL, info: Info, name: String, into prefix: WinePrefix,
                               fileManager: FileManager = .default) throws -> Game {
        let driveC = prefix.path.appendingPathComponent("drive_c")
        let folderName = safeFolderName(info.identityName)
        let target = driveC.appendingPathComponent("Program Files").appendingPathComponent(folderName)
        guard !fileManager.fileExists(atPath: target.path) else { throw Problem.alreadyInstalled(info.displayName) }
        let staging = driveC.appendingPathComponent(".alloy-package-\(UUID().uuidString)")
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }

        var source = package
        if let inner = info.innerPackage {
            source = try extractEntry(inner, from: package, to: staging.appendingPathComponent("bundle"))
        }
        guard isZip(source) else { throw Problem.encrypted }
        let entries = try list(source)
        for entry in entries where safeRelativePath(entry) == nil { throw Problem.unsafePath(entry) }

        let unpacked = staging.appendingPathComponent("files")
        try fileManager.createDirectory(at: unpacked, withIntermediateDirectories: true)
        try untar(source, to: unpacked)
        do {
            try moveFiles(from: unpacked, to: target, fileManager: fileManager)
            copySystemLibraries(in: target, nextTo: info.executable, fileManager: fileManager)
            let program = target.appendingPathComponent(info.executable)
            guard fileManager.fileExists(atPath: program.path) else { throw Problem.noProgram }
            if let machine = try? PEInspector.inspect(program).machine, !machine.isSupportedByWineOnMac {
                throw Problem.architecture(machine.rawValue)
            }
        } catch {
            try? fileManager.removeItem(at: target)
            throw error
        }
        var game = Game(name: name, folder: target, executableRelativePath: info.executable, prefixID: prefix.id,
                        artwork: ArtworkFinder.find(in: target))
        game.notes = "Installed from the package \(package.lastPathComponent) (\(info.publisher), version \(info.version))."
        if !info.dependencies.isEmpty { game.notes += " It lists these Microsoft packages as needed: \(info.dependencies.joined(separator: ", "))." }
        return game
    }

    /// Moves every file to its decoded name under `target`. Links are refused: a package never needs one.
    static func moveFiles(from unpacked: URL, to target: URL, fileManager: FileManager) throws {
        let root = unpacked.standardizedFileURL.resolvingSymlinksInPath()
        let base = root.path + "/"
        guard let walker = fileManager.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey]) else {
            throw Problem.unpackFailed("its files could not be read.")
        }
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        for case let url as URL in walker {
            let relative = String(url.standardizedFileURL.path.dropFirst(base.count))
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            if values.isSymbolicLink == true { throw Problem.unsafePath(relative) }
            guard values.isRegularFile == true else { continue }
            guard let clean = safeRelativePath(relative) else { throw Problem.unsafePath(relative) }
            if metadataFiles.contains(clean.lowercased()) || clean.lowercased().hasPrefix("appxmetadata/") { continue }
            let destination = target.appendingPathComponent(clean)
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.moveItem(at: url, to: destination)
        }
    }

    /// Packaged programs keep the Windows system libraries they bring in VFS/SystemX64 and friends, which Windows maps
    /// into System32. Wine has no such mapping, so they're copied next to the program, where Windows looks first.
    static func copySystemLibraries(in target: URL, nextTo executable: String, fileManager: FileManager) {
        let programFolder = target.appendingPathComponent(executable).deletingLastPathComponent()
        for folder in ["VFS/SystemX64", "VFS/SystemX86", "VFS/System"] {
            let source = target.appendingPathComponent(folder)
            guard let files = try? fileManager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) else { continue }
            for file in files where file.pathExtension.lowercased() == "dll" {
                let destination = programFolder.appendingPathComponent(file.lastPathComponent)
                if !fileManager.fileExists(atPath: destination.path) { try? fileManager.copyItem(at: file, to: destination) }
            }
        }
    }

    // MARK: Names

    /// A file name from the package, made relative and checked: nil when it is absolute, empty, or would climb out of
    /// its folder ("..", a drive letter). Package file names are percent-encoded ("My%20App.exe"); the manifest's aren't.
    static func safeRelativePath(_ raw: String, percentEncoded: Bool = true) -> String? {
        let text = percentEncoded ? (raw.removingPercentEncoding ?? raw) : raw
        guard !text.isEmpty,
              !text.hasPrefix("/"), !text.hasPrefix("\\"), !text.contains("\0") else { return nil }
        var parts = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
        if parts.last == "" { parts.removeLast() }   // a folder entry, "Assets/"
        guard !parts.isEmpty else { return nil }
        for part in parts where part.isEmpty || part == "." || part == ".." || part.contains(":") { return nil }
        return parts.joined(separator: "/")
    }

    static func decoded(_ entry: String) -> String? { safeRelativePath(entry) }

    static func safeFolderName(_ name: String) -> String {
        let clean = String(name.map { $0.isLetter || $0.isNumber || "-_.".contains($0) ? $0 : "-" })
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return clean.isEmpty ? "App" : String(clean.prefix(80))
    }

    /// Names the manifest gives as "ms-resource:…" are looked up in the package's resources; Alloy uses a fallback.
    private static func usable(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed.lowercased().hasPrefix("ms-resource:") ? nil : trimmed
    }

    /// "CN=Example Ltd, O=Example Ltd, C=GB" → "Example Ltd".
    static func commonName(_ subject: String) -> String? {
        for part in subject.split(separator: ",") {
            let pair = part.trimmingCharacters(in: .whitespaces)
            if pair.uppercased().hasPrefix("CN=") {
                let value = pair.dropFirst(3).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    // MARK: ZIP access through the system's bsdtar

    static func isZip(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return ((try? handle.read(upToCount: 4)) ?? Data()).starts(with: [0x50, 0x4B, 0x03, 0x04])
    }

    static func list(_ archive: URL) throws -> [String] {
        let output = try tar(["-tf", archive.path])
        return String(decoding: output, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    static func readEntry(_ entry: String, of archive: URL) throws -> Data {
        try tar(["-xOf", archive.path, "--", entry])
    }

    /// Unpacks one entry into `folder` and returns it.
    static func extractEntry(_ entry: String, from archive: URL, to folder: URL) throws -> URL {
        guard safeRelativePath(entry) != nil else { throw Problem.unsafePath(entry) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try tar(["-xf", archive.path, "-C", folder.path, "--", entry])
        let url = folder.appendingPathComponent(entry)
        guard FileManager.default.fileExists(atPath: url.path) else { throw Problem.unpackFailed("\(entry) is missing from the bundle.") }
        return url
    }

    /// bsdtar also refuses absolute names and ".." on its own (unless told otherwise with -P), as a second check.
    static func untar(_ archive: URL, to folder: URL) throws {
        _ = try tar(["-xf", archive.path, "-C", folder.path])
    }

    private static func tar(_ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = arguments
        let output = Pipe()
        let errors = FileManager.default.temporaryDirectory.appendingPathComponent("alloy-tar-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: errors.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: errors) }
        let errorHandle = try FileHandle(forWritingTo: errors)
        defer { try? errorHandle.close() }
        process.standardOutput = output
        process.standardError = errorHandle
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = (try? String(contentsOf: errors, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw Problem.unpackFailed(message.isEmpty ? "tar stopped with code \(process.terminationStatus)." : String(message.prefix(300)))
        }
        return data
    }
}

/// Reads AppxManifest.xml or AppxBundleManifest.xml. Prefixes ("uap10:") are dropped from names, and external
/// entities are never loaded.
private final class ManifestReader: NSObject, XMLParserDelegate {
    var root: String?
    var identity: [String: String] = [:]
    var applications: [[String: String]] = []
    var dependencies: [String] = []
    var bundlePackages: [[String: String]] = []
    var displayName = ""
    var publisherDisplayName = ""
    private var path: [String] = []
    private var text = ""

    static func parse(_ data: Data) throws -> ManifestReader {
        let reader = ManifestReader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse() else { throw AppPackage.Problem.notAPackage }
        return reader
    }

    private static func local(_ name: String) -> String { name.split(separator: ":").last.map(String.init) ?? name }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let name = Self.local(elementName)
        if root == nil { root = name }
        var attrs: [String: String] = [:]
        for (key, value) in attributes where attrs[Self.local(key)] == nil { attrs[Self.local(key)] = value }
        switch name {
        case "Identity" where path.count == 1: identity = attrs
        case "Application" where path.last == "Applications": applications.append(attrs)
        case "PackageDependency": if let n = attrs["Name"] { dependencies.append(n) }
        case "Package" where path.last == "Packages": bundlePackages.append(attrs)
        default: break
        }
        path.append(name)
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = Self.local(elementName)
        if path.count == 3, path[1] == "Properties" {
            if name == "DisplayName" { displayName = text }
            if name == "PublisherDisplayName" { publisherDisplayName = text }
        }
        if !path.isEmpty { path.removeLast() }
        text = ""
    }
}
