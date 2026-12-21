import Foundation

/// D3DMetal for Alloy's own engine, so DirectX 12 games, and Steam and Epic games in their store's environment, can
/// use it without moving to another engine.
///
/// Alloy's engine is built from CodeWeavers' CrossOver sources, which have the hooks D3DMetal needs (the Mac driver's
/// D3DMetal support, `__wine_unix_call` for D3DMetal's DLLs, `CX_APPLEGPTK_LIBD3DSHARED_PATH`). D3DMetal replaces
/// d3d11, dxgi and friends, which DXMT also replaces, so the two can't share one folder: D3DMetal goes into a copy of
/// the engine kept inside the engine's own folder (`d3dmetal/wine`), made with APFS clones so it takes almost no
/// space. To Alloy it is the same engine, so environments keep their engine and their Wine server; only programs set
/// to D3DMetal start from the copy. Tested 2026-11-29 on an M4 with Game Porting Toolkit 3.0's D3DMetal: a DirectX 12
/// program created its device and finished GPU work, also while the environment's Steam ran on the engine itself.
///
/// D3DMetal is Apple's and isn't redistributable: Alloy never downloads or ships it. It comes from Apple's Game
/// Porting Toolkit, which the person downloads themselves; Alloy keeps a copy of just D3DMetal's files so the engines
/// installed later get it too.
public enum D3DMetalCompanion {
    public static let folderName = "d3dmetal"
    static let stampName = "alloy-d3dmetal.json"

    /// What the copy was made from, so a changed engine gets a fresh copy.
    struct Stamp: Codable, Equatable {
        var engineNtdllSize: Int64
        var engineNtdllModified: Double
        var d3dMetalVersion: String?
        var createdAt: Date
    }

    /// `<engine folder>/d3dmetal/wine`, beside the engine's `wine`.
    public static func location(forEngineRoot root: URL) -> URL {
        root.standardizedFileURL.deletingLastPathComponent().appendingPathComponent("\(folderName)/wine", isDirectory: true)
    }

    /// The engine's D3DMetal copy, when there is one made from the engine as it is now.
    public static func find(forEngineRoot root: URL, binaryName: String, fileManager: FileManager = .default) -> URL? {
        let companion = location(forEngineRoot: root)
        guard fileManager.isExecutableFile(atPath: companion.appendingPathComponent("bin/\(binaryName)").path),
              fileManager.fileExists(atPath: companion.appendingPathComponent("lib/external/D3DMetal.framework").path),
              let stamp = JSONFileStore<Stamp?>(fileURL: companion.deletingLastPathComponent().appendingPathComponent(stampName)).load(default: nil),
              let now = ntdllStamp(engineRoot: root, fileManager: fileManager),
              stamp.engineNtdllSize == now.size, stamp.engineNtdllModified == now.modified else { return nil }
        // Copies made before Alloy left the engine's stand-ins out still have them: take them out now.
        removeEngineStandIns(wineRoot: companion, fileManager: fileManager)
        // Copies made before Alloy put D3DMetal's own DLSS library in still have the engine's: put it right now.
        useD3DMetalsDLSSLibrary(wineRoot: companion, fileManager: fileManager)
        // Copies made before Alloy put Wine's own d3d10core in still have the engine's: put it right now.
        useWinesDirect3D10Core(wineRoot: companion, fileManager: fileManager)
        return companion
    }

    /// Games reach DLSS through `nvngx`. The engine's own `nvngx.dll` is DXMT's and works with DXMT's Metal side,
    /// which programs on D3DMetal don't load, so in the D3DMetal copy `nvngx` has to be D3DMetal's. Game Porting
    /// Toolkit 3.0 ships it under that name and it replaces the engine's with the other D3DMetal libraries; 4.0 beta 4
    /// ships it only as `nvngx-on-metalfx` (Apple's Read Me says to rename both halves), and the engine's `nvngx.dll`
    /// stayed in the copy beside D3DMetal's `nvngx.so`: Cyberpunk 2077 then got no DLSS at all on D3DMetal 4 (found
    /// 2026-12-17). Only the copy is changed; the engine's own file is a separate clone and stays.
    static func useD3DMetalsDLSSLibrary(wineRoot: URL, fileManager: FileManager) {
        let lib = wineRoot.appendingPathComponent("lib/wine")
        for (folder, ext) in [("x86_64-windows", "dll"), ("x86_64-unix", "so")] {
            let source = lib.appendingPathComponent("\(folder)/nvngx-on-metalfx.\(ext)")
            let target = lib.appendingPathComponent("\(folder)/nvngx.\(ext)")
            guard fileManager.fileExists(atPath: source.path),
                  !fileManager.contentsEqual(atPath: source.path, andPath: target.path) else { continue }
            if fileManager.fileExists(atPath: target.path) || (try? fileManager.destinationOfSymbolicLink(atPath: target.path)) != nil {
                try? fileManager.removeItem(at: target)
            }
            try? fileManager.copyItem(at: source, to: target)
        }
    }

