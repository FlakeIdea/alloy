import Foundation

/// The DLLs a Windows program loads at start (its import table, and its delay-load table), read from the file without
/// running it. A text search for "d3d11.dll" also finds names in error messages and in code that is never used;
/// the import table says what the program really links to (DOOM Eternal imports vulkan-1.dll and no Direct3D).
public enum PEImports {
    /// Lowercased DLL names, or nil when the file isn't a PE image Alloy can read.
    public static func dlls(of url: URL) -> Set<String>? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        func read(_ offset: Int, _ count: Int) -> [UInt8] {
            guard offset >= 0, (try? handle.seek(toOffset: UInt64(offset))) != nil else { return [] }
            return [UInt8]((try? handle.read(upToCount: count)) ?? Data())
        }
        let header = read(0, 8192)
        guard header.count >= 0x40, header[0] == 0x4D, header[1] == 0x5A else { return nil }
        let pe = Int(u32(header, 0x3C))
        guard pe > 0, pe + 24 <= header.count, header[pe] == 0x50, header[pe + 1] == 0x45 else { return nil }
        let coff = pe + 4
        let sectionCount = Int(u16(header, coff + 2)), optionalSize = Int(u16(header, coff + 16))
        let optional = coff + 20
        guard optional + 2 <= header.count else { return nil }
        let magic = u16(header, optional)
        guard magic == 0x10b || magic == 0x20b else { return nil }
        let countOffset = optional + (magic == 0x20b ? 108 : 92), directories = countOffset + 4
        guard countOffset + 4 <= header.count else { return nil }
        let directoryCount = Int(u32(header, countOffset))
        func directory(_ index: Int) -> UInt32 {
            guard index < directoryCount, directories + index * 8 + 4 <= header.count else { return 0 }
            return u32(header, directories + index * 8)
        }
        let sectionTable = optional + optionalSize
        guard sectionCount <= 96, sectionTable + sectionCount * 40 <= header.count else { return nil }
        let sections = (0..<sectionCount).map { i -> (va: UInt32, size: UInt32, raw: UInt32) in
            let s = sectionTable + i * 40
            return (u32(header, s + 12), max(u32(header, s + 8), u32(header, s + 16)), u32(header, s + 20))
        }
        func fileOffset(_ rva: UInt32) -> Int? {
            guard rva != 0, let s = sections.first(where: { rva >= $0.va && rva < $0.va &+ $0.size }) else { return nil }
            return Int(rva - s.va) + Int(s.raw)
        }
        func name(at rva: UInt32) -> String? {
            guard let o = fileOffset(rva) else { return nil }
            let bytes = read(o, 256).prefix { $0 != 0 }
            guard !bytes.isEmpty, bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { return nil }
            return String(decoding: bytes, as: UTF8.self).lowercased()
        }
        var result = Set<String>()
        // IMAGE_IMPORT_DESCRIPTOR: 20 bytes, the DLL name's address at +12; a zeroed one ends the list.
        if let start = fileOffset(directory(1)) {
            let table = read(start, 20 * 1024)
            var i = 0
            while i + 20 <= table.count, i < 20 * 1024 {
                let nameRVA = u32(table, i + 12)
                if nameRVA == 0 && u32(table, i) == 0 && u32(table, i + 16) == 0 { break }
                if let n = name(at: nameRVA) { result.insert(n) }
                i += 20
            }
        }
        // Delay-load descriptors: 32 bytes, the DLL name's address at +4.
        if let start = fileOffset(directory(13)) {
            let table = read(start, 32 * 512)
            var i = 0
            while i + 32 <= table.count {
                let nameRVA = u32(table, i + 4)
                if nameRVA == 0 { break }
                if let n = name(at: nameRVA) { result.insert(n) }
                i += 32
            }
        }
        return result
    }

    /// Draws only with Vulkan: links to vulkan-1.dll and to no Direct3D or DXGI.
    public static func isVulkanOnly(_ dlls: Set<String>) -> Bool {
        dlls.contains("vulkan-1.dll") && !dlls.contains { $0.hasPrefix("d3d") || $0.hasPrefix("dxgi") || $0 == "ddraw.dll" || $0 == "opengl32.dll" }
    }

    static func u16(_ b: [UInt8], _ o: Int) -> UInt16 { UInt16(b[o]) | UInt16(b[o + 1]) << 8 }
    static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
    }
}
