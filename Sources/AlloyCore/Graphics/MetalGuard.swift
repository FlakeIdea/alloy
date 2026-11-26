import Foundation

/// Alloy's Metal guard (`helpers/metal-guard`, built into `Alloy.app/Contents/Frameworks`), loaded into games that run
/// on D3DMetal.
///
/// Apple's GPU driver crashes when a resource list handed to a concurrent compute encoder has an empty (nil) entry:
/// `-[AGXG16GFamilyComputeContext useResources:count:usage:]` reads a field 0x48 bytes into each entry without checking.
/// Cyberpunk 2077 with ray tracing on D3DMetal (Game Porting Toolkit 3.0, M4, macOS 27.3) crashed there, at the same
/// instruction, about six minutes into every ray-traced run. `GuardCheck` in the helper's folder crashes the driver
/// the same way from a plain Metal program, and every time; with the guard it completes, 200 runs of 200 (Rosetta and
/// native). The guard leaves empty entries out of those lists before the driver reads them and says so in the game's
/// log; a nil entry can't be made resident anyway. Nothing of Apple's is changed on disk. In Cyberpunk 2077 with ray
/// tracing (one run, 2026-11-27) it left out one empty entry two minutes in, and the game ran 10.6 minutes until quit.
///
/// D3DMetal only: it is the graphics path that records into concurrent compute encoders and can't be fixed itself
/// (Apple's, closed). A game's own `ALLOY_METAL_GUARD=0` turns the guard off.
public enum MetalGuard {
    public static let libraryName = "libAlloyMetalGuard.dylib"
    static let insertVariable = "DYLD_INSERT_LIBRARIES"
    public static let switchVariable = "ALLOY_METAL_GUARD"
    /// The line the guard writes to the game's log the first time it leaves an entry out.
    public static let logMarker = "[Alloy] Metal guard: left out"

    /// The copy inside Alloy.app, or nil where there is none (tests, a plain `swift build`).
    public static var bundledLibrary: URL? {
        guard let frameworks = Bundle.main.privateFrameworksURL else { return nil }
        let url = frameworks.appendingPathComponent(libraryName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public static func applies(to backend: GraphicsBackendKind) -> Bool { backend == .d3dMetal }

    /// Adds the library to what dyld loads into the game. dyld splits the variable at colons, so a path with one
    /// (a renamed folder) is left out rather than loading something else.
    static func insert(_ library: URL, into env: inout [String: String]) {
        let path = library.path
        guard path.hasPrefix("/"), !path.contains(":") else { return }
        if let existing = env[insertVariable], !existing.isEmpty {
            if !existing.split(separator: ":").contains(Substring(path)) { env[insertVariable] = existing + ":" + path }
        } else {
            env[insertVariable] = path
        }
    }
}
