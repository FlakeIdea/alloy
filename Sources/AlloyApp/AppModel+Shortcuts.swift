import AppKit
import AlloyCore

/// "Add to Applications" (`GameShortcut`): a game's own app in the Applications folder that starts it in Alloy.
extension AppModel {
    /// The link scheme this Alloy answers: Alloy and Alloy Test each their own, so a shortcut opens the Alloy that made it.
    static var linkScheme: String { AppSettings.isTestBuild ? "alloy-test" : "alloy" }
    private var appBundleID: String { Bundle.main.bundleIdentifier ?? (AppSettings.isTestBuild ? "in.co.flake.Alloy.test" : "in.co.flake.Alloy") }

    /// Recent answers of `shortcut(for:)`: the menu bar's Game menu asks each time Alloy's state changes, and a game
    /// without a shortcut means reading every app's Info.plist in both Applications folders.
    private static var shortcutLookups: [UUID: (url: URL?, at: Date)] = [:]

    /// The game's shortcut, if Alloy made one (looked at again after 5 seconds, so one moved to the Trash in Finder
    /// is noticed).
    func shortcut(for game: Game) -> URL? {
        if let hit = Self.shortcutLookups[game.id], Date().timeIntervalSince(hit.at) < 5 { return hit.url }
        let url = GameShortcut.existing(for: game, appBundleID: appBundleID, in: GameShortcut.folders())
        Self.shortcutLookups[game.id] = (url, Date())
        return url
    }

    func addShortcut(for game: Game) {
        let images = cover(for: game)
        let art = [images.portrait, images.hero].compactMap { $0 }.lazy.compactMap { NSImage(contentsOf: $0) }.first
        // Without a picture of the game the icon is Alloy's own, whatever the badge setting says.
        let pngs = ShortcutIcon.pngs(art: art, badge: shortcutBadge(for: game) || art == nil ? NSApp.applicationIconImage : nil)
        do {
            let app = try GameShortcut.make(for: game, in: GameShortcut.folder(), appBundleID: appBundleID,
                                            scheme: Self.linkScheme, iconPNGs: pngs)
            Self.shortcutLookups[game.id] = (app, Date())
            let place = app.deletingLastPathComponent().path == "/Applications" ? "Applications" : "the Applications folder in your home folder"
            alert = AlertItem(title: "\(game.name) is in Applications",
                              message: "Open “\(app.deletingPathExtension().lastPathComponent)” from \(place) or Spotlight, or keep it in the Dock, and Alloy starts the game. It’s only a shortcut: the game stays where it is.")
        } catch {
            report(error, title: "Couldn’t add \(game.name) to Applications")
        }
    }

    /// Whether this game's shortcut carries Alloy's icon: its own choice if it has one, else the choice for all games.
    func shortcutBadge(for game: Game) -> Bool {
        settings.shortcutBadgeByGame[game.id.uuidString] ?? settings.shortcutBadge
    }

    /// Alloy's icon in the corner of shortcut icons, on or off: for every game (which also drops the games' own
    /// choices), or for one game alone. Shortcuts that exist are made again so they match.
    func setShortcutBadge(_ on: Bool, for game: Game? = nil) {
        if let game {
            guard on != shortcutBadge(for: game) || settings.shortcutBadgeByGame[game.id.uuidString] == nil else { return }
            settings.shortcutBadgeByGame[game.id.uuidString] = on
            storeSettingsQuietly()
            if GameShortcut.existing(for: game, appBundleID: appBundleID, in: GameShortcut.folders()) != nil { remakeShortcut(for: game) }
            return
        }
        guard on != settings.shortcutBadge || !settings.shortcutBadgeByGame.isEmpty else { return }
        settings.shortcutBadge = on
        settings.shortcutBadgeByGame = [:]
        storeSettingsQuietly()
        for game in games where GameShortcut.existing(for: game, appBundleID: appBundleID, in: GameShortcut.folders()) != nil {
            remakeShortcut(for: game)
        }
    }

    /// The shortcut's icon as it would look with or without Alloy's icon in the corner, for the icon options window.
    func shortcutIconPreview(for game: Game, badge: Bool) -> NSImage? {
        let images = cover(for: game)
        let art = [images.portrait, images.hero].compactMap { $0 }.lazy.compactMap { NSImage(contentsOf: $0) }.first
        let pngs = ShortcutIcon.pngs(art: art, badge: badge || art == nil ? NSApp.applicationIconImage : nil)
        return pngs.max { $0.png.count < $1.png.count }.flatMap { NSImage(data: $0.png) }
    }

