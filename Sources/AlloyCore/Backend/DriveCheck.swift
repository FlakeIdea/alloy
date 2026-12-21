import Foundation
import IOKit

/// What kind of drive a folder is on, so Alloy can say before it puts its engine or games there that the drive
/// would make them slow. Three things are looked at: the drive's format, what macOS says the drive is (a spinning
/// hard disk or solid state), and, for an external drive, a short measurement, because most USB cases don't tell
/// macOS what is inside them and a fast drive on a slow cable is slow too.
public enum DriveCheck {
    public enum Verdict: Equatable, Sendable {
        /// The Mac's own drive, or an external one that measured fast.
        case fine
        /// A spinning hard disk: works, but games load slowly and stutter when they read new data.
        case hardDisk
        /// Solid state but slow to write: a USB 2 cable, hub or adapter, or a memory stick.
        case slowConnection
        /// So slow that the measurement didn't finish: a hard disk that is nearly full or failing, or a drive busy with
        /// something else.
        case tooSlow
        /// A network drive: slow and gone whenever the network is.
        case network
        /// Formatted for Windows or cameras (ExFAT, FAT, NTFS): can't hold what Alloy needs.
        case wrongFormat(String)
        /// Case-sensitive: many Windows games break on it.
        case caseSensitive
        case readOnly

        /// Alloy refuses these; the others are warnings the person can go past.
        public var refuses: Bool {
            switch self {
            case .wrongFormat, .caseSensitive, .readOnly: return true
            default: return false
            }
        }
        public var warns: Bool { self != .fine && !refuses }
    }

    public struct Facts: Equatable, Sendable {
        public var volumeName: String
        public var isInternal: Bool
        public var isLocal: Bool
        public var isReadOnly: Bool
        public var caseSensitive: Bool
        /// The file system's short name as the kernel gives it: "apfs", "hfs", "exfat", "msdos", "ntfs", "smbfs".
        public var format: String
        /// What macOS says the drive is; nil when the drive's case doesn't say (most USB hard disks).
        public var rotational: Bool?

        public init(volumeName: String, isInternal: Bool, isLocal: Bool = true, isReadOnly: Bool = false,
                    caseSensitive: Bool = false, format: String, rotational: Bool? = nil) {
            self.volumeName = volumeName; self.isInternal = isInternal; self.isLocal = isLocal
            self.isReadOnly = isReadOnly; self.caseSensitive = caseSensitive; self.format = format; self.rotational = rotational
        }
    }

    public struct Speed: Equatable, Sendable {
        /// Megabytes a second written in one piece.
        public var writeMBps: Double
        /// The usual wait for a small read somewhere else in a file, in milliseconds: a hard disk has to move its
        /// head (5 to 15 ms), solid state doesn't (well under 1 ms).
        public var seekMs: Double
        public init(writeMBps: Double, seekMs: Double) { self.writeMBps = writeMBps; self.seekMs = seekMs }
    }

    public struct Report: Equatable, Sendable {
        public var facts: Facts
        public var speed: Speed?
        public var verdict: Verdict
    }

    /// A read that waits this long is a head moving.
    static let hardDiskSeekMs = 3.0
    /// Below this, writing is slower than any SSD on a USB 3 port (a USB 2 link tops out near 40 MB/s).
    static let slowWriteMBps = 70.0

    /// The verdict from what is known. No measurement is needed for the Mac's own drive.
    public static func verdict(facts: Facts, speed: Speed?) -> Verdict {
        if !facts.isLocal { return .network }
        if facts.isReadOnly { return .readOnly }
        if !["apfs", "hfs"].contains(facts.format.lowercased()) { return .wrongFormat(formatName(facts.format)) }
        if facts.caseSensitive { return .caseSensitive }
        if facts.rotational == true { return .hardDisk }
        if let speed {
            if speed.seekMs >= hardDiskSeekMs { return .hardDisk }
            if speed.writeMBps < slowWriteMBps { return .slowConnection }
        }
        return .fine
    }

