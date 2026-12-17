import Foundation

public enum HostArchitecture: String, Codable, Sendable, CaseIterable {
    case arm64
    case x86_64
}

/// Reads Mach-O headers to tell whether a host binary (e.g. `wine`) needs Rosetta 2.
public enum MachOInspector {
    public enum Result: Equatable, Sendable {
        case machO([HostArchitecture])
        case script
        case unknown
    }

    public static func inspect(_ url: URL) -> Result {
        let resolved = url.resolvingSymlinksInPath()
        guard let handle = try? FileHandle(forReadingFrom: resolved) else { return .unknown }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 4096)) ?? Data()
        return inspect(data: data)
    }

    public static func inspect(data: Data) -> Result {
        let b = [UInt8](data)
        guard b.count >= 8 else { return .unknown }
        if b[0] == 0x23, b[1] == 0x21 { return .script } // "#!"
        let magicBE = UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3])
        switch magicBE {
        case 0xCFFA_EDFE, 0xCEFA_EDFE: // thin, little-endian 64/32-bit
            let cpu = UInt32(b[4]) | UInt32(b[5]) << 8 | UInt32(b[6]) << 16 | UInt32(b[7]) << 24
            return .machO(architecture(cpu).map { [$0] } ?? [])
        case 0xCAFE_BABE, 0xCAFE_BABF: // fat (big-endian)
            let count = Int(readBE32(b, 4))
            let entrySize = magicBE == 0xCAFE_BABF ? 32 : 20
            var archs: [HostArchitecture] = []
            for i in 0..<min(count, 16) {
                let offset = 8 + i * entrySize
                guard offset + 4 <= b.count else { break }
                if let a = architecture(readBE32(b, offset)) { archs.append(a) }
            }
            return .machO(archs)
        default:
            return .unknown
        }
    }

    /// The lowest macOS a Mach-O file says it was built to run on (LC_BUILD_VERSION, or the older
    /// LC_VERSION_MIN_MACOSX). For a universal file, the Intel part's when there is one: Wine loads that one.
    public static func minimumMacOS(of url: URL) -> (major: Int, minor: Int)? {
        guard let handle = try? FileHandle(forReadingFrom: url.resolvingSymlinksInPath()) else { return nil }
        defer { try? handle.close() }
        func read(_ offset: UInt64, _ count: Int) -> [UInt8] {
            guard (try? handle.seek(toOffset: offset)) != nil else { return [] }
            return [UInt8]((try? handle.read(upToCount: count)) ?? Data())
        }
        let head = read(0, 4096)
        guard head.count >= 32 else { return nil }
        var start: UInt64 = 0
        let magic = readBE32(head, 0)
        if magic == 0xCAFE_BABE || magic == 0xCAFE_BABF {
            let wide = magic == 0xCAFE_BABF, entry = wide ? 32 : 20
            var chosen: UInt64?
            for i in 0..<min(Int(readBE32(head, 4)), 16) {
                let o = 8 + i * entry
                guard o + entry <= head.count else { break }
                let offset = wide ? UInt64(readBE32(head, o + 8)) << 32 | UInt64(readBE32(head, o + 12)) : UInt64(readBE32(head, o + 8))
                if architecture(readBE32(head, o)) == .x86_64 { chosen = offset; break }
                if chosen == nil { chosen = offset }
            }
            guard let chosen else { return nil }
            start = chosen
        }
        return minimumMacOS(slice: read(start, 64 << 10))
    }

    /// The same from one architecture's bytes, starting at its Mach-O header.
    static func minimumMacOS(slice b: [UInt8]) -> (major: Int, minor: Int)? {
        func le32(_ o: Int) -> UInt32 { UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24 }
        guard b.count >= 32, le32(0) == 0xFEED_FACF else { return nil }
        var offset = 32
        for _ in 0..<Int(min(le32(16), 4096)) {
            guard offset + 16 <= b.count else { return nil }
            let command = le32(offset), size = Int(le32(offset + 4))
            // LC_BUILD_VERSION: platform (1 is macOS), then the minimum version as xxxx.yy.zz.
            if command == 0x32, le32(offset + 8) == 1 { let v = le32(offset + 12); return (Int(v >> 16), Int(v >> 8 & 0xff)) }
            if command == 0x24 { let v = le32(offset + 8); return (Int(v >> 16), Int(v >> 8 & 0xff)) }
            guard size >= 8 else { return nil }
            offset += size
        }
        return nil
    }

    static func architecture(_ cpu: UInt32) -> HostArchitecture? {
        switch cpu {
        case 0x0100_000C: return .arm64
        case 0x0100_0007: return .x86_64
        default: return nil
        }
    }

    static func readBE32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3])
    }
}
