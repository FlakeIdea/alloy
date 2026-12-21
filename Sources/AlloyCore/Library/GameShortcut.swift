import Foundation

/// "Add to Applications": a small app in the Applications folder that starts one game in Alloy, so the game opens from
/// Finder, Launchpad, Spotlight or the Dock like a Mac app (asked for by players, 18 Dec). The app holds no game files
/// and no settings: it asks Alloy to start the game with a link (`alloy://play/<game id>`), so everything Play does
/// (the engine, the first-start check, the store, full screen) happens as when Play is pressed in Alloy.
public enum GameShortcut {
    /// The Info.plist key that marks an app Alloy made, holding the game's id. Alloy only ever replaces or removes
    /// apps that carry it.
    public static let marker = "AlloyShortcutGameID"
    /// The script inside the app: it only opens the link, with Alloy (by bundle ID, so the right Alloy gets it).
    static let executableName = "Open in Alloy"

    // MARK: The link

    /// The link a shortcut opens: `<scheme>://play/<game id>`. `scheme` is "alloy" for Alloy, "alloy-test" for Alloy Test.
    public static func link(for gameID: UUID, scheme: String) -> URL {
        URL(string: "\(scheme)://play/\(gameID.uuidString)")!
    }

    /// The game a link asks Alloy to start; nil for anything that isn't exactly `<scheme>://play/<game id>`.
    public static func gameID(in url: URL, scheme: String) -> UUID? {
        guard url.scheme?.lowercased() == scheme.lowercased(), url.host?.lowercased() == "play",
              url.query == nil, url.fragment == nil, url.user == nil, url.password == nil, url.port == nil else { return nil }
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count == 1 else { return nil }
        return UUID(uuidString: String(parts[0]))
    }

    // MARK: Where it goes

    /// The app's file name: the game's name without characters Finder can't show in a file name ("/" and ":"), line
    /// breaks or a leading dot, at most 80 characters, then `suffix` (" (Alloy)" when the plain name is taken).
    public static func fileName(for gameName: String, suffix: String = "") -> String {
        var name = gameName.components(separatedBy: CharacterSet(charactersIn: "/:").union(.newlines).union(.controlCharacters))
            .joined(separator: " ")
        name = name.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        while name.hasPrefix(".") { name.removeFirst() }
        name = name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { name = "Game" }
        if name.count > 80 { name = String(name.prefix(80)).trimmingCharacters(in: .whitespaces) }
        return name + suffix + ".app"
    }

    /// The Applications folder this Mac's user can add to: /Applications (Finder's Applications, and Launchpad) when
    /// writable, which it is for administrators; otherwise the Applications folder in the home folder.
    public static func folder(fileManager: FileManager = .default,
                              system: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
                              home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        if fileManager.isWritableFile(atPath: system.path) { return system }
        return home.appendingPathComponent("Applications", isDirectory: true)
    }

    /// Both places a shortcut can be, the one in use first.
    public static func folders(fileManager: FileManager = .default,
                               system: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
                               home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let first = folder(fileManager: fileManager, system: system, home: home)
        let user = home.appendingPathComponent("Applications", isDirectory: true)
        return first == system ? [system, user] : [user, system]
    }

    /// The game id in the app at `url` when Alloy made it (an app made by `appBundleID`: Alloy's shortcuts and Alloy
    /// Test's never touch each other), else nil.
    public static func gameID(ofApp url: URL, appBundleID: String) -> UUID? {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = info[marker] as? String,
              (info["CFBundleIdentifier"] as? String)?.hasPrefix(appBundleID + ".shortcut.") == true else { return nil }
        return UUID(uuidString: id)
    }

    /// This game's shortcut, if Alloy made one: under its own name first, then any app in the folders made for it
    /// (the game may have been renamed since).
    public static func existing(for game: Game, appBundleID: String, in folders: [URL],
                                fileManager: FileManager = .default) -> URL? {
        for folder in folders {
            for name in [fileName(for: game.name), fileName(for: game.name, suffix: " (Alloy)")] {
                let url = folder.appendingPathComponent(name, isDirectory: true)
                if gameID(ofApp: url, appBundleID: appBundleID) == game.id { return url }
            }
        }
        return all(for: game.id, appBundleID: appBundleID, in: folders, fileManager: fileManager).first
    }

    /// Every app Alloy made for this game in the folders (only the folders themselves, not inside other apps).
    static func all(for id: UUID, appBundleID: String, in folders: [URL], fileManager: FileManager) -> [URL] {
        folders.flatMap { folder -> [URL] in
            let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
            return names.sorted().filter { $0.hasSuffix(".app") }
                .map { folder.appendingPathComponent($0, isDirectory: true) }
                .filter { gameID(ofApp: $0, appBundleID: appBundleID) == id }
        }
    }

    // MARK: Making and removing

    public enum Failure: LocalizedError {
        case notAllowed(URL)
        public var errorDescription: String? {
            switch self {
            case .notAllowed(let folder): "Alloy can’t add apps to \(folder.path)."
            }
        }
    }

