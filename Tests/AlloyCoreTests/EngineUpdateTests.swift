import Foundation
import Testing
@testable import AlloyCore

@Suite struct EngineUpdateTests {
    func engine(_ dir: TempDir, _ folder: String, version: String = "11.0", d3dMetal: Bool = false) -> WineRuntime {
        let root = dir.url.appendingPathComponent("Runtimes/\(folder)/wine")
        return WineRuntime(kind: .custom, wineBinary: root.appendingPathComponent("bin/wine"), root: root,
                           version: version, hasD3DMetal: d3dMetal, hasDXMT: true)
    }

    func marker(_ id: String, _ seconds: TimeInterval) -> RuntimeInstaller.Marker {
        RuntimeInstaller.Marker(id: id, version: id, sha256: "", installedAt: Date(timeIntervalSince1970: seconds))
    }

    @Test func movesOlderDXMTEnginesOfTheSameWineToTheNewestPackage() {
        let dir = TempDir()
        let managed = dir.url.appendingPathComponent("Runtimes")
        let built = engine(dir, "dxmt-0-80-local")           // made on this Mac, no package marker
        let old = engine(dir, "alloy-dxmt-2"), new = engine(dir, "alloy-dxmt-3")
        let d3dm = engine(dir, "d3dmetal-4", d3dMetal: true)
        let wine10 = engine(dir, "dxmt-wine10", version: "10.0")
        let elsewhere = WineRuntime(kind: .wineDevel, wineBinary: URL(fileURLWithPath: "/Applications/Wine Devel.app/wine/bin/wine"),
                                    root: URL(fileURLWithPath: "/Applications/Wine Devel.app/wine"), version: "11.0", hasDXMT: true)
        let markers = [old.id: marker("dxmt-0.80-cx26.3-2", 100), new.id: marker("dxmt-0.80-cx26.3-3", 200)]
        let all = [built, old, new, d3dm, wine10, elsewhere]
        func update(_ r: WineRuntime) -> WineRuntime? {
            EngineUpdate.newer(than: r, among: all, managedDirectory: managed) { markers[$0.id] }
        }
        #expect(update(built) == new)
        #expect(update(old) == new)
        #expect(update(new) == nil)
        #expect(update(d3dm) == nil)          // D3DMetal environments stay on D3DMetal
        #expect(update(wine10) == nil)        // another Wine version could need its files updated
        #expect(update(elsewhere) == nil)     // only engines in Alloy's own folder
    }

    @Test func offersToRemoveOnlyOlderPackagedBuildsOfTheNewestEngine() {
        let dir = TempDir()
        let managed = dir.url.appendingPathComponent("Runtimes")
        let built = engine(dir, "dxmt-0-80-local")
        let first = engine(dir, "alloy-dxmt-1"), old = engine(dir, "alloy-dxmt-2"), new = engine(dir, "alloy-dxmt-3")
        let d3dm = engine(dir, "d3dmetal-4", d3dMetal: true)
        let wine10 = engine(dir, "dxmt-wine10", version: "10.0")
        let markers = [first.id: marker("dxmt-0.80-cx26.3-1", 50), old.id: marker("dxmt-0.80-cx26.3-2", 100),
                       new.id: marker("dxmt-0.80-cx26.3-3", 200), wine10.id: marker("dxmt-0.80-wine10-1", 10)]
        let gone = EngineUpdate.superseded(among: [built, first, old, new, d3dm, wine10], managedDirectory: managed) { markers[$0.id] }
        #expect(Set(gone.map(\.id)) == [first.id, old.id])
        #expect(EngineUpdate.superseded(among: [new, built], managedDirectory: managed) { markers[$0.id] }.isEmpty)
    }

    @Test func readsThePackageMarkerBesideTheEngine() throws {
        let dir = TempDir()
        let r = engine(dir, "alloy-dxmt-3")
        let m = marker("dxmt-0.80-cx26.3-3", 200)
        dir.write("Runtimes/alloy-dxmt-3/\(RuntimeInstaller.markerName)", try RuntimeInstaller.encoder.encode(m))
        #expect(EngineUpdate.marker(of: r) == m)
        #expect(EngineUpdate.marker(of: engine(dir, "none")) == nil)
    }