    static func formatName(_ short: String) -> String {
        switch short.lowercased() {
        case "exfat": return "ExFAT"
        case "msdos": return "FAT"
        case "ntfs", "ufsd_ntfs", "tuxera_ntfs": return "NTFS"
        case "smbfs", "afpfs", "nfs", "webdav": return "a network share"
        default: return short.uppercased()
        }
    }

    // MARK: Words

    /// A short label for a row: "Fast drive", "Hard disk: not recommended".
    public static func label(_ verdict: Verdict) -> String {
        switch verdict {
        case .fine: return "Fast drive"
        case .hardDisk: return "Hard disk: not recommended"
        case .slowConnection: return "Slow connection: not recommended"
        case .tooSlow: return "Very slow drive: not recommended"
        case .network: return "Network drive: not recommended"
        case .wrongFormat(let name): return "Formatted as \(name): can't be used"
        case .caseSensitive: return "Case-sensitive drive: can't be used"
        case .readOnly: return "Read-only drive: can't be used"
        }
    }

    /// What it means for `what` ("Alloy's game engine", "your games") on the drive called `name`.
    public static func explanation(_ verdict: Verdict, name: String, what: String) -> String {
        switch verdict {
        case .fine:
            return "“\(name)” is fast enough for \(what)."
        case .hardDisk:
            return "“\(name)” is a spinning hard disk. With \(what) on it, games take much longer to start and load, and can stutter while they play. An SSD is recommended."
        case .slowConnection:
            return "“\(name)” writes slowly, as a drive does on a USB 2 cable, hub or adapter, or a memory stick. With \(what) on it, games start and load slowly. Plug the drive straight into the Mac with a USB-C (USB 3) cable and choose it again."
        case .tooSlow:
            return "“\(name)” is very slow: a small test write and read didn't finish in \(Int(measureLimit)) seconds. That is usual for a hard disk that is nearly full or wearing out, or a drive busy with something else. With \(what) on it, games would take very long to start and would stutter. An SSD is recommended."
        case .network:
            return "“\(name)” is a network drive. With \(what) on it, games load slowly and nothing starts when the network is away."
        case .wrongFormat(let format):
            return "“\(name)” is formatted as \(format), which can't hold the links and permissions Alloy needs. Use a drive formatted as APFS or Mac OS Extended (Disk Utility › Erase)."
        case .caseSensitive:
            return "“\(name)” is case-sensitive, and many Windows games break on such a drive. Use a drive formatted as APFS or Mac OS Extended without case-sensitivity."
        case .readOnly:
            return "Alloy can't write to “\(name)”."
        }
    }

    // MARK: Looking at the drive

