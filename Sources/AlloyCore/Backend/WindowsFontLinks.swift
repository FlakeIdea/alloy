import Foundation

/// Windows programs that draw text with their own font code look for font files in C:\Windows\Fonts rather than in
/// Windows' font list: Unity reads every .ttf/.ttc/.otf file there to find a font by its name (its default font,
/// Arial, included), and other engines open C:\Windows\Fonts\arial.ttf directly. Wine leaves that folder empty, since
/// it lists its own fonts and the Mac's from where they are, so text a Unity game drew with Arial was blank (the
/// windows of Kerbal Space Program's mods; the default font of Unity's UI before Unity 2022.2).
///
/// This links the Mac's own copies of the core Windows fonts, which macOS includes in /System/Library/Fonts/
/// Supplemental, into the environment's Fonts folder under their Windows file names. Nothing is copied or shipped:
/// they are the files Wine already shows Windows programs as these fonts. A file that a game or the person put
/// there stays as it is.
public enum WindowsFontLinks {
    /// A Windows font file: its name in C:\Windows\Fonts, the Mac's file of the same font, and the font's full name,
    /// as Windows' font list (the registry) and Wine name it.
    public struct Font: Sendable {
        public let windows: String, mac: String, name: String
        init(_ windows: String, _ mac: String, _ name: String) { self.windows = windows; self.mac = mac; self.name = name }
    }

    public static let fonts: [Font] = [
        Font("arial.ttf", "Arial.ttf", "Arial"),
        Font("arialbd.ttf", "Arial Bold.ttf", "Arial Bold"),
        Font("ariali.ttf", "Arial Italic.ttf", "Arial Italic"),
        Font("arialbi.ttf", "Arial Bold Italic.ttf", "Arial Bold Italic"),
        Font("ariblk.ttf", "Arial Black.ttf", "Arial Black"),
        Font("arialn.ttf", "Arial Narrow.ttf", "Arial Narrow"),
        Font("arialnb.ttf", "Arial Narrow Bold.ttf", "Arial Narrow Bold"),
        Font("arialni.ttf", "Arial Narrow Italic.ttf", "Arial Narrow Italic"),
        Font("arialnbi.ttf", "Arial Narrow Bold Italic.ttf", "Arial Narrow Bold Italic"),
        Font("arlrdbd.ttf", "Arial Rounded Bold.ttf", "Arial Rounded MT Bold"),
        Font("arialuni.ttf", "Arial Unicode.ttf", "Arial Unicode MS"),
        Font("times.ttf", "Times New Roman.ttf", "Times New Roman"),
        Font("timesbd.ttf", "Times New Roman Bold.ttf", "Times New Roman Bold"),
        Font("timesi.ttf", "Times New Roman Italic.ttf", "Times New Roman Italic"),
        Font("timesbi.ttf", "Times New Roman Bold Italic.ttf", "Times New Roman Bold Italic"),
        Font("cour.ttf", "Courier New.ttf", "Courier New"),
        Font("courbd.ttf", "Courier New Bold.ttf", "Courier New Bold"),
        Font("couri.ttf", "Courier New Italic.ttf", "Courier New Italic"),
        Font("courbi.ttf", "Courier New Bold Italic.ttf", "Courier New Bold Italic"),
        Font("verdana.ttf", "Verdana.ttf", "Verdana"),
        Font("verdanab.ttf", "Verdana Bold.ttf", "Verdana Bold"),
        Font("verdanai.ttf", "Verdana Italic.ttf", "Verdana Italic"),
        Font("verdanaz.ttf", "Verdana Bold Italic.ttf", "Verdana Bold Italic"),
        Font("georgia.ttf", "Georgia.ttf", "Georgia"),
        Font("georgiab.ttf", "Georgia Bold.ttf", "Georgia Bold"),
        Font("georgiai.ttf", "Georgia Italic.ttf", "Georgia Italic"),
        Font("georgiaz.ttf", "Georgia Bold Italic.ttf", "Georgia Bold Italic"),
        Font("tahoma.ttf", "Tahoma.ttf", "Tahoma"),
        Font("tahomabd.ttf", "Tahoma Bold.ttf", "Tahoma Bold"),
        Font("trebuc.ttf", "Trebuchet MS.ttf", "Trebuchet MS"),
        Font("trebucbd.ttf", "Trebuchet MS Bold.ttf", "Trebuchet MS Bold"),
        Font("trebucit.ttf", "Trebuchet MS Italic.ttf", "Trebuchet MS Italic"),
        Font("trebucbi.ttf", "Trebuchet MS Bold Italic.ttf", "Trebuchet MS Bold Italic"),
        Font("comic.ttf", "Comic Sans MS.ttf", "Comic Sans MS"),
        Font("comicbd.ttf", "Comic Sans MS Bold.ttf", "Comic Sans MS Bold"),
        Font("impact.ttf", "Impact.ttf", "Impact"),
        Font("micross.ttf", "Microsoft Sans Serif.ttf", "Microsoft Sans Serif"),
        Font("webdings.ttf", "Webdings.ttf", "Webdings"),
        Font("wingding.ttf", "Wingdings.ttf", "Wingdings"),
        Font("wingdng2.ttf", "Wingdings 2.ttf", "Wingdings 2"),
        Font("wingdng3.ttf", "Wingdings 3.ttf", "Wingdings 3"),
    ]