    /// The file the engine keeps Wine's own `d3d10core.dll` under, beside its own.
    static let winesDirect3D10Core = "d3d10core-wine.dll"

    /// Direct2D and Direct3D 10.1 start through `d3d10core`. The engine's own `d3d10core.dll` is DXMT's and needs
    /// `D3D11CoreCreateDevice`, which D3DMetal's `d3d11.dll` doesn't have, so in the D3DMetal copy a program that draws
    /// its window with Direct2D stopped at start ("unimplemented function D3D11.DLL.D3D11CoreCreateDevice": the
    /// Rockstar Games Launcher, so Red Dead Redemption 2 never started on D3DMetal; found 2026-12-19). Wine's own
    /// `d3d10core` asks `dxgi` instead, which D3DMetal's answers, as with D3DMetal in CrossOver. The engine ships
    /// Wine's as `d3d10core-wine.dll`. Only the copy is changed; the engine's own file is a separate clone and stays.
    static func useWinesDirect3D10Core(wineRoot: URL, fileManager: FileManager) {
        let windows = wineRoot.appendingPathComponent("lib/wine/x86_64-windows")
        let source = windows.appendingPathComponent(winesDirect3D10Core)
        let target = windows.appendingPathComponent("d3d10core.dll")
        guard fileManager.fileExists(atPath: source.path),
              !fileManager.contentsEqual(atPath: source.path, andPath: target.path) else { return }
        if fileManager.fileExists(atPath: target.path) || (try? fileManager.destinationOfSymbolicLink(atPath: target.path)) != nil {
            try? fileManager.removeItem(at: target)
        }
        try? fileManager.copyItem(at: source, to: target)
    }