    /// The same shortcut again with the icon as the settings now have it, without the "is in Applications" message:
    /// what turning "Add to Applications" off and on again did by hand. The old shortcut goes (Alloy's own, so not to
    /// the Trash), the new one has an icon file of a new name, and Finder, the Dock and Launchpad are told, so they
    /// show the new picture at once instead of the one they had kept.
    func remakeShortcut(for game: Game) {
        let images = cover(for: game)
        let art = [images.portrait, images.hero].compactMap { $0 }.lazy.compactMap { NSImage(contentsOf: $0) }.first
        let pngs = ShortcutIcon.pngs(art: art, badge: shortcutBadge(for: game) || art == nil ? NSApp.applicationIconImage : nil)
        let iconName = "AppIcon-\(Int(Date().timeIntervalSince1970 * 1000))"
        guard let app = try? GameShortcut.make(for: game, in: GameShortcut.folder(), appBundleID: appBundleID,
                                               scheme: Self.linkScheme, iconPNGs: pngs, iconName: iconName,
                                               trash: { try FileManager.default.removeItem(at: $0) }) else { return }
        Self.shortcutLookups[game.id] = (app, Date())
        Self.announceNewIcon(app)
    }

    /// Tells Launch Services, Finder and the Dock that the shortcut's icon changed.
    static func announceNewIcon(_ app: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: app.path)
        LSRegisterURL(app as CFURL, true)
        NSWorkspace.shared.noteFileSystemChanged(app.path)
        NSWorkspace.shared.noteFileSystemChanged(app.deletingLastPathComponent().path)
    }

    func removeShortcut(for game: Game) {
        GameShortcut.remove(for: game, appBundleID: appBundleID, in: GameShortcut.folders())
        Self.shortcutLookups[game.id] = nil
    }

    /// A shortcut was opened (`<scheme>://play/<game id>`): the game starts as if Play was pressed on its page.
    func open(link url: URL) {
        if let handOff = StoreReturnLink.handOff(url) { pass(handOff.link, to: handOff.store, original: url); return }
        guard let id = GameShortcut.gameID(in: url, scheme: Self.linkScheme) else { return }
        guard termsAccepted else { return }
        guard let game = game(id) else {
            alert = AlertItem(title: "This game isn’t in Alloy anymore",
                              message: "The shortcut you opened starts a game that was removed from Alloy. You can move the shortcut to the Trash.")
            return
        }
        selectedGameID = game.id
        // Already running: the shortcut brings the game forward, as a Mac app's icon does, instead of "Launch failed:
        // This game is already running" (seen when the shortcut was opened twice, 19 Dec).
        if states[id]?.isRunning == true || isFollowed(id) {
            bringForward(game)
            return
        }
        // From the shortcut, with "Show in Applications" on: the game starts and Alloy stays hidden unless needed.
        if startQuietly(game) { return }
        requestLaunch(game)
    }

    /// Whether a page shows Show for this entry: a store app (not a game it starts) that is running.
    func offersShow(_ game: Game) -> Bool {
        (game.isCustomStore || (GameStore.store(for: game) != nil && !StoreLibraryScanner.startsAGame(game)))
            && state(of: game.id).isRunning
    }

    /// Brings a running store's window back. Stores keep running in the Windows notification area when their window
    /// is closed (Epic, Steam, Battle.net, GOG…), and Wine on a Mac has no such area to click: Epic ran for hours with
    /// no window and no way to get it back from Alloy (20 Dec). Starting the store again makes the running copy show
    /// its window, as on Windows; nothing new is left running.
    func show(_ game: Game) {
        guard let prefix = prefix(game.prefixID), let runtime = runtime(for: game) else { return }
        do {
            let command = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions())
            try LaunchSession(command: command, logFile: nil).start()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.bringForward(game) }
        } catch {
            report(error, title: "\(game.name)’s window couldn’t be shown")
        }
    }

    /// A store's sign-in link from the web browser goes to that store running in Alloy, which finishes the sign-in.
    /// With the store not running in Alloy, the link goes to another Mac app that opens it (a Mac version of the
    /// store), else Alloy says to open the store first: a link never starts a Windows program by itself.
    private func pass(_ link: String, to store: GameStore, original url: URL) {
        let entries = games.filter { GameStore.store(for: $0) == store && !StoreLibraryScanner.startsAGame($0) }
        let running = entries.first { entry in
            guard let prefix = prefix(entry.prefixID) else { return false }
            if states[entry.id]?.isRunning == true || isFollowed(entry.id) { return true }
            return WindowsProcesses.list(in: prefix.path).contains { store.executableNames.contains($0.program) }
        }
        guard let entry = running, let prefix = prefix(entry.prefixID), let runtime = runtime(for: entry) else {
            let mine = Bundle.main.bundleURL.standardizedFileURL
            if let other = NSWorkspace.shared.urlsForApplications(toOpen: url).first(where: { $0.standardizedFileURL != mine }) {
                NSWorkspace.shared.open([url], withApplicationAt: other, configuration: NSWorkspace.OpenConfiguration())
                return
            }
            alert = AlertItem(title: "\(store.displayName) isn’t open in Alloy",
                              message: "Your web browser finished a \(store.displayName) sign-in. Open \(store.displayName) in Alloy, then sign in again.")
            return
        }
        do {
            let command = try backend.wineToolCommand(StoreReturnLink.wineArguments(for: link), prefix: prefix, runtime: runtime)
            try LaunchSession(command: command, logFile: nil).start()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.bringForward(entry) }
        } catch {
            report(error, title: "The sign-in didn’t reach \(store.displayName)")
        }
    }

    /// Puts the running game's window in front: the first of the game's processes that is a Mac app with windows.
    func bringForward(_ game: Game) {
        let pids = runningProcesses(of: game)
        let apps = NSWorkspace.shared.runningApplications.filter { pids.contains($0.processIdentifier) && $0.activationPolicy == .regular }
        apps.first?.activate()
    }
}