    /// Makes the game's shortcut in `folder`, replacing (to the Trash) an older one Alloy made for the same game.
    /// An app Alloy didn't make is never touched: the shortcut then gets " (Alloy)" after its name. `iconPNGs` are
    /// the icon's sizes as PNG files keyed by their icns type (`Icon.pngTypes`); none gives the shortcut no icon of
    /// its own. Returns the new app.
    @discardableResult
    public static func make(for game: Game, in folder: URL, appBundleID: String, scheme: String,
                            iconPNGs: [(type: String, png: Data)] = [], iconName: String = "AppIcon",
                            fileManager: FileManager = .default,
                            trash: (URL) throws -> Void = moveToTrash) throws -> URL {
        precondition(!iconName.isEmpty && iconName.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" })
        precondition(appBundleID.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" })
        precondition(scheme.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" })
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        guard fileManager.isWritableFile(atPath: folder.path) else { throw Failure.notAllowed(folder) }
        // Older shortcuts for this game (renamed games included) go first, so one game has one shortcut.
        for old in all(for: game.id, appBundleID: appBundleID, in: [folder], fileManager: fileManager) { try? trash(old) }
        var app = folder.appendingPathComponent(fileName(for: game.name), isDirectory: true)
        if fileManager.fileExists(atPath: app.path) {
            app = folder.appendingPathComponent(fileName(for: game.name, suffix: " (Alloy)"), isDirectory: true)
            if fileManager.fileExists(atPath: app.path) {
                // Someone else's "<name> (Alloy).app": a name with the game's short id instead.
                let short = String(game.id.uuidString.prefix(8))
                app = folder.appendingPathComponent(fileName(for: game.name, suffix: " (Alloy \(short))"), isDirectory: true)
                guard !fileManager.fileExists(atPath: app.path) else { throw Failure.notAllowed(folder) }
            }
        }
        // Built beside the final place and moved in whole, so Finder and Launchpad never see half an app.
        let building = folder.appendingPathComponent(".\(game.id.uuidString).alloy-shortcut", isDirectory: true)
        try? fileManager.removeItem(at: building)
        do {
            let contents = building.appendingPathComponent("Contents", isDirectory: true)
            let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
            let resources = contents.appendingPathComponent("Resources", isDirectory: true)
            try fileManager.createDirectory(at: macOS, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)
            let hasIcon = !iconPNGs.isEmpty
            if hasIcon { try Icon.icns(iconPNGs).write(to: resources.appendingPathComponent("\(iconName).icns")) }
            let plist = try PropertyListSerialization.data(fromPropertyList: info(for: game, appBundleID: appBundleID,
                                                                                  iconName: hasIcon ? iconName : nil),
                                                          format: .xml, options: 0)
            try plist.write(to: contents.appendingPathComponent("Info.plist"))
            try Data("APPL????".utf8).write(to: contents.appendingPathComponent("PkgInfo"))
            let script = macOS.appendingPathComponent(executableName)
            try Data(self.script(for: game.id, appBundleID: appBundleID, scheme: scheme).utf8).write(to: script)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            try fileManager.moveItem(at: building, to: app)
        } catch {
            try? fileManager.removeItem(at: building)
            throw error
        }
        return app
    }

    /// Moves every app Alloy made for this game in the folders to the Trash. Returns how many went.
    @discardableResult
    public static func remove(for game: Game, appBundleID: String, in folders: [URL], fileManager: FileManager = .default,
                              trash: (URL) throws -> Void = moveToTrash) -> Int {
        var removed = 0
        for app in all(for: game.id, appBundleID: appBundleID, in: folders, fileManager: fileManager) {
            if (try? trash(app)) != nil { removed += 1 }
        }
        return removed
    }

    public static func moveToTrash(_ url: URL) throws { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }

    /// The shortcut's Info.plist: a background app (no Dock icon while the link is handed to Alloy) in the Games
    /// category, named like the game.
    /// `iconName`: the icon file's name, new each time the icon changes (`AppIcon-<time>`), so Finder, the Dock and
    /// Launchpad show the new one: under the same name they kept the old picture until the shortcut was removed and
    /// added again by hand (21 Dec).
    static func info(for game: Game, appBundleID: String, iconName: String?) -> [String: Any] {
        var info: [String: Any] = [
            "CFBundleIdentifier": "\(appBundleID).shortcut.\(game.id.uuidString.lowercased())",
            "CFBundleName": game.name,
            "CFBundleDisplayName": game.name,
            "CFBundleExecutable": executableName,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "CFBundleInfoDictionaryVersion": "6.0",
            "LSUIElement": true,
            "LSApplicationCategoryType": "public.app-category.games",
            "LSMinimumSystemVersion": "14.0",
            "NSHumanReadableCopyright": "Opens \(game.name) in Alloy.",
            marker: game.id.uuidString,
        ]
        if let iconName { info["CFBundleIconFile"] = iconName }
        return info
    }

    /// The script: opens the link with the Alloy that made the shortcut. Only the bundle ID and the game's id are in
    /// it (both checked), never the game's name, so no name can change what it runs.
    static func script(for gameID: UUID, appBundleID: String, scheme: String) -> String {
        """
        #!/bin/sh
        # Made by Alloy (Add to Applications): starts this game in Alloy. Remove it from the game's … menu in Alloy, or
        # move it to the Trash. The game's files are not in here.
        exec /usr/bin/open -g -b '\(appBundleID)' '\(link(for: gameID, scheme: scheme).absoluteString)'

        """
    }

    // MARK: The icon file

    public enum Icon {
        /// The PNG sizes a shortcut's icon carries, by icns type, largest first.
        public static let pngTypes: [(type: String, pixels: Int)] = [("ic10", 1024), ("ic09", 512), ("ic08", 256), ("ic07", 128)]

        /// An .icns file holding the PNGs as they are ("icns", the file's length, then each type, its length and data).
        public static func icns(_ pngs: [(type: String, png: Data)]) -> Data {
            var body = Data()
            for (type, png) in pngs {
                precondition(type.utf8.count == 4)
                body.append(contentsOf: Array(type.utf8))
                body.append(bigEndian: UInt32(8 + png.count))
                body.append(png)
            }
            var file = Data("icns".utf8)
            file.append(bigEndian: UInt32(8 + body.count))
            file.append(body)
            return file
        }
    }
}

private extension Data {
    mutating func append(bigEndian value: UInt32) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}