    /// The engine's own stand-ins for a game's `sl.interposer.dll` and `amd_fidelityfx_dx12.dll` forward their
    /// functions to DXMT's Direct3D 12. D3DMetal's d3d12 has none of them, so in the D3DMetal copy Wine would load a
    /// stand-in whose functions lead nowhere, and the game stops at start (Cyberpunk 2077: "unimplemented function
    /// sl.interposer.dll.slInit", or a read at address 0 from its FSR 3.1 query). Without them the game's own files load,
    /// as they do with D3DMetal in CrossOver. Only Alloy's stand-ins are taken out (each is told by the forward it holds),
    /// and only in the copy: the engine's own files are a separate clone and stay.
    static func removeEngineStandIns(wineRoot: URL, fileManager: FileManager) {
        let windows = wineRoot.appendingPathComponent("lib/wine/x86_64-windows")
        for (name, marker) in [(StreamlineStandIn.fileName, StreamlineStandIn.marker),
                               (FidelityFXStandIn.fileName, FidelityFXStandIn.marker)] {
            let file = windows.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: file, options: .alwaysMapped),
                  data.range(of: Data(marker.utf8)) != nil else { continue }
            try? fileManager.removeItem(at: file)
        }
    }

    /// An engine Alloy installed whose Wine has CrossOver's D3DMetal hooks and no D3DMetal of its own.
    public static func canHave(_ runtime: WineRuntime, managedRuntimesDirectory: URL?, fileManager: FileManager = .default) -> Bool {
        guard let managed = managedRuntimesDirectory?.standardizedFileURL.path,
              runtime.root.standardizedFileURL.path.hasPrefix(managed + "/"),
              !fileManager.fileExists(atPath: runtime.root.appendingPathComponent("lib/external/D3DMetal.framework").path),
              let manifest = D3DMetalImporter.manifest(for: runtime),
              [TranslationLayer.dxmt.rawValue, TranslationLayer.none.rawValue].contains(manifest.translationLayer) else { return false }
        let ntdll = runtime.root.appendingPathComponent("lib/wine/x86_64-unix/ntdll.so")
        let data = (try? Data(contentsOf: ntdll, options: .alwaysMapped)) ?? Data()
        return data.range(of: Data("CX_APPLEGPTK_LIBD3DSHARED_PATH".utf8)) != nil
    }

    /// Makes (or remakes) the engine's D3DMetal copy. The engine itself and the toolkit are only read.
    @discardableResult
    public static func build(for runtime: WineRuntime, redist: D3DMetalRedistributable,
                             fileManager: FileManager = .default) throws -> URL {
        let companion = location(forEngineRoot: runtime.root)
        if let problem = EnginePath.problem(with: companion) { throw AlloyError.runtimeUnavailable(problem) }
        let folder = companion.deletingLastPathComponent()
        let staging = folder.appendingPathComponent("wine.partial-\(UUID().uuidString.prefix(8))", isDirectory: true)
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            // APFS clones: the copy shares the engine's blocks until a file changes.
            try fileManager.copyItem(at: runtime.root.resolvingSymlinksInPath(), to: staging)
            try layer(redist, into: staging, fileManager: fileManager)
            removeEngineStandIns(wineRoot: staging, fileManager: fileManager)
            useD3DMetalsDLSSLibrary(wineRoot: staging, fileManager: fileManager)
            useWinesDirect3D10Core(wineRoot: staging, fileManager: fileManager)
            try MetalFXDLSS.provideD3DMetalShim(wineRoot: staging, fileManager: fileManager)
            guard let now = ntdllStamp(engineRoot: runtime.root, fileManager: fileManager) else {
                throw AlloyError.runtimeUnavailable("The engine has no ntdll.so.")
            }
            if fileManager.fileExists(atPath: companion.path) { try fileManager.removeItem(at: companion) }
            try fileManager.moveItem(at: staging, to: companion)
            try JSONFileStore<Stamp>(fileURL: folder.appendingPathComponent(stampName))
                .save(Stamp(engineNtdllSize: now.size, engineNtdllModified: now.modified,
                            d3dMetalVersion: redist.version, createdAt: Date()))
        } catch {
            try? fileManager.removeItem(at: staging)
            if let error = error as? AlloyError { throw error }
            throw AlloyError.persistenceFailed("Could not add D3DMetal to \(runtime.displayName): \(error.localizedDescription)")
        }
        return companion
    }

    /// The D3DMetal libraries in a redistributable: each `x86_64-unix/<name>.so` that is D3DMetal's shared library
    /// (Apple ships them as links to `libd3dshared.dylib`), with its `x86_64-windows/<name>.dll`. Only these are taken,
    /// never the rest of a toolkit's Wine (Game Porting Toolkit apps carry a whole Wine 7.7).
    public static func libraries(in redist: D3DMetalRedistributable, fileManager: FileManager = .default) -> [String] {
        let unix = redist.lib.appendingPathComponent("wine/x86_64-unix")
        let windows = redist.lib.appendingPathComponent("wine/x86_64-windows")
        let shared = redist.lib.appendingPathComponent("external/libd3dshared.dylib").resolvingSymlinksInPath().standardizedFileURL.path
        let names = (try? fileManager.contentsOfDirectory(atPath: unix.path)) ?? []
        return names.filter { $0.hasSuffix(".so") }.map { String($0.dropLast(3)) }.filter { name in
            let so = unix.appendingPathComponent("\(name).so")
            guard fileManager.fileExists(atPath: windows.appendingPathComponent("\(name).dll").path) else { return false }
            // A link to D3DMetal's library, or (in a copy that resolved the links) the same file.
            return so.resolvingSymlinksInPath().standardizedFileURL.path == shared
                || fileManager.contentsEqual(atPath: so.path, andPath: shared)
        }.sorted()
    }

    /// Puts D3DMetal's framework, its shared library and its DLLs into a Wine folder, replacing the DLLs of the same
    /// name (DXMT's d3d11 and dxgi in Alloy's engine).
    static func layer(_ redist: D3DMetalRedistributable, into wineRoot: URL, fileManager: FileManager) throws {
        let names = libraries(in: redist, fileManager: fileManager)
        guard names.contains("d3d12"), names.contains("dxgi") else {
            throw AlloyError.runtimeUnavailable("\(redist.lib.path) doesn't hold D3DMetal's DirectX libraries.")
        }
        let external = wineRoot.appendingPathComponent("lib/external")
        try fileManager.createDirectory(at: external, withIntermediateDirectories: true)
        for item in ["D3DMetal.framework", "libd3dshared.dylib"] {
            let target = external.appendingPathComponent(item)
            if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
            try fileManager.copyItem(at: redist.lib.appendingPathComponent("external/\(item)"), to: target)
        }
        let lib = wineRoot.appendingPathComponent("lib/wine")
        for name in names {
            let so = lib.appendingPathComponent("x86_64-unix/\(name).so")
            let dll = lib.appendingPathComponent("x86_64-windows/\(name).dll")
            for old in [so, dll] where fileManager.fileExists(atPath: old.path) || (try? fileManager.destinationOfSymbolicLink(atPath: old.path)) != nil {
                try fileManager.removeItem(at: old)
            }
            try fileManager.createSymbolicLink(atPath: so.path, withDestinationPath: "../../external/libd3dshared.dylib")
            try fileManager.copyItem(at: redist.lib.appendingPathComponent("wine/x86_64-windows/\(name).dll"), to: dll)
        }
    }

    static func ntdllStamp(engineRoot: URL, fileManager: FileManager) -> (size: Int64, modified: Double)? {
        let ntdll = engineRoot.appendingPathComponent("lib/wine/x86_64-unix/ntdll.so")
        guard let attributes = try? fileManager.attributesOfItem(atPath: ntdll.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate else { return nil }
        return (size, modified)
    }
}

