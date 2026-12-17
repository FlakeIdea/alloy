import Foundation

/// How a 32-bit DirectDraw game (Red Alert 2, Age of Empires II, Diablo, StarCraft…) shows its pictures.
public enum DirectDrawMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// cnc-ddraw for the games on its own list of games it was set up for; Wine's DirectDraw for the rest.
    case automatic
    /// Always cnc-ddraw.
    case cncDDraw
    /// Always Wine's own DirectDraw.
    case wine

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .automatic: return "Automatic"
        case .cncDDraw: return "cnc-ddraw"
        case .wine: return "Wine's DirectDraw"
        }
    }
}

/// cnc-ddraw (MIT licence, https://github.com/FunkyFr3sh/cnc-ddraw): a DirectDraw replacement made for old 2D games.
/// Wine's DirectDraw draws through WineD3D's OpenGL, which on macOS can leave games such as Red Alert 2 on a black
/// screen while their sound plays; cnc-ddraw shows the game's picture itself, scaled to fill the screen.
///
/// It only implements 2D DirectDraw. Games that reach Direct3D through DirectDraw (DirectX 7 and older 3D games) need
/// Wine's, so Alloy turns it on by itself only for programs cnc-ddraw's settings file names as games it was set up for.
/// It's a 32-bit Windows DLL: Alloy copies it into the environment's 32-bit system folder, next to its settings, and
/// tells Wine to load it before its own only for the game that uses it.
public enum CncDDraw {
    public static let version = "7.1.0.0"
    public static let folderName = "cnc-ddraw"
    static let dllName = "ddraw.dll", iniName = "ddraw.ini"
    /// WINEDLLOVERRIDES entry; inherited by programs the game starts (RA2MD.exe starts gamemd.exe).
    public static let override = "ddraw=n,b"
    static let systemFolder = "drive_c/windows/syswow64"

    /// The copy in Alloy's app bundle, nil in builds without it.
    public static var bundledFolder: URL? {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent(folderName) else { return nil }
        return isComplete(folder) ? folder : nil
    }

    static func isComplete(_ folder: URL) -> Bool {
        [dllName, iniName].allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    /// Program names (lowercased, without ".exe") that cnc-ddraw's settings file has a section for.
    public static func listedPrograms(ini: URL) -> Set<String> {
        guard let data = try? Data(contentsOf: ini) else { return [] }
        let text = String(decoding: data, as: UTF8.self)
        var names = Set<String>()
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix("["), l.hasSuffix("]"), l.count > 2 else { continue }
            let name = l.dropFirst().dropLast().lowercased()
            if name != "ddraw" { names.insert(name) }
        }
        return names
    }

    private static let listCache = NSCache<NSURL, NSSet>()
    static func cachedList(_ ini: URL) -> Set<String> {
        if let hit = listCache.object(forKey: ini as NSURL) as? Set<String> { return hit }
        let list = listedPrograms(ini: ini)
        listCache.setObject(list as NSSet, forKey: ini as NSURL)
        return list
    }

    /// Whether cnc-ddraw is used for this program: 32-bit only, the person's choice first, and on "Automatic" only for
    /// programs on cnc-ddraw's list. A ddraw.dll the person added to the game themselves wins.
    public static func applies(mode: DirectDrawMode, program: URL, machine: PEMachine, customDLLs: [CustomDLL],
                               folder: URL?) -> Bool {
        guard let folder, machine == .x86, isComplete(folder),
              !customDLLs.contains(where: { $0.name == dllName && $0.machine == .x86 }) else { return false }
        // Steam would pass the setting on to every game it starts afterwards.
        guard program.lastPathComponent.lowercased() != "steam.exe" else { return false }
        switch mode {
        case .wine: return false
        case .cncDDraw: return true
        case .automatic:
            let name = program.deletingPathExtension().lastPathComponent.lowercased()
            return cachedList(folder.appendingPathComponent(iniName)).contains(name)
        }
    }

    /// Wine's own files start with this text at 0x40, after the DOS header.
    static func isWineBuiltin(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: 0x50), d.count >= 0x50 else { return false }
        return d.subdata(in: 0x40..<0x50) == Data("Wine builtin DLL".utf8)
    }

    public enum InstallResult: Equatable, Sendable {
        case installed
        /// Another program's ddraw.dll is in the system folder (one the person added): left alone.
        case otherDDrawPresent
    }

    /// Puts cnc-ddraw and its settings in the environment's 32-bit system folder. Wine's own file is kept beside it
    /// (".alloy-original"); its built-in DirectDraw stays what every other program uses. The settings file is copied
    /// only when it's missing, since cnc-ddraw saves to it.
    @discardableResult
    public static func install(from folder: URL, into prefix: WinePrefix, fileManager: FileManager = .default) throws -> InstallResult {
        let system = prefix.path.appendingPathComponent(systemFolder)
        try fileManager.createDirectory(at: system, withIntermediateDirectories: true)
        let source = folder.appendingPathComponent(dllName), target = system.appendingPathComponent(dllName)
        if fileManager.fileExists(atPath: target.path) {
            let same = fileManager.contentsEqual(atPath: source.path, andPath: target.path)
            if !same {
                guard isWineBuiltin(target) else { return .otherDDrawPresent }
                let original = target.appendingPathExtension("alloy-original")
                if fileManager.fileExists(atPath: original.path) { try fileManager.removeItem(at: original) }
                try fileManager.moveItem(at: target, to: original)
                try fileManager.copyItem(at: source, to: target)
            }
        } else {
            try fileManager.copyItem(at: source, to: target)
        }
        let ini = system.appendingPathComponent(iniName)
        if !fileManager.fileExists(atPath: ini.path) {
            try fileManager.copyItem(at: folder.appendingPathComponent(iniName), to: ini)
        }
        return .installed
    }

    public static func note(gameName: String) -> String {
        "\(gameName) is a DirectDraw game, so Alloy shows it through cnc-ddraw, scaled to fill the screen. If it looks wrong, set DirectDraw to Wine's DirectDraw in the game's settings."
    }

    public static let help = "Old 2D games draw with DirectDraw. cnc-ddraw (MIT licence) shows them scaled to fill the screen and fixes black screens such as Red Alert 2's. Automatic uses it for the games it was made for; 3D games that use DirectDraw need Wine's."
}
