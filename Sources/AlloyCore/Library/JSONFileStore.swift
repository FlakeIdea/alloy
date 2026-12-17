import Foundation

/// Reads and atomically writes a Codable value as pretty-printed JSON.
/// A corrupt file is preserved as `<name>.corrupt-<timestamp>` instead of being overwritten, once per content.
public struct JSONFileStore<Value: Codable> {
    public let fileURL: URL
    private let fileManager: FileManager

    public init(fileURL: URL, fileManager: FileManager = .default) {
        self.fileURL = fileURL
        self.fileManager = fileManager
    }

    public func load(default defaultValue: @autoclosure () -> Value) -> Value {
        loadNotingDamage(default: defaultValue()).value
    }

    /// A file that was there but couldn't be read as `Value`.
    public struct Damage: Equatable, Sendable {
        /// The copy kept of the damaged file, beside it; nil when no copy could be made.
        public let copy: URL?
    }

    /// The same as `load`, and says when the default was returned because the file is damaged (not when there is no
    /// file), so the caller can tell the person instead of quietly starting empty.
    public func loadNotingDamage(default defaultValue: @autoclosure () -> Value) -> (value: Value, damage: Damage?) {
        guard let data = try? Data(contentsOf: fileURL) else { return (defaultValue(), nil) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .deferredToDate
        if let value = try? decoder.decode(Value.self, from: data) { return (value, nil) }
        // Files that are read often (runtime manifests are read on every scan) would otherwise pile up copies.
        let folder = fileURL.deletingLastPathComponent()
        let prefix = fileURL.lastPathComponent + ".corrupt-"
        let existing = (try? fileManager.contentsOfDirectory(atPath: folder.path))?.filter { $0.hasPrefix(prefix) } ?? []
        if let same = existing.first(where: { (try? Data(contentsOf: folder.appendingPathComponent($0))) == data }) {
            return (defaultValue(), Damage(copy: folder.appendingPathComponent(same)))
        }
        let backup = fileURL.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
        let copied = (try? fileManager.copyItem(at: fileURL, to: backup)) != nil
        return (defaultValue(), Damage(copy: copied ? backup : nil))
    }

    public func save(_ value: Value) throws {
        do {
            try fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .deferredToDate  // exact round-trip
            try encoder.encode(value).write(to: fileURL, options: .atomic)
        } catch {
            throw AlloyError.persistenceFailed(error.localizedDescription)
        }
    }
}