extension D3DMetalImporter {
    /// Where Alloy keeps its copy of the person's D3DMetal: `<Alloy>/D3DMetal/<version>/lib`, with only D3DMetal's
    /// own files (about 70 MB), so engines installed later get D3DMetal without the toolkit.
    public static func keptCopiesFolder(supportDirectory: URL) -> URL {
        supportDirectory.appendingPathComponent("D3DMetal", isDirectory: true)
    }

    /// Copies just D3DMetal's files from the toolkit into Alloy's folder, replacing an earlier copy of that version.
    public static func keep(_ redist: D3DMetalRedistributable, supportDirectory: URL,
                            fileManager: FileManager = .default) throws -> D3DMetalRedistributable {
        let names = D3DMetalCompanion.libraries(in: redist, fileManager: fileManager)
        guard names.contains("d3d12") else { throw AlloyError.runtimeUnavailable("\(redist.lib.path) doesn't hold D3DMetal's DirectX libraries.") }
        let version = PrefixManager.slug(redist.version ?? "unknown")
        let folder = keptCopiesFolder(supportDirectory: supportDirectory).appendingPathComponent(version, isDirectory: true)
        let staging = folder.deletingLastPathComponent().appendingPathComponent("\(version).partial-\(UUID().uuidString.prefix(8))")
        let lib = staging.appendingPathComponent("lib")
        do {
            try fileManager.createDirectory(at: lib.appendingPathComponent("external"), withIntermediateDirectories: true)
            for item in ["D3DMetal.framework", "libd3dshared.dylib"] {
                try fileManager.copyItem(at: redist.lib.appendingPathComponent("external/\(item)"),
                                         to: lib.appendingPathComponent("external/\(item)"))
            }
            for dir in ["x86_64-unix", "x86_64-windows"] {
                try fileManager.createDirectory(at: lib.appendingPathComponent("wine/\(dir)"), withIntermediateDirectories: true)
            }
            for name in names {
                try fileManager.createSymbolicLink(atPath: lib.appendingPathComponent("wine/x86_64-unix/\(name).so").path,
                                                   withDestinationPath: "../../external/libd3dshared.dylib")
                try fileManager.copyItem(at: redist.lib.appendingPathComponent("wine/x86_64-windows/\(name).dll"),
                                         to: lib.appendingPathComponent("wine/x86_64-windows/\(name).dll"))
            }
            if fileManager.fileExists(atPath: folder.path) { try fileManager.removeItem(at: folder) }
            try fileManager.moveItem(at: staging, to: folder)
        } catch {
            try? fileManager.removeItem(at: staging)
            throw AlloyError.persistenceFailed("Could not keep a copy of D3DMetal: \(error.localizedDescription)")
        }
        return D3DMetalRedistributable(lib: folder.appendingPathComponent("lib"), version: redist.version)
    }

    /// The newest D3DMetal Alloy kept a copy of.
    public static func keptCopy(supportDirectory: URL, fileManager: FileManager = .default) -> D3DMetalRedistributable? {
        let folder = keptCopiesFolder(supportDirectory: supportDirectory)
        let versions = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return versions.filter { !$0.lastPathComponent.contains(".partial-") }
            .compactMap { locate(in: $0, maxDepth: 1, fileManager: fileManager) }
            .max { D3DMetalVersion.isOlder($0.version, than: $1.version) }
    }
}