/// The shortcut's icon: the game's box art in the rounded square of Mac icons, with Alloy's icon in the corner so it's
/// clear the game opens in Alloy. Without art, Alloy's icon on a dark square.
enum ShortcutIcon {
    static func pngs(art: NSImage?, badge: NSImage?) -> [(type: String, png: Data)] {
        GameShortcut.Icon.pngTypes.compactMap { size in
            png(pixels: size.pixels) { canvas in draw(in: canvas, art: art, badge: badge) }.map { (size.type, $0) }
        }
    }

    private static func draw(in canvas: CGRect, art: NSImage?, badge: NSImage?) {
        let s = canvas.width
        // Apple's icon grid: an 824-point square with rounded corners in a 1024 canvas.
        let body = canvas.insetBy(dx: s * 100 / 1024, dy: s * 100 / 1024)
        let shape = NSBezierPath(roundedRect: body, xRadius: s * 185 / 1024, yRadius: s * 185 / 1024)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = s * 0.03
        shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
        shadow.set()
        NSColor(white: 0.08, alpha: 1).setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        if let art, art.size.width > 0, art.size.height > 0 {
            // Fill the square, cropping the art's middle.
            let scale = max(body.width / art.size.width, body.height / art.size.height)
            let crop = NSSize(width: body.width / scale, height: body.height / scale)
            let from = NSRect(x: (art.size.width - crop.width) / 2, y: (art.size.height - crop.height) / 2,
                              width: crop.width, height: crop.height)
            art.draw(in: body, from: from, operation: .sourceOver, fraction: 1)
        } else if let badge {
            badge.draw(in: body.insetBy(dx: body.width * 0.12, dy: body.height * 0.12), from: .zero, operation: .sourceOver, fraction: 1)
        }
        NSGraphicsContext.restoreGraphicsState()
        NSColor(white: 1, alpha: 0.10).setStroke()
        shape.lineWidth = max(1, s * 4 / 1024)
        shape.stroke()

        if art != nil, let badge {
            let side = s * 0.36
            badge.draw(in: NSRect(x: canvas.maxX - side - s * 0.02, y: canvas.minY + s * 0.02, width: side, height: side),
                       from: .zero, operation: .sourceOver, fraction: 1)
        }
    }

    private static func png(pixels: Int, draw: (CGRect) -> Void) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = NSSize(width: pixels, height: pixels)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        draw(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
