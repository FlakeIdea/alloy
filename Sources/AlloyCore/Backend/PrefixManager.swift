import Foundation

/// Manages Alloy's environments (Wine prefixes).
public final class PrefixManager {
    public let storageRoot: URL
    private let store: JSONFileStore<[WinePrefix]>
    private let fileManager = FileManager.default
    public private(set) var ownPrefixes: [WinePrefix]

    static let dxvkMarker = ".alloy-dxvk"

    public init(storageRoot: URL) {
        self.storageRoot = storageRoot
        store = JSONFileStore(fileURL: storageRoot.appendingPathComponent("prefixes.json"))
        ownPrefixes = store.load(default: [])
    }

    public var allPrefixes: [WinePrefix] { ownPrefixes }

    public func prefix(id: UUID) -> WinePrefix? { allPrefixes.first { $0.id == id } }

    /// Creates the folder and metadata. Run `initializePrefixCommand` afterwards to populate it.
    public func createPrefix(name: String, runtimeID: String?) throws -> WinePrefix {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = UUID()
        let slug = Self.slug(trimmed.isEmpty ? "prefix" : trimmed)
        let path = storageRoot.appendingPathComponent("Prefixes/\(slug)-\(id.uuidString.prefix(8))")
        // On a disk that isn't connected, creating the folder would put it on the Mac's own disk under /Volumes.
        if let disk = EnvironmentStorage.missingDisk(for: storageRoot) {
            throw AlloyError.persistenceFailed("Alloy keeps environments on “\(disk)”, which isn't connected. Connect it and try again.")
        }
        do {
            try fileManager.createDirectory(at: path, withIntermediateDirectories: true)
        } catch {
            throw AlloyError.persistenceFailed(error.localizedDescription)
        }
        let prefix = WinePrefix(id: id, name: trimmed.isEmpty ? "Prefix" : trimmed, path: path, runtimeID: runtimeID)
        ownPrefixes.append(prefix)
        try store.save(ownPrefixes)
        return prefix
    }

    public func update(_ prefix: WinePrefix) throws {
        guard let i = ownPrefixes.firstIndex(where: { $0.id == prefix.id }) else { return }
        ownPrefixes[i] = prefix
        try store.save(ownPrefixes)
    }

    /// Moves the prefix folder to the Trash (recoverable) and forgets it.
    public func trashPrefix(id: UUID) throws {
        guard let prefix = ownPrefixes.first(where: { $0.id == id }) else { throw AlloyError.prefixNotFound }
        if fileManager.fileExists(atPath: prefix.path.path) {
            try fileManager.trashItem(at: prefix.path, resultingItemURL: nil)
        }
        ownPrefixes.removeAll { $0.id == id }
        try store.save(ownPrefixes)
    }

    static func slug(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics
        let mapped = name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(mapped).split(separator: "-").joined(separator: "-")
        return String(collapsed.prefix(40)).lowercased()
    }

    // MARK: DXVK (reversible)

    public static func hasDXVKInstalled(_ prefix: WinePrefix) -> Bool {
        FileManager.default.fileExists(atPath: prefix.path.appendingPathComponent(dxvkMarker).path)
    }

    /// Copies DXVK DLLs (`x64/` → system32, `x32/` → syswow64), backing up the originals so it can be undone.
    public func installDXVK(from dxvkRoot: URL, into prefix: WinePrefix) throws {
        guard prefix.isInitialized() else { throw AlloyError.prefixNotInitialized(name: prefix.name) }
        let backup = prefix.path.appendingPathComponent("alloy-backup/dxvk")
        let pairs = [("x64", "system32"), ("x32", "syswow64")]
        var installed = 0
        do {
            for (source, target) in pairs {
                let src = dxvkRoot.appendingPathComponent(source)
                let dst = prefix.path.appendingPathComponent("drive_c/windows/\(target)")
                guard let dlls = try? fileManager.contentsOfDirectory(at: src, includingPropertiesForKeys: nil) else { continue }
                let backupDir = backup.appendingPathComponent(target)
                try fileManager.createDirectory(at: backupDir, withIntermediateDirectories: true)
                for dll in dlls where dll.pathExtension.lowercased() == "dll" {
                    let existing = dst.appendingPathComponent(dll.lastPathComponent)
                    let saved = backupDir.appendingPathComponent(dll.lastPathComponent)
                    if fileManager.fileExists(atPath: existing.path) {
                        if !fileManager.fileExists(atPath: saved.path) { try fileManager.copyItem(at: existing, to: saved) }
                        try fileManager.removeItem(at: existing)
                    }
                    try fileManager.copyItem(at: dll, to: existing)
                    installed += 1
                }
            }
        } catch {
            throw AlloyError.persistenceFailed("DXVK install failed: \(error.localizedDescription)")
        }
        guard installed > 0 else {
            throw AlloyError.graphicsBackendUnavailable(backend: "DXVK", reason: "No DLLs found in x64/ or x32/ of \(dxvkRoot.path).")
        }
        fileManager.createFile(atPath: prefix.path.appendingPathComponent(Self.dxvkMarker).path, contents: Data(dxvkRoot.path.utf8))
    }

    /// Restores the DLLs saved by `installDXVK`.
    public func uninstallDXVK(from prefix: WinePrefix) throws {
        let backup = prefix.path.appendingPathComponent("alloy-backup/dxvk")
        for target in ["system32", "syswow64"] {
            let dir = backup.appendingPathComponent(target)
            guard let saved = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            let dst = prefix.path.appendingPathComponent("drive_c/windows/\(target)")
            for file in saved {
                let target = dst.appendingPathComponent(file.lastPathComponent)
                try? fileManager.removeItem(at: target)
                try fileManager.copyItem(at: file, to: target)
            }
        }
        try? fileManager.removeItem(at: backup)
        try? fileManager.removeItem(at: prefix.path.appendingPathComponent(Self.dxvkMarker))
    }
}