    /// Everything at once: the facts, a measurement when the drive is external and usable, and the verdict.
    /// Writes and removes one file of up to 64 MB in `folder` (which must exist); takes under five seconds. Not for the
    /// main thread.
    public static func inspect(_ folder: URL, fileManager fm: FileManager = .default) -> Report? {
        guard let facts = facts(of: folder) else { return nil }
        let early = verdict(facts: facts, speed: nil)
        guard early == .fine, !facts.isInternal else { return Report(facts: facts, speed: nil, verdict: early) }
        // The measurement can't be stopped once a write is under way, so it runs beside this thread and is left to
        // finish (and remove its file) on its own when it takes too long.
        let box = SpeedBox()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.set(measure(in: folder, fileManager: fm))
            done.signal()
        }
        if done.wait(timeout: .now() + measureLimit) == .timedOut {
            return Report(facts: facts, speed: nil, verdict: .tooSlow)
        }
        let speed = box.get()
        return Report(facts: facts, speed: speed, verdict: verdict(facts: facts, speed: speed))
    }

    /// Seconds the measurement may take before the drive is called too slow.
    static let measureLimit: TimeInterval = 6

    private final class SpeedBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Speed?
        func set(_ speed: Speed?) { lock.withLock { value = speed } }
        func get() -> Speed? { lock.withLock { value } }
    }

    public static func facts(of folder: URL) -> Facts? {
        let url = folder.resolvingSymlinksInPath()
        guard let values = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeIsInternalKey, .volumeIsLocalKey,
                                                             .volumeIsReadOnlyKey, .volumeSupportsCaseSensitiveNamesKey]) else { return nil }
        var info = statfs()
        guard statfs(url.path, &info) == 0 else { return nil }
        let format = withUnsafeBytes(of: &info.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let device = withUnsafeBytes(of: &info.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let isInternal = values.volumeIsInternal ?? false
        return Facts(volumeName: values.volumeName ?? url.lastPathComponent, isInternal: isInternal,
                     isLocal: values.volumeIsLocal ?? true, isReadOnly: values.volumeIsReadOnly ?? false,
                     caseSensitive: values.volumeSupportsCaseSensitiveNames ?? false, format: format,
                     rotational: mediumIsRotational(device: device))
    }

    /// "Medium Type" of the device behind `/dev/diskNsM`, as its driver reports it; nil when it reports nothing.
    static func mediumIsRotational(device: String) -> Bool? {
        guard device.hasPrefix("/dev/") else { return nil }
        let name = String(device.dropFirst(5))
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, name) else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        guard let found = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "Device Characteristics" as CFString,
                                                          kCFAllocatorDefault, options) as? [String: Any],
              let medium = found["Medium Type"] as? String else { return nil }
        if medium == "Rotational" { return true }
        if medium == "Solid State" { return false }
        return nil
    }

    /// Writes up to 64 MB past the system's cache, then reads small pieces from scattered places in it. Nil when the
    /// folder can't be written to.
    public static func measure(in folder: URL, fileManager fm: FileManager = .default) -> Speed? {
        // A check that was cut short (Alloy quit while a slow drive was still writing) leaves its file: cleared here.
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(".alloy-drive-check-") {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
        let file = folder.appendingPathComponent(".alloy-drive-check-\(UUID().uuidString.prefix(8))")
        let fd = open(file.path, O_CREAT | O_RDWR | O_TRUNC, 0o600)
        guard fd >= 0 else { return nil }
        defer { close(fd); unlink(file.path) }
        _ = fcntl(fd, F_NOCACHE, 1)
        let block = 1 << 18, blocks = 256
        guard let buffer = valloc(block) else { return nil }
        defer { free(buffer) }
        // Not all zeroes, so a drive that stores nothing for empty blocks is still made to write.
        var seed: UInt64 = 0x9E3779B97F4A7C15
        let words = buffer.bindMemory(to: UInt64.self, capacity: block / 8)
        for i in 0..<(block / 8) { seed = seed &* 6364136223846793005 &+ 1442695040888963407; words[i] = seed }
        let start = DispatchTime.now().uptimeNanoseconds
        // At most about two seconds of writing: a very slow drive is known to be slow long before 64 MB are on it.
        var written = 0
        while written < blocks {
            guard write(fd, buffer, block) == block else { return nil }
            written += 1
            if written >= 2, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9 > 2 { break }
        }
        _ = fsync(fd)
        let wrote = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        let writeMBps = Double(written * block) / 1_048_576 / max(wrote, 0.001)

        var waits: [Double] = []
        let small = 4096
        let readStart = DispatchTime.now().uptimeNanoseconds
        for i in 0..<24 {
            // Enough is known after a second and a half of waiting, as long as a few reads are in.
            if i >= 3, Double(DispatchTime.now().uptimeNanoseconds - readStart) / 1e9 > 1.5 { break }
            // Far apart and never in order, so a hard disk has to move its head for each.
            let slot = (i * 37 + 11) % (written * 16)
            let offset = off_t(slot) * off_t(block / 16) / off_t(small) * off_t(small)
            let t = DispatchTime.now().uptimeNanoseconds
            guard pread(fd, buffer, small, offset) == small else { return nil }
            waits.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6)
        }
        waits.sort()
        return Speed(writeMBps: writeMBps, seekMs: waits[waits.count / 2])
    }
}
