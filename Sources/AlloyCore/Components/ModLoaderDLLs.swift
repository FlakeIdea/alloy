import Foundation

/// Mod loaders that sit in a game's folder under the name of a Windows file.
///
/// Cyber Engine Tweaks is a `version.dll` beside Cyberpunk2077.exe, RED4ext a `winmm.dll`, BepInEx a `winhttp.dll`,
/// and ASI loaders use `dinput8.dll` or `dsound.dll`. On Windows the game loads the copy in its own folder before the
/// system's. Wine has its own built-in copy of each of these and uses it instead, without a word, so the mods never
/// load ("mods not loading", a Cyberpunk 2077 report on 17 December; checked with a stand-in `version.dll` on engine
/// 3.0.2: ignored without the override, loaded with it, and the built-in one still answers behind it).
///
/// Only these few names, never a graphics file (dxgi, d3d11, d3d12: those are the engine's), and never a genuine
/// Microsoft copy a game shipped by mistake: Wine's own is the better one then.
public enum ModLoaderDLLs {
    public static let names = ["version.dll", "winmm.dll", "winhttp.dll", "dinput8.dll", "dsound.dll"]

    /// The names above that are in `program`'s folder as Windows DLLs for the same kind of program, and aren't Microsoft's.
    public static func found(beside program: URL, machine: PEMachine, fileManager: FileManager = .default) -> [String] {
        let folder = program.deletingLastPathComponent()
        let present = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { name in
            guard let file = present.first(where: { $0.lowercased() == name }) else { return false }
            let url = folder.appendingPathComponent(file)
            guard let info = try? PEInspector.inspect(url), info.machine == machine,
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
            return !isMicrosofts(data)
        }
    }

    /// A Windows file says who made it in its version details, as UTF-16 text.
    static func isMicrosofts(_ data: Data) -> Bool {
        let needle = Data("Microsoft Corporation".utf16.flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8)] })
        return data.range(of: needle) != nil
    }

    /// WINEDLLOVERRIDES entry: the copy in the game's folder first, Wine's own when there is none.
    public static func override(for found: [String]) -> String? {
        found.isEmpty ? nil : found.map { String($0.dropLast(4)) }.joined(separator: ",") + "=n,b"
    }

    public static func note(gameName: String, found: [String]) -> String {
        let list = found.count == 1 ? found[0] : found.dropLast().joined(separator: ", ") + " and " + found[found.count - 1]
        return "\(gameName)'s folder has \(list), \(found.count == 1 ? "a name" : "names") mod loaders use: the game loads \(found.count == 1 ? "it" : "them") from its folder, as it would on Windows, instead of Wine's own."
    }
}