    public static let macFontsFolder = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental", isDirectory: true)

    /// Adds the links that are missing from `prefix`'s C:\Windows\Fonts, and replaces Alloy's links whose Mac font is
    /// gone. Does nothing in an environment that isn't set up yet, when the folder is itself a link, or in a
    /// CrossOver bottle (never Alloy's to change). Returns the Windows file names linked.
    @discardableResult
    public static func link(in prefix: URL, macFonts: URL = macFontsFolder,
                            fileManager: FileManager = .default) -> [String] {
        guard !SteamLibrary.isInCrossOverBottle(prefix) else { return [] }
        let windows = prefix.appendingPathComponent("drive_c/windows", isDirectory: true)
        guard isFolder(windows, fileManager) else { return [] }
        let folder = windows.appendingPathComponent("Fonts", isDirectory: true)
        if (try? fileManager.attributesOfItem(atPath: folder.path)) == nil {
            try? fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        guard isFolder(folder, fileManager) else { return [] }
        var linked: [String] = []
        for font in fonts {
            let link = folder.appendingPathComponent(font.windows)
            let source = macFonts.appendingPathComponent(font.mac)
            if let target = try? fileManager.destinationOfSymbolicLink(atPath: link.path) {
                // Alloy's own link stays while its font is there; one whose font a macOS update removed is redone.
                guard target.hasPrefix(macFonts.path + "/"), !fileManager.fileExists(atPath: target) else { continue }
                try? fileManager.removeItem(at: link)
            } else if (try? fileManager.attributesOfItem(atPath: link.path)) != nil {
                continue
            }
            guard fileManager.fileExists(atPath: source.path) else { continue }
            if (try? fileManager.createSymbolicLink(atPath: link.path, withDestinationPath: source.path)) != nil {
                linked.append(font.windows)
            }
        }
        return linked
    }

    // Windows' font list. Wine loads every file in C:\Windows\Fonts, and for a font it also finds among the Mac's it
    // keeps the Fonts folder's copy: it then deletes the registry entry it had written for the Mac's copy, and writes
    // none for a file in the folder (on Windows a font's installer writes that). DirectWrite lists fonts from those
    // entries, so the linked fonts, Arial included, were missing from it (16 families fewer). Alloy writes the entries a
    // Windows font installer would, and removes Wine's record of the old ones, or Wine would delete the new entries as
    // its own at its next start (`update_external_font_keys`).

    static let fontsKeyNT = #"Software\Microsoft\Windows NT\CurrentVersion\Fonts"#
    static let fontsKey9x = #"Software\Microsoft\Windows\CurrentVersion\Fonts"#
    static let wineExternalFontsKey = #"Software\Wine\Fonts\External Fonts"#

    /// The fonts Alloy linked in `prefix` (its own links, to the Mac's fonts).
    static func linkedFonts(in prefix: URL, macFonts: URL = macFontsFolder,
                            fileManager: FileManager = .default) -> [Font] {
        let folder = prefix.appendingPathComponent("drive_c/windows/Fonts", isDirectory: true)
        return fonts.filter { font in
            guard let target = try? fileManager.destinationOfSymbolicLink(atPath: folder.appendingPathComponent(font.windows).path)
            else { return false }
            return target == macFonts.appendingPathComponent(font.mac).path
        }
    }

    /// True when Windows' font list (Wine keeps it in `system.reg`) has every linked font under its Windows file name.
    public static func registryIsSet(in prefix: URL, macFonts: URL = macFontsFolder,
                                     fileManager: FileManager = .default) -> Bool {
        guard replacementsAreSet(in: prefix) else { return false }
        let linked = linkedFonts(in: prefix, macFonts: macFonts, fileManager: fileManager)
        if linked.isEmpty { return true }
        guard let text = try? String(contentsOf: prefix.appendingPathComponent("system.reg"), encoding: .utf8) else { return true }
        let header = "[" + fontsKeyNT.replacingOccurrences(of: #"\"#, with: #"\\"#).lowercased() + "]"
        var inKey = false
        var lines = Set<String>()
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("[") { inKey = line.lowercased().hasPrefix(header) }
            else if inKey { lines.insert(line.lowercased()) }
        }
        return linked.allSatisfy { lines.contains("\"\($0.name) (TrueType)\"=\"\($0.windows)\"".lowercased()) }
    }

    static let replacementsKey = #"Software\Wine\Fonts\Replacements"#

    /// Windows' East Asian fonts, by the names programs ask for, and the Mac's own font Wine draws each with. Windows
    /// has these fonts and a new Wine environment has none of them, so a store's or game's Japanese, Chinese or Korean
    /// text asked for by font name came out as boxes or in a Latin font (CrossOver gives every bottle such a list and
    /// its stores an Asian font set). Nothing is copied or shipped: these are fonts every Mac has.
    /// The Mac names are the family names Wine lists them under: the Hiragino fonts carry their weight in the name
    /// ("Hiragino Sans" alone finds nothing).
    public static let asianReplacements: [(windows: String, mac: String)] = [
        ("MS Gothic", "Hiragino Sans W3"), ("MS PGothic", "Hiragino Sans W3"), ("MS UI Gothic", "Hiragino Sans W3"),
        ("Meiryo", "Hiragino Sans W3"), ("Meiryo UI", "Hiragino Sans W3"), ("Yu Gothic", "Hiragino Sans W3"),
        ("Yu Gothic UI", "Hiragino Sans W3"), ("MS Mincho", "Hiragino Mincho ProN W3"), ("MS PMincho", "Hiragino Mincho ProN W3"),
        ("SimSun", "Songti SC"), ("NSimSun", "Songti SC"), ("SimHei", "Heiti SC"),
        ("Microsoft YaHei", "Heiti SC"), ("Microsoft YaHei UI", "Heiti SC"),
        ("MingLiU", "Heiti TC"), ("PMingLiU", "Heiti TC"), ("Microsoft JhengHei", "Heiti TC"),
        ("Microsoft JhengHei UI", "Heiti TC"),
        ("Gulim", "Apple SD Gothic Neo"), ("Dotum", "Apple SD Gothic Neo"), ("Batang", "Apple SD Gothic Neo"),
        ("Malgun Gothic", "Apple SD Gothic Neo"),
        // The fonts Wine's DirectWrite falls back to for Asian text not in a named font (its table names Linux's Noto
        // CJK fonts). Without them nothing was found and such text drew as boxes: "日本語" on Battle.net's installer
        // language page (20 Dec; tested with a MapCharacters program: "(none)" before, a Mac font after).
        ("Noto Sans CJK JP", "Hiragino Sans W3"), ("Noto Sans CJK SC", "Heiti SC"), ("Noto Sans CJK TC", "Heiti TC"),
        ("Noto Sans CJK KR", "Apple SD Gothic Neo"),
    ]

    /// True when the environment's registry (`user.reg`) has the East Asian replacements.
    static func replacementsAreSet(in prefix: URL) -> Bool {
        guard let text = try? String(contentsOf: prefix.appendingPathComponent("user.reg"), encoding: .utf8) else { return true }
        return asianReplacements.allSatisfy { text.contains("\"\($0.windows)\"=\"\($0.mac)\"") }
            && wineOwnLibraries.allSatisfy { text.contains("\"\($0)\"=") }
    }

    static let libraryOverridesKey = #"Software\Wine\DllOverrides"#

    /// Windows parts that only work as Wine's own. Old installers (Visual Basic 6 and DCOM runtimes, Internet Explorer
    /// era setups) copy their own versions of these into C:\Windows\System32, and Wine then loads that copy first:
    /// every program in the environment, the game included, stops starting. Told to use its own, Wine ignores the
    /// copy (CrossOver gives every bottle the same rule).
    public static let wineOwnLibraries = ["msi", "ole32", "oleaut32", "olepro32", "rpcrt4", "wininet"]

    /// The registry file `registryCommand` imports: Wine's record of the Mac's copies removed, and the entries a
    /// Windows font installer writes.
    static func registryFile(for linked: [Font]) -> String {
        var text = "REGEDIT4\r\n\r\n[HKEY_CURRENT_USER\\\(wineExternalFontsKey)]\r\n"
        for font in linked { text += "\"\(font.name) (TrueType)\"=-\r\n" }
        for key in [fontsKeyNT, fontsKey9x] {
            text += "\r\n[HKEY_LOCAL_MACHINE\\\(key)]\r\n"
            for font in linked { text += "\"\(font.name) (TrueType)\"=\"\(font.windows)\"\r\n" }
        }
        text += "\r\n[HKEY_CURRENT_USER\\\(replacementsKey)]\r\n"
        for font in asianReplacements { text += "\"\(font.windows)\"=\"\(font.mac)\"\r\n" }
        text += "\r\n[HKEY_CURRENT_USER\\\(libraryOverridesKey)]\r\n"
        for library in wineOwnLibraries { text += "\"\(library)\"=\"builtin\"\r\n" }
        return text
    }

    /// `wine reg import` in the game's environment, with the game's own environment variables: writes the registry
    /// file into the environment's C:\Windows\Temp first. Nil when no font is linked.
    public static func registryCommand(like launch: LaunchCommand, prefix: URL, macFonts: URL = macFontsFolder,
                                       fileManager: FileManager = .default) throws -> LaunchCommand? {
        guard !SteamLibrary.isInCrossOverBottle(prefix) else { return nil }
        let linked = linkedFonts(in: prefix, macFonts: macFonts, fileManager: fileManager)
        guard !linked.isEmpty || !replacementsAreSet(in: prefix) else { return nil }
        let temp = prefix.appendingPathComponent("drive_c/windows/temp", isDirectory: true)
        guard (try? fileManager.attributesOfItem(atPath: temp.path))?[.type] as? FileAttributeType != .typeSymbolicLink else { return nil }
        try fileManager.createDirectory(at: temp, withIntermediateDirectories: true)
        try Data(registryFile(for: linked).utf8).write(to: temp.appendingPathComponent("alloy-fonts.reg"), options: .atomic)
        return LaunchCommand(executable: launch.executable,
                             arguments: ["reg", "import", #"C:\windows\temp\alloy-fonts.reg"#],
                             environment: launch.environment)
    }

    /// A real folder: not a link (which could lead out of the environment).
    private static func isFolder(_ url: URL, _ fileManager: FileManager) -> Bool {
        (try? fileManager.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory
    }
}
