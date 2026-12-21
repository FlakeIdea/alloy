import Foundation
import AlloyCore

/// Command-line front end over AlloyCore for scripted setup and reproducible benchmark runs.
/// Uses the same storage as the app. Runs only what it is explicitly told to run.
let usage = """
usage:
  alloyctl runtimes
  alloyctl prefixes
  alloyctl import-d3dmetal <toolkit-volume> <base-runtime-path>
  alloyctl import-dxmt <dxmt-release-folder> <base-runtime-path> [source-note]
  alloyctl import-wine <wine-install-root> <name> [source-note]
  alloyctl prefix-create <name> <runtime-path>
  alloyctl prefix-init <prefix-id>
  alloyctl prefix-check <environment-folder> <runtime-path>
  alloyctl steam-update <steam-folder>
  alloyctl prefix-trash <prefix-id>
  alloyctl runtime-trash <runtime-path>
  alloyctl superposition-result <log-file>
  alloyctl write-docs <folder>
  alloyctl update <path to Alloy.app> [--check]
  alloyctl installer-pages <folder>
  alloyctl setup [components.json URL] [--install-rosetta]
  alloyctl install-steam <prefix-id>
  alloyctl install-store <\(GameStore.allCases.map(\.rawValue).joined(separator: "|"))> <prefix-id>
  alloyctl check-stores
  alloyctl store-games <prefix-id>
  alloyctl crossover-steam [<prefix-id> --add]
  alloyctl install-vcruntime <prefix-id>
  alloyctl install-dotnet <prefix-id>
  alloyctl install-dotnet-framework <prefix-id>
  alloyctl d3dmetal-refresh
  alloyctl components <prefix-id> <exe-path>
  alloyctl install-runtime <components.json URL> [package-id]
  alloyctl install-game <prefix-id> <setup.exe|setup.msi> <name>
  alloyctl stop-game <prefix-id> <game-folder>
  alloyctl run <prefix-id> <exe-path> [--graphics <backend>] [--hud | --metrics-hidden] [--no-avx] [--sync default|off|esync|msync] [--dlss] [--steam-overlay] [--frame-generation <libAlloyFrameGen.dylib>] [--cnc-ddraw <folder> [--directdraw automatic|cncDDraw|wine]] [--metalfx <factor>] [--dx11] [--frames 1|2|game] [--scroll-speed <percent>] [--no-large-address] [--no-ray-tracing] [--runtime <wine-binary>] [--fps-cap display|off|<n>] [--shader-cache <game-id>] [--timeout <s>] [--env K=V]... [-- <args>...]
graphics backends: \(GraphicsBackendKind.allCases.map(\.rawValue).joined(separator: ", "))
"""

try? DataMigration.migrateIfNeeded()
DataMigration.renameEngines()
let support = AppSettings.supportDirectory
let backend = WineBackend(managedRuntimesDirectory: support.appendingPathComponent("Runtimes"))
let prefixes = PrefixManager(storageRoot: AppSettings().prefixStorageLocation)
let launcher = GameLauncher(logsDirectory: support.appendingPathComponent("Logs"))

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

func runtime(for prefix: WinePrefix) -> WineRuntime {
    let all = backend.discoverRuntimes()
    guard let r = all.first(where: { $0.id == prefix.runtimeID }) ?? (prefix.runtimeID == nil ? all.first : nil) else {
        fail("Runtime \(prefix.runtimeID ?? "-") for \(prefix.name) is not installed.")
    }
    return r
}

func stream(_ session: LaunchSession, timeout: TimeInterval, prefix: WinePrefix) -> LaunchState {
    let earlier = session.onLine
    session.onLine = { line in earlier?(line); print(line.text) }
    FreezeCapture.watch(session)
    let state = session.waitUntilExit(timeout: timeout)
    if state.isRunning {
        print("[alloy] timeout after \(Int(timeout))s, stopping")
        session.stop()
        // Stopping wine alone can leave the prefix's services (winedevice, rpcss…) running.
        let kill = LaunchSession(command: backend.stopPrefixCommand(prefix: prefix, runtime: runtime(for: prefix)), logFile: nil)
        try? kill.start()
        _ = kill.waitUntilExit(timeout: 15)
        return session.waitUntilExit(timeout: 15)
    }
    return state
}

/// Prints setup progress: every status change, but a download's progress only every 10 %.
actor SetupPrinter {
    var failed = false
    var lastLine = ""
    var lastTenth: [SetupRunner.Step: Int] = [:]

    func show(_ step: SetupRunner.Step, _ state: SetupRunner.State) {
        var line: String
        switch state {
        case .waiting: return
        case .working(let status, let fraction):
            if let fraction {
                let tenth = Int(fraction * 10)
                guard tenth != lastTenth[step] else { return }
                lastTenth[step] = tenth
            }
            line = status
        case .done(let text): line = "done. " + text
        case .skipped(let text): line = "skipped. " + text
        case .failed(let text): failed = true; line = "FAILED. " + text
        }
        line = "[alloy] \(step.rawValue): " + line
        if line != lastLine { print(line); lastLine = line }
    }
}

