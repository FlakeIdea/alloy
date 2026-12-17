import Foundation

/// Wine shows every mounted disk to Windows programs as a drive letter (links in the environment's `dosdevices`
/// folder), and looks at each one when it starts. For an external drive that is a read of the person's files:
/// macOS asks them about it in Alloy's name, and a game or store app can then list the drive. Alloy's engine no
/// longer adds them (patches/wine/0017, `WINE_MOUNTED_VOLUMES`); this removes the ones older starts left behind.
/// Drive C: (the environment) and Z: (the Mac's own disk, which also reaches a game installed on another disk) stay.
public enum DriveLinks {
    /// Removes drive letters that point at other volumes, except one that holds `keeping` (the game's folder).
    /// Returns the letters removed.
    @discardableResult
    public static func removeOtherVolumes(in prefix: URL, keeping: URL? = nil, keepingLetters: Set<String> = [],
                                          fileManager: FileManager = .default) -> [String] {
        let devices = prefix.appendingPathComponent("dosdevices")
        guard let names = try? fileManager.contentsOfDirectory(atPath: devices.path) else { return [] }
        var removed: [String] = []
        for name in names.sorted() where name.count == 2 && name.hasSuffix(":") {
            let letter = name.lowercased()
            guard let first = letter.unicodeScalars.first, ("d"..."y").contains(Character(first)) else { continue }
            if keepingLetters.contains(letter) { continue }
            let link = devices.appendingPathComponent(name)
            guard let target = try? fileManager.destinationOfSymbolicLink(atPath: link.path),
                  target == "/Volumes" || target.hasPrefix("/Volumes/") else { continue }
            if let keeping, keeping.path == target || keeping.path.hasPrefix(target + "/") { continue }
            try? fileManager.removeItem(at: link)
            // Its raw device ("d::" → /dev/rdisk…), which only means something with the letter.
            let raw = devices.appendingPathComponent(name + ":")
            if (try? fileManager.destinationOfSymbolicLink(atPath: raw.path)) != nil { try? fileManager.removeItem(at: raw) }
            removed.append(letter)
        }
        return removed
    }
}
