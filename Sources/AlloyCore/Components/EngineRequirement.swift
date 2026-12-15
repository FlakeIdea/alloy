import Foundation

/// Alloy 3.0 runs Windows programs only on its own engine, Alloy Game Engine DirectX 1–12. The engine Alloy 2.1.4 and
/// older installed (DXMT 0.80, packages dxmt-0.80-cx26.3-1 to -11) isn't used any more: an environment on it moves to
/// the new engine when one is installed, and until then nothing starts in it.
///
/// "Old engine" means exactly: an engine from one of Alloy's packages (inside Alloy's Runtimes folder, with the
/// package marker the installer writes) that has DXMT but whose `d3d12.dll` isn't DXMT's own Direct3D 12. Engines made
/// on this Mac (around D3DMetal, or from a DXMT release the person downloaded) and engines found elsewhere (CrossOver,
/// a Wine of the person's own) are not affected.
public enum EngineRequirement {
    public static func isOld(_ runtime: WineRuntime, managedDirectory: URL?,
                             marker: (WineRuntime) -> RuntimeInstaller.Marker? = { EngineUpdate.marker(of: $0) }) -> Bool {
        guard runtime.hasDXMT, !runtime.hasDXMTD3D12, let managed = managedDirectory,
              runtime.root.standardizedFileURL.path.hasPrefix(managed.standardizedFileURL.path + "/") else { return false }
        return marker(runtime) != nil
    }

    /// Alloy's new engine among `runtimes`, if one is installed: the first (Alloy lists its packaged engines newest first).
    public static func newEngine(among runtimes: [WineRuntime], managedDirectory: URL?) -> WineRuntime? {
        guard let managed = managedDirectory?.standardizedFileURL.path else { return nil }
        return runtimes.first { $0.hasDXMTD3D12 && $0.root.standardizedFileURL.path.hasPrefix(managed + "/") }
    }
}