var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { fail(usage) }
args.removeFirst()

// Errors end the command with their message instead of a crash report.
do {
    switch command {
    case "superposition-result":
        // Reads a Superposition score from any captured log, such as one from another Wine launcher.
        guard args.count == 1, let text = try? String(contentsOfFile: args[0], encoding: .utf8) else { fail(usage) }
        guard let sp = SuperpositionResult.parse(log: text) else { fail("No Superposition result in \(args[0])") }
        print(String(format: "min %.1f  avg %.1f  max %.1f  (%d scenes)", sp.minFPS, sp.averageFPS, sp.maxFPS, sp.sceneAverages.count))

    case "drive-check":
        // What Alloy would say about keeping its engine or games in a folder: `alloyctl drive-check <folder>`.
        guard args.count == 1 else { fail("usage: alloyctl drive-check <folder>") }
        guard let report = DriveCheck.inspect(URL(fileURLWithPath: args[0])) else { print("can't read that folder's drive"); exit(1) }
        print("format \(report.facts.format), internal \(report.facts.isInternal), says rotational: \(report.facts.rotational.map(String.init) ?? "nothing")")
        if let speed = report.speed { print(String(format: "writes %.0f MB/s, small read waits %.2f ms", speed.writeMBps, speed.seekMs)) }
        print(DriveCheck.label(report.verdict))
        print(DriveCheck.explanation(report.verdict, name: report.facts.volumeName, what: "Alloy's game engine"))
    case "engine-location":
        // Where Alloy's game engine is kept; `alloyctl engine-location <folder>` moves it, `--back` returns it.
        let runtimesDir = support.appendingPathComponent("Runtimes")
        guard args.count <= 1 else { fail("usage: alloyctl engine-location [<folder> | --back]") }
        if let where_ = args.first {
            let destination = where_ == "--back" ? runtimesDir : EngineStorage.destination(for: URL(fileURLWithPath: where_))
            let needed = EngineStorage.size(runtimesDir)
            if where_ != "--back" {
                if let problem = EngineStorage.problem(moving: runtimesDir, to: destination, needed: needed) { fail(problem.localizedDescription) }
                if let report = DriveCheck.inspect(URL(fileURLWithPath: where_)) {
                    print(DriveCheck.label(report.verdict) + ": " + DriveCheck.explanation(report.verdict, name: report.facts.volumeName, what: "Alloy's game engine"))
                    if report.verdict.refuses { exit(1) }
                }
            }
            try EngineStorage.move(runtimesDir, to: destination)
        }
        if let missing = EngineStorage.missingDisk(runtimesDir) { print("On “\(missing)”, which isn't connected.") }
        else { print(EngineStorage.movedTo(runtimesDir).map { "Kept in \($0.path)" } ?? "On this Mac, in Alloy's own folder.") }

    case "write-docs":
        // The terms and graphics guide as Markdown for the website, from the same text the app shows.
        guard args.count == 1 else { fail(usage) }
        let folder = URL(fileURLWithPath: args[0], isDirectory: true)
        for (name, text) in [("TERMS.md", Terms.markdown), ("GRAPHICS-GUIDE.md", GraphicsGuide.markdown),
                             ("THIRD-PARTY-NOTICES.md", OpenSourceNotices.markdown)] {
            try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
            print("[alloy] Wrote \(folder.appendingPathComponent(name).path)")
        }

    case "update":
        // The same check and install as Alloy ▸ Check for Updates, for an Alloy.app that isn't running.
        guard args.count >= 1, args[0].hasSuffix(".app") else { fail(usage) }
        let app = URL(fileURLWithPath: args[0])
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let current = info["CFBundleShortVersionString"] as? String else { fail("\(app.path) isn't an Alloy app") }
        let feed = AppUpdate.feedURL()
        print("[alloy] Installed: \(current). Checking \(feed.absoluteString)")
        switch try await AppUpdate.check(currentVersion: current, feed: feed) {
        case .upToDate(let latest): print("[alloy] Up to date (latest is \(latest))")
        case .needsNewerMacOS(let r): print("[alloy] \(r.version) needs macOS \(r.minimumSystemVersion ?? "?") or later")
        case .available(let release):
            print("[alloy] \(release.version) is available")
            guard !args.contains("--check") else { break }
            guard AppUpdate.canReplace(app) else { fail("Can't write to \(app.deletingLastPathComponent().path)") }
            let new = try await AppUpdate.download(release, currentVersion: current) { _ in }
            let old = try AppUpdate.install(new, replacing: app)
            print("[alloy] Installed \(release.version) at \(app.path); the old copy is in the Trash\(old.map { " (\($0.lastPathComponent))" } ?? "")")
        }

    case "installer-pages":
        // welcome.html, license.html and conclusion.html for scripts/make-installer.sh, and the terms version it records.
        guard args.count == 1 else { fail(usage) }
        let folder = URL(fileURLWithPath: args[0], isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in [("welcome.html", InstallerPages.welcome), ("license.html", InstallerPages.license),
                             ("conclusion.html", InstallerPages.conclusion), ("terms-version", "\(Terms.version)\n")] {
            try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        print("[alloy] Wrote installer pages to \(folder.path)")

    case "setup":
        // What the app's "Install Everything" does: check the Mac, Rosetta 2 (only with --install-rosetta, which
        // accepts Apple's licence), the game engine from the components list, and the Windows components' installers.
        let rosetta = args.contains("--install-rosetta")
        let url = args.first { !$0.hasPrefix("--") }.flatMap { URL(string: $0) } ?? AppSettings().componentsURL
        let runner = SetupRunner(backend: backend, runtimesDirectory: support.appendingPathComponent("Runtimes"),
                                 downloads: support.appendingPathComponent("Downloads"), componentsURL: url, installRosetta: rosetta)
        let printer = SetupPrinter()
        await runner.run { await printer.show($0, $1) }
        exit(await printer.failed ? 1 : 0)

    case "runtimes":
        for r in backend.discoverRuntimes() {
            let caps = backend.capabilities(of: r)
            let usable = GraphicsBackendKind.allCases.filter { caps.status(of: $0).isUsable }.map(\.rawValue)
            let steam = SteamInstaller.missingRequirements(in: r).isEmpty ? "ready" : "incomplete"
            print("\(r.displayName)\n  path: \(r.wineBinary.path)\n  archs: \(r.architectures.map(\.rawValue)) graphics: \(usable)")
            print("  GnuTLS: \(r.hasGnuTLS ? "yes" : "no")  Steam web helper fix: \(r.hasSteamWebHelperFix ? "yes" : "no")  Steam: \(steam)  Video (GStreamer): \(r.hasGStreamer ? "yes" : "no")  Frame queue choice: \(r.hasFrameLatencyOption ? "yes" : "no")  Scroll speed: \(r.hasScrollSpeedOption ? "yes" : "no")  32-bit 4 GB: \(r.hasLargeAddressOption ? "yes" : "no")")
        }

    case "prefixes":
        for p in prefixes.allPrefixes {
            print("\(p.id.uuidString)  \(p.name)  [\(p.origin.rawValue)\(p.isInitialized() ? ", initialised" : "")]  runtime: \(p.runtimeID ?? "-")")
        }

    case "import-d3dmetal":
        guard args.count == 2 else { fail(usage) }
        guard let redist = D3DMetalImporter.locate(in: URL(fileURLWithPath: args[0])) else { fail("No D3DMetal redistributable found in \(args[0])") }
        guard let base = backend.discoverRuntimes().first(where: { $0.id == args[1] && D3DMetalImporter.isLayerableBase($0) }) else {
            fail("Unknown base runtime path: \(args[1])")
        }
        let built = try D3DMetalImporter.makeManagedRuntime(name: "D3DMetal \(redist.version ?? "")".trimmingCharacters(in: .whitespaces),
                                                            base: base, redist: redist, runtimesDirectory: support.appendingPathComponent("Runtimes"))
        print(built.path)

    case "import-wine":
        guard args.count >= 2 else { fail(usage) }
        let built = try WineBuildImporter.importBuild(root: URL(fileURLWithPath: args[0]), name: args[1],
                                                      source: args.count > 2 ? args[2] : args[0],
                                                      runtimesDirectory: support.appendingPathComponent("Runtimes"))
        print(built.path)

    case "import-dxmt":
        guard args.count >= 2 else { fail(usage) }
        guard let release = DXMTImporter.locate(in: URL(fileURLWithPath: args[0])) else { fail("No DXMT release found in \(args[0])") }
        guard let base = backend.discoverRuntimes().first(where: { $0.id == args[1] }) else { fail("Unknown base runtime path: \(args[1])") }
        let built = try DXMTImporter.makeManagedRuntime(name: "DXMT \(release.version ?? "")".trimmingCharacters(in: .whitespaces),
                                                        base: base, release: release, source: args.count > 2 ? args[2] : release.root.path,
                                                        runtimesDirectory: support.appendingPathComponent("Runtimes"))
        print(built.path)

    case "prefix-trash":
        guard args.count == 1, let id = UUID(uuidString: args[0]) else { fail(usage) }
        try prefixes.trashPrefix(id: id)
        print("Moved environment to the Trash")

    case "runtime-trash":
        guard args.count == 1, let r = backend.discoverRuntimes().first(where: { $0.id == args[0] }) else { fail("Unknown runtime path") }
        try backend.trashManagedRuntime(r, usedBy: prefixes.ownPrefixes)
        print("Moved \(r.displayName) to the Trash")

    case "prefix-create":
        guard args.count == 2 else { fail(usage) }
        guard backend.discoverRuntimes().contains(where: { $0.id == args[1] }) else { fail("Unknown runtime path: \(args[1])") }
        let p = try prefixes.createPrefix(name: args[0], runtimeID: args[1])
        print(p.id.uuidString)

    case "prefix-check":
        // Whether an environment folder (in the library or not) looks whole to this engine. Reads only.
        guard args.count == 2, let r = backend.discoverRuntimes().first(where: { $0.id == args[1] }) else { fail(usage) }
        let p = WinePrefix(name: URL(fileURLWithPath: args[0]).lastPathComponent, path: URL(fileURLWithPath: args[0]).standardizedFileURL, runtimeID: r.id)
        print("[alloy] \(p.name): Windows files missing \(p.missingSystemFiles(for: r).map(String.init) ?? "unknown"), setup reached its end: \(p.setupReachedItsEnd(for: r).map(String.init) ?? "unknown"), incomplete: \(p.isIncomplete(for: r))")

    case "steam-update":
        // What Steam's own updater is doing in a Steam folder, as Alloy reads it. Reads only.
        guard args.count == 1 else { fail(usage) }
        let state = SteamSelfUpdate.state(steamFolder: URL(fileURLWithPath: args[0]))
        print("[alloy] \(state.map { "\($0.buttonLabel) | \($0.summary)" } ?? "Steam isn't updating itself")")

    case "prefix-init":
        guard let id = args.first.flatMap(UUID.init(uuidString:)), let p = prefixes.prefix(id: id) else { fail(usage) }
        let session = try launcher.launch(gameID: p.id, gameName: "prefix-\(p.name)",
                                          command: try backend.initializePrefixCommand(prefix: p, runtime: runtime(for: p)))
        let state = stream(session, timeout: 600, prefix: p)
        print("[alloy] \(state.summary)")
        exit(state == .exited(code: 0) && p.waitUntilInitialized() ? 0 : 1)

    case "install-runtime":
        // Downloads a game engine package listed in a components manifest, checks it and unpacks it into Runtimes.
        guard let manifestURL = args.first.flatMap({ URL(string: $0) }) else { fail(usage) }
        let manifest = try await RuntimeInstaller.fetchManifest(from: manifestURL)
        guard let package = args.count > 1 ? manifest.runtimes.first(where: { $0.id == args[1] }) : manifest.runtimes.first else {
            fail("No such package in \(manifestURL.absoluteString).")
        }
        let folder = try await RuntimeInstaller.install(package, into: support.appendingPathComponent("Runtimes"),
                                                        downloads: support.appendingPathComponent("Downloads/runtimes")) { fraction, status in
            print("[alloy] \(Int(fraction * 100))% \(status)")
        }
        print("[alloy] Installed \(package.name) in \(LogRedactor.redact(folder.path))")

    case "components":
        // What a game needs, from its files only (nothing is run), and what the environment already has.
        guard args.count >= 2, let id = UUID(uuidString: args[0]), let p = prefixes.prefix(id: id) else { fail(usage) }
        let exe = URL(fileURLWithPath: args[1])
        let traits = GameTraits.inspect(Game(name: exe.lastPathComponent, folder: exe.deletingLastPathComponent(),
                                             executableRelativePath: exe.lastPathComponent))
        print("[alloy] DirectX: \(traits.usage)  machine: \(traits.machine.rawValue)  unreal: \(traits.isUnreal)  dlss: \(traits.dlss)")
        print("[alloy] Visual C++: ships installer \(traits.shipsVisualCppInstaller), imports \(traits.importsVisualCpp)  .NET: \(traits.isDotNet)")
        for c in WindowsComponent.allCases {
            print("[alloy] \(c.displayName): needed \(WindowsComponent.needed(by: traits).contains(c)), installed in \(p.name) \(c.isInstalled(in: p))")
        }
        if let mono = WineMono.expectation(for: runtime(for: p)) {
            print("[alloy] Wine Mono for this runtime: \(mono.fileName) (\(mono.checksums.count) pinned checksum(s)) from \(mono.downloadURL.absoluteString)")
        }

    case "install-dotnet":
        guard let id = args.first.flatMap(UUID.init(uuidString:)), let p = prefixes.prefix(id: id) else { fail(usage) }
        try await WineMono.install(into: p, runtime: runtime(for: p), backend: backend,
                                   downloads: support.appendingPathComponent("Downloads/wine-mono")) { print("[alloy] \($0)") }
        print("[alloy] .NET support (Wine Mono) installed in \(p.name)")

    case "d3dmetal-refresh":
        // alloyctl d3dmetal-refresh: remakes the D3DMetal copy of every engine that can have one, from the D3DMetal
        // Alloy kept when it was added (what the app does by itself after an engine changes).
        guard let kept = D3DMetalImporter.keptCopy(supportDirectory: support) else { fail("No D3DMetal has been added in Setup.") }
        for engine in backend.discoverRuntimes() where engine.d3dMetalCompanion == nil
            && D3DMetalCompanion.canHave(engine, managedRuntimesDirectory: support.appendingPathComponent("Runtimes")) {
            try D3DMetalCompanion.build(for: engine, redist: kept)
            print("[alloy] D3DMetal copy remade for \(engine.displayName)")
        }

    case "install-dotnet-framework":
        // alloyctl install-dotnet-framework <prefix-id>: Microsoft's .NET Framework 4.8, from Microsoft, as the app's
        // "Install Microsoft .NET" does (it replaces Wine Mono in that environment).
        guard let id = args.first.flatMap(UUID.init(uuidString:)), let p = prefixes.prefix(id: id) else { fail(usage) }
        try await DotNetFramework.install(into: p, runtime: runtime(for: p), backend: backend,
                                          downloads: support.appendingPathComponent("Downloads/dotnet-framework")) { print("[alloy] \($0)") }
        print("[alloy] Microsoft .NET Framework 4.8 installed in \(p.name): \(DotNetFramework.isInstalled(in: p))")

    case "install-dotnet-desktop":
        // alloyctl install-dotnet-desktop <prefix-id> <major> [x86]: Microsoft's .NET Desktop Runtime, from Microsoft.
        guard args.count >= 2, let id = UUID(uuidString: args[0]), let p = prefixes.prefix(id: id),
              let need = DotNetDesktopRuntime.need(arch: args.count > 2 ? args[2] : "x64", major: args[1]) else { fail(usage) }
        try await DotNetDesktopRuntime.install(need, into: p, runtime: runtime(for: p), backend: backend,
                                               downloads: support.appendingPathComponent("Downloads/dotnet-desktop")) { print("[alloy] \($0)") }
        print("[alloy] \(need.name) installed in \(p.name)")

    case "install-game":
        // Runs a setup program the user named in the given environment, then reports the game it installed.
        guard args.count >= 3, let id = UUID(uuidString: args[0]), let p = prefixes.prefix(id: id) else { fail(usage) }
        let setup = URL(fileURLWithPath: args[1])
        let r = runtime(for: p)
        let before = GameInstaller.executables(in: p)
        let session = try launcher.launch(gameID: p.id, gameName: "setup-\(args[2])",
                                          command: try GameInstaller.setupCommand(installer: setup, prefix: p, runtime: r, backend: backend))
        let state = stream(session, timeout: 3600, prefix: p)
        let added = GameInstaller.executables(in: p).subtracting(before)
        print("[alloy] Setup \(state.summary.lowercased()); \(added.count) new program(s)")
        guard let game = GameInstaller.installedGame(name: args[2], newExecutables: added, prefix: p) else {
            fail("The setup added no program Alloy can start.")
        }
        print("[alloy] Game: \(LogRedactor.redact(game.executableURL.path))")

    case "install-steam", "install-store":
        // Downloads the store's official installer and runs it in the given environment; the user asked for this.
        let storeArgs = command == "install-steam" ? ["steam"] + args : args
        guard storeArgs.count == 2, let store = GameStore(rawValue: storeArgs[0]),
              let id = UUID(uuidString: storeArgs[1]), let p = prefixes.prefix(id: id) else { fail(usage) }
        let r = runtime(for: p)
        var graphics = GraphicsConfiguration(backend: r.hasDXMT ? .dxmt : r.hasD3DMetal ? .d3dMetal : .wined3dOpenGL)
        graphics.dlss = backend.capabilities(of: r).metalFXUpscaling.contains(graphics.backend)
        let entry = try await StoreInstaller.install(store, into: p, runtime: r, backend: backend, graphics: graphics,
                                                     installer: support.appendingPathComponent("Downloads/\(store.installerFileName)")) { print("[alloy] \($0)") }
        // Same library the app uses; restart the app afterwards so it reads the new entry.
        let settings = JSONFileStore(fileURL: support.appendingPathComponent("settings.json")).load(default: AppSettings())
        let library = GameLibrary(fileURL: settings.libraryLocation)
        try library.add(entry)
        print("[alloy] \(store.displayName) installed: \(entry.executableURL.path); added to the library")

    case "check-stores":
        // Asks each store's sign-in server for an answer from macOS; nothing is downloaded or run.
        for store in GameStore.allCases {
            let status = await StoreConnectivity.check(store)
            print("\(store.displayName): \(status)")
            if let why = StoreConnectivity.explanation(status, store: store) { print("  \(why)") }
        }

    case "crossover-steam":
        // Steam games installed in CrossOver's bottles (read only); with --add, listed in that Alloy environment's Steam.
        let found = CrossOverSteam.libraries(bottlesFolder: CrossOverSteam.bottlesFolder(home: FileManager.default.homeDirectoryForCurrentUser))
        for library in found { print("\(library.bottle): \(library.games.joined(separator: ", ")) (\(library.folder.path))") }
        if found.isEmpty { print("No Steam games found in CrossOver.") }
        if args.count == 2, args[1] == "--add" {
            guard let id = UUID(uuidString: args[0]), let prefix = prefixes.prefix(id: id) else { fail(usage) }
            guard let steam = StoreInstaller.executable(of: .steam, in: prefix)?.deletingLastPathComponent() else { fail("Steam isn't installed in \(prefix.name).") }
            print("Added \(try CrossOverSteam.add(found, toSteamFolder: steam)) libraries to \(prefix.name)'s Steam.")
        }
    case "steam-library":
        // Gives the Steam in an environment a library folder inside another folder (the Steam page's menu does this).
        guard args.count == 2, let id = UUID(uuidString: args[0]), let p = prefixes.prefix(id: id),
              let steam = StoreInstaller.executable(of: .steam, in: p)?.deletingLastPathComponent() else { fail(usage) }
        let added = try SteamLibraryFolders.addLibrary(at: URL(fileURLWithPath: args[1]), steamFolder: steam, prefix: p.path)
        print("[alloy] Steam library \(added.isNew ? "added" : "already there"): drive \(added.drive), \(added.folder.path)")

    case "steam-move":
        // Moves an installed Steam game to the library inside another folder (the game's menu does this).
        guard args.count == 3, let id = UUID(uuidString: args[0]), let p = prefixes.prefix(id: id), let app = UInt32(args[1]),
              let steam = StoreInstaller.executable(of: .steam, in: p)?.deletingLastPathComponent() else { fail(usage) }
        let libraries = SteamLibraryFolders.folders(steamFolder: steam, prefix: p.path)
        let added = try SteamLibraryFolders.addLibrary(at: URL(fileURLWithPath: args[2]), steamFolder: steam, prefix: p.path)
        let plan = try GameRelocation.planSteamMove(appID: app, libraries: libraries, to: added.folder)
        try GameRelocation.run(plan)
        print("[alloy] Moved app \(app) (\(ByteCountFormatter.string(fromByteCount: plan.needed, countStyle: .file))) to \(added.folder.path)")

    case "store-games":
        guard let id = args.first.flatMap(UUID.init(uuidString:)), let p = prefixes.prefix(id: id) else { fail(usage) }
        for store in GameStore.allCases {
            for found in StoreLibraryScanner.installedGames(of: store, in: p) { print("\(store.displayName)\t\(found.name)\t\(found.launchArgument)") }
        }

    case "install-vcruntime":
        // Microsoft's Visual C++ 2015–2022 runtime (x64 and x86), downloaded from Microsoft; the user asked for this.
        guard let id = args.first.flatMap(UUID.init(uuidString:)), let p = prefixes.prefix(id: id) else { fail(usage) }
        let versions = try await VisualCppRuntime.install(into: p, runtime: runtime(for: p), backend: backend,
                                                          downloads: support.appendingPathComponent("Downloads/vcredist")) { print("[alloy] \($0)") }
        for (arch, version) in versions.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            print("[alloy] Visual C++ \(arch.rawValue): \(version)")
        }

    case "stop-game":
        // What Stop does for a game its store started: only the programs from the game's folder are ended.
        guard args.count >= 2, let id = UUID(uuidString: args[0]), let p = prefixes.prefix(id: id) else { fail(usage) }
        let folder = URL(fileURLWithPath: args[1]).standardizedFileURL
        let ended = WineProcesses.endPrograms(in: p.path, under: folder)
        print("[alloy] asked \(ended.count) program\(ended.count == 1 ? "" : "s") in \(folder.lastPathComponent) to stop: \(ended)")
        Thread.sleep(forTimeInterval: 5)
        print("[alloy] still running there: \(WineProcesses.programs(in: p.path, under: folder, among: WineProcesses.inWineEnvironments()))")
        print("[alloy] Steam still open: \(WineProcesses.steamIsRunning(in: p.path))")

    case "run":
        guard args.count >= 2, let id = UUID(uuidString: args[0]), let p = prefixes.prefix(id: id) else { fail(usage) }
        let exe = URL(fileURLWithPath: args[1]).standardizedFileURL
        var graphics = GraphicsConfiguration()
        var env: [String: String] = [:]
        var timeout: TimeInterval = 900
        var metricsHidden = false
        var steamOverlay = false
        var shaderCacheID: UUID?
        var runtimeOverride: URL?
        var scrollSpeed = ScrollSpeed.standard
        var largeAddressSpace = true
        var rayTracing = true
        var programArgs: [String] = []
        var frameGenerationLibrary: URL?
        var cncDDrawFolder: URL?
        var directDraw = DirectDrawMode.automatic
        var i = 2
        while i < args.count {
            switch args[i] {
            case "--graphics":
                i += 1
                guard i < args.count, let kind = GraphicsBackendKind(rawValue: args[i]) else { fail(usage) }
                graphics.backend = kind
            case "--hud": graphics.metalHUD = true
            case "--metrics-hidden": metricsHidden = true
            case "--dlss": graphics.dlss = true
            // Testing: as with "Steam overlay in games" on in Settings.
            case "--steam-overlay": steamOverlay = true
            case "--frame-generation":
                // Testing: Alloy frame generation with the loader at this path (its core sits beside it), as the
                // app turns it on from Alloy.app's Frameworks.
                i += 1
                guard i < args.count else { fail(usage) }
                frameGenerationLibrary = URL(fileURLWithPath: args[i]).standardizedFileURL
                graphics.generatedFrames = true
            case "--cnc-ddraw":
                // Testing: cnc-ddraw from this folder, as the app uses Alloy.app's Resources/cnc-ddraw.
                i += 1
                guard i < args.count else { fail(usage) }
                cncDDrawFolder = URL(fileURLWithPath: args[i]).standardizedFileURL
            case "--directdraw":
                i += 1
                guard i < args.count, let mode = DirectDrawMode(rawValue: args[i]) else { fail(usage) }
                directDraw = mode
            case "--metalfx":
                i += 1
                guard i < args.count, let factor = Double(args[i]), MetalFXSpatialUpscaling.validFactors.contains(factor) else { fail(usage) }
                graphics.metalFXSpatialFactor = factor
            case "--dx11": graphics.forceDX11 = true
            case "--runtime":
                // Testing: run the environment on another engine (its wine binary) without changing the environment.
                i += 1
                guard i < args.count, FileManager.default.isExecutableFile(atPath: args[i]) else { fail(usage) }
                runtimeOverride = URL(fileURLWithPath: args[i])
            case "--queued-frames-default": graphics.frameQueue = .game
            case "--frames":
                i += 1
                guard i < args.count, let queue = ["1": FrameQueue.lowInputDelay, "2": .standard, "game": .game][args[i]] else { fail(usage) }
                graphics.frameQueue = queue
            case "--scroll-speed":
                i += 1
                guard i < args.count, let percent = Int(args[i]), ScrollSpeed.range.contains(percent) else { fail(usage) }
                scrollSpeed = percent
            case "--no-avx": graphics.advertiseAVX = false
            case "--no-large-address": largeAddressSpace = false
            case "--no-ray-tracing": rayTracing = false
            case "--sync":
                i += 1
                guard i < args.count, let mode = SyncMode(rawValue: args[i]) else { fail(usage) }
                graphics.syncMode = mode
            case "--fps-cap":
                i += 1
                guard i < args.count else { fail(usage) }
                switch args[i] {
                case "display": graphics.frameRateCap = .displayMaximum
                case "off": graphics.frameRateCap = .off
                default:
                    guard let fps = Int(args[i]), fps > 0 else { fail(usage) }
                    graphics.frameRateCap = .fixed(fps)
                }
            case "--timeout":
                i += 1
                guard i < args.count, let t = TimeInterval(args[i]) else { fail(usage) }
                timeout = t
            case "--shader-cache":
                i += 1
                guard i < args.count, let id = UUID(uuidString: args[i]) else { fail(usage) }
                shaderCacheID = id
            case "--env":
                i += 1
                guard i < args.count, let eq = args[i].firstIndex(of: "=") else { fail(usage) }
                env[String(args[i][..<eq])] = String(args[i][args[i].index(after: eq)...])
            case "--":
                programArgs = Array(args[(i + 1)...]); i = args.count
            default: fail("Unknown option \(args[i])\n\(usage)")
            }
            i += 1
        }
        var game = Game(id: shaderCacheID ?? UUID(), name: exe.deletingPathExtension().lastPathComponent, folder: exe.deletingLastPathComponent(),
                        executableRelativePath: exe.lastPathComponent, prefixID: p.id, arguments: programArgs,
                        environment: env, graphics: graphics)
        game.scrollSpeedPercent = scrollSpeed
        game.largeAddressSpace = largeAddressSpace
        game.rayTracing = rayTracing
        game.directDraw = directDraw
        let r = runtimeOverride.map { backend.makeRuntime(kind: .custom, binary: $0, root: $0.deletingLastPathComponent().deletingLastPathComponent()) }
            ?? runtime(for: p)
        if graphics.metalFXSpatialFactor != nil && !backend.capabilities(of: r).metalFXSpatialUpscaling.contains(graphics.backend) {
            fail("MetalFX upscaling is not available for \(graphics.backend.displayName) in \(r.displayName).")
        }
        // With --shader-cache <id>, shaders are kept as the app keeps them for the game with that ID.
        let shaders = shaderCacheID != nil && graphics.backend == .dxmt ? ShaderCache.prepare(for: game, supportDirectory: support) : nil
        let cmd = try backend.launchCommand(for: game, prefix: p, runtime: r,
                                            options: LaunchOptions(loadMetricsHUD: metricsHidden, shaderCacheDirectory: shaders,
                                                                  steamOverlay: steamOverlay,
                                                                  frameGenerationLibrary: frameGenerationLibrary,
                                                                  cncDDrawFolder: cncDDrawFolder ?? CncDDraw.bundledFolder))
        // As the app does: after a move to another engine, Wine's refresh runs first with Alloy's overrides.
        // Started by the game instead, it stops at Wine Mono's download prompt.
        if p.needsWineUpdate(for: r) {
            let update = LaunchSession(command: try backend.updatePrefixCommand(prefix: p, runtime: r), logFile: nil)
            try update.start()
            print("[alloy] Wine refreshed \(p.name) for \(r.displayName): \(update.waitUntilExit(timeout: 180).summary)")
        }
        // As the app does: an environment whose setup was cut short is completed before anything starts in it.
        if p.isIncomplete(for: r) {
            let missing = p.missingSystemFiles(for: r) ?? -1
            let repair = LaunchSession(command: try backend.repairPrefixCommand(prefix: p, runtime: r), logFile: nil)
            try repair.start()
            print("[alloy] \(p.name)'s setup was interrupted (\(missing) Windows files missing, setup reached its end: \(p.setupReachedItsEnd(for: r).map(String.init) ?? "unknown")); completing it: \(repair.waitUntilExit(timeout: 300).summary)")
            p.waitUntilSetupIsWritten(for: r)
            p.noteRepair(for: r)
            print("[alloy] now missing: \(p.missingSystemFiles(for: r) ?? -1), setup reached its end: \(p.setupReachedItsEnd(for: r).map(String.init) ?? "unknown")")
        }
        if graphics.dlss {
            guard backend.capabilities(of: r).metalFXUpscaling.contains(graphics.backend) else {
                fail("DLSS → MetalFX is not available for \(graphics.backend.displayName) in \(r.displayName).")
            }
            let managed = r.root.standardizedFileURL.path.hasPrefix(support.appendingPathComponent("Runtimes").standardizedFileURL.path + "/")
            // As the app does: on D3DMetal the files come from the engine's D3DMetal copy, not from the engine itself.
            try MetalFXDLSS.installShims(from: graphics.backend == .d3dMetal ? r.filesForD3DMetal : r, into: p, runtimeIsManaged: managed)
            if !MetalFXDLSS.hasRegistryPath(p) {
                let reg = LaunchSession(command: MetalFXDLSS.registryCommand(like: cmd), logFile: nil)
                try reg.start()
                print("[alloy] DLSS → MetalFX registry entry: \(reg.waitUntilExit(timeout: 60).summary)")
            }
        }
        if VideoPlayback.needsSetup(prefix: p, runtime: r) {
            try VideoPlayback.prepare(prefix: p, runtime: r, like: cmd)
            print("[alloy] Video playback (winegstreamer) added to \(p.name)")
        }
        if !CrashDialog.isOff(in: p) {
            let reg = LaunchSession(command: CrashDialog.turnOffCommand(like: cmd), logFile: nil)
            try reg.start()
            print("[alloy] Crash window turned off in \(p.name) (crashes go to the log): \(reg.waitUntilExit(timeout: 30).summary)")
        }
        if !WindowsFontLinks.registryIsSet(in: p.path), let fontList = try WindowsFontLinks.registryCommand(like: cmd, prefix: p.path) {
            let reg = LaunchSession(command: fontList, logFile: nil)
            try reg.start()
            print("[alloy] Fonts in C:\\Windows\\Fonts added to Windows' font list in \(p.name): \(reg.waitUntilExit(timeout: 30).summary)")
        }
        if !ScaledFullscreen.isOn(in: p) {
            let reg = LaunchSession(command: ScaledFullscreen.turnOnCommand(like: cmd), logFile: nil)
            try reg.start()
            print("[alloy] Scaled fullscreen turned on in \(p.name) (no display mode changes): \(reg.waitUntilExit(timeout: 30).summary)")
            // Wine keeps the screen modes of the session it started with (see AppModel's start): a fresh one for the game.
            WineServer.waitUntilStopped(p, timeout: 10)
        }
        if !MouseInFullscreen.isSet(true, in: p) {
            let reg = LaunchSession(command: MouseInFullscreen.command(on: true, like: cmd), logFile: nil)
            try reg.start()
            print("[alloy] Pointer kept on a fullscreen game's display in \(p.name): \(reg.waitUntilExit(timeout: 30).summary)")
        }
        let start = Date()
        let session = try launcher.launch(gameID: game.id, gameName: game.name, command: cmd)
        PerformanceRecord.watch(session, prefix: p.path)
        if !graphics.backend.runsDirectX12(on: r) {
            let path = graphics.backend.displayName
            DirectX12Request.watch(session) { print("[alloy] The game asked for DirectX 12, which \(path) doesn't have; use --graphics d3dMetal") }
        }
        let state = stream(session, timeout: timeout, prefix: p)
        print("[alloy] \(state.summary) after \(Int(Date().timeIntervalSince(start)))s; log: \(session.logFile?.path ?? "-")")
        if let sp = SuperpositionResult.parse(log: session.fullLog) {
            print(String(format: "[alloy] Superposition FPS: min %.1f  avg %.1f  max %.1f  (%d scenes)",
                         sp.minFPS, sp.averageFPS, sp.maxFPS, sp.sceneAverages.count))
        }
        for f in DiagnosticService.analyze(log: session.fullLog, exitState: state, requestedGraphics: graphics.backend) {
            print("[alloy] [\(f.severity.rawValue)] \(f.title)")
        }

    default:
        fail(usage)
    }
} catch {
    fail("error: " + error.localizedDescription)
}