    /// Setup offers the website's engine only when it is newer than every installed package.
    @Test func theWebsitesEngineIsAnUpdateOnlyWhenNewer() {
        let site = RuntimePackage(id: "dxmt-0.80-1", name: "Alloy Game Engine", version: "0.80", url: URL(string: "https://example.com/e.tar.xz")!,
                                  sha256: "", downloadBytes: 1, installedBytes: 1)
        func installed(_ id: String, _ version: String) -> RuntimeInstaller.Marker {
            RuntimeInstaller.Marker(id: id, version: version, sha256: "", installedAt: Date())
        }
        #expect(EngineUpdate.isUpdate(site, installed: []))
        #expect(!EngineUpdate.isUpdate(site, installed: [installed("dxmt-0.80-1", "0.80")]))
        #expect(!EngineUpdate.isUpdate(site, installed: [installed("dxmt-0.90-d12", "0.90")]))
        #expect(!EngineUpdate.isUpdate(site, installed: [installed("dxmt-0.80-d12", "0.80")]))
        #expect(EngineUpdate.isUpdate(site, installed: [installed("dxmt-0.72-1", "0.72")]))
    }
}

/// Alloy 3.0 starts nothing on the engine from Alloy 2.1.4 and older.
@Suite struct EngineRequirementTests {
    @Test func onlyAlloysOldEnginePackageIsRefused() throws {
        let dir = TempDir()
        let managed = dir.url.appendingPathComponent("Runtimes")
        func engine(_ folder: String, dx12: Bool, dxmt: Bool = true) -> WineRuntime {
            let root = managed.appendingPathComponent("\(folder)/wine")
            var r = WineRuntime(kind: .custom, wineBinary: root.appendingPathComponent("bin/wine"), root: root,
                                version: "11.0", hasD3DMetal: false, hasDXMT: dxmt)
            r.hasDXMTD3D12 = dx12
            return r
        }
        let old = engine("alloy-dxmt-0.80-cx26.3-11", dx12: false)
        let new = engine("alloy-dxmt-dx12-3.0-cx26.3-2", dx12: true)
        let builtHere = engine("dxmt-0-80-local", dx12: false)          // from a DXMT release, no package marker
        let d3dMetalHere = engine("gptk-3", dx12: false, dxmt: false)   // made on this Mac around D3DMetal
        let marked: Set<String> = [old.id, new.id]
        func isOld(_ r: WineRuntime) -> Bool {
            EngineRequirement.isOld(r, managedDirectory: managed) { marked.contains($0.id) ? RuntimeInstaller.Marker(id: "x", version: "", sha256: "", installedAt: Date()) : nil }
        }
        #expect(isOld(old))
        #expect(!isOld(new))
        #expect(!isOld(builtHere))
        #expect(!isOld(d3dMetalHere))
        // An engine outside Alloy's Runtimes folder (CrossOver, a Wine of the person's own) is never refused.
        var elsewhere = old; elsewhere.root = URL(fileURLWithPath: "/Applications/Wine Devel.app/wine")
        #expect(!isOld(elsewhere))
        #expect(EngineRequirement.newEngine(among: [old, builtHere, new], managedDirectory: managed)?.id == new.id)
        #expect(EngineRequirement.newEngine(among: [old, builtHere], managedDirectory: managed) == nil)
    }

    /// The backend builds no command on the old engine: set-up, installers, stores and games all stop there.
    @Test func backendRefusesTheOldEngine() throws {
        let dir = TempDir()
        let managed = dir.url.appendingPathComponent("Runtimes")
        let root = managed.appendingPathComponent("alloy-dxmt-0.80-cx26.3-11/wine")
        dir.write("Runtimes/alloy-dxmt-0.80-cx26.3-11/wine/bin/wine", Data("#!/bin/sh\n".utf8), executable: true)
        let marker = try RuntimeInstaller.encoder.encode(RuntimeInstaller.Marker(id: "dxmt-0.80-cx26.3-11", version: "0.80", sha256: "", installedAt: Date()))
        dir.write("Runtimes/alloy-dxmt-0.80-cx26.3-11/\(RuntimeInstaller.markerName)", marker)
        let old = WineRuntime(kind: .custom, wineBinary: root.appendingPathComponent("bin/wine"), root: root,
                              version: "11.0", hasD3DMetal: false, hasDXMT: true)
        let backend = WineBackend(applicationDirectories: [], installRoots: [], managedRuntimesDirectory: managed,
                                  versionProbe: { _ in "11.0" })
        let prefix = WinePrefix(name: "Steam", path: dir.url.appendingPathComponent("p"), runtimeID: old.id)
        #expect(throws: AlloyError.oldEngine) { try backend.initializePrefixCommand(prefix: prefix, runtime: old) }
        #expect(throws: AlloyError.oldEngine) { try backend.wineToolCommand(["msiexec"], prefix: prefix, runtime: old) }
        // Stopping what runs there still works.
        #expect(backend.stopPrefixCommand(prefix: prefix, runtime: old).arguments == ["-k"])
    }
}
