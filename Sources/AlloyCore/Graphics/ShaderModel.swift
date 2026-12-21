import Foundation

/// The newest HLSL shader model Alloy's engine tells a DirectX 12 game the Mac has (`d3d12.shaderModel`).
///
/// The engine converts Shader Model 6.6 (descriptor-heap indexing, the 6.4–6.6 instructions, unsigned 64-bit buffer
/// atomics), but until 3.0.3 it was only ever told to report 6.0, so games that need 6.6 (Ghost of Tsushima: "Shader
/// Model 6.6 support not detected") refused to start on it while they ran on D3DMetal.
///
/// Reporting 6.6 to every game is not the answer: a game that can use 6.6 then switches to its newer shaders, all of
/// which must be compiled again, and runs them through the converter's newest paths (Hogwarts Legacy, 18 Dec: hitches
/// of up to 0.8 s through a whole session where 6.0 ran smoothly, the only setting changed). So 6.6 goes to the games
/// that ask for it: their program names Shader Model 6.6 (the message they show without it), or the person chose it.
public enum ShaderModel {
    public static let configKey = "d3d12.shaderModel"
    /// The newest model the engine reports, from 3.0.3: only to games that need it (Microsoft Flight Simulator 2024:
    /// "Shader Model 6.7 is not supported by this device", GitHub issue 5). Its optional parts (advanced texture
    /// operations, writable multisampled textures) are reported as not there, so a 6.7 shader adds only QuadAny and
    /// QuadAll, which the engine converts.
    public static let highest = "6.7"
    public static let newest = "6.6"
    public static let older = "6.0"

    public enum Setting: String, Codable, Sendable, CaseIterable {
        /// 6.7 or 6.6 when the game's program asks for it, 6.0 otherwise.
        case automatic
        case highest = "6.7"
        case newest = "6.6"
        case older = "6.0"

        public var title: String {
            switch self {
            case .automatic: return "Automatic"
            case .highest: return "6.7"
            case .newest: return "6.6"
            case .older: return "6.0"
            }
        }
    }

    /// What the game is told, and whether that came from its program asking for it.
    public static func reported(_ setting: Setting, program: URL) -> (value: String, programAsks: Bool) {
        switch setting {
        case .highest: return (highest, false)
        case .newest: return (newest, false)
        case .older: return (older, false)
        case .automatic:
            if let asked = modelProgramAsksFor(program) { return (asked, true) }
            return (older, false)
        }
    }

    /// The text a game shows when the Mac lacks the shader model it needs, as single-byte and UTF-16 text, with the
    /// model it is then told.
    static let needles: [(bytes: [UInt8], model: String)] = {
        // "shader model too low": Age of Mythology: Retold ("Missing Feature: Shader model too low (Shader_Model_60)").
        // 6.5: games that need it are told 6.6, the next model up (the answer is never above what they ask about).
        let newestPhrases = ["shader model 6.6", "shader model 6,6", "shadermodel 6.6", "shader model 6_6", "shader_model_6_6",
                             "shader model 6.5", "shader model 6,5", "shader_model_6_5", "shader model too low"]
        let highestPhrases = ["shader model 6.7", "shader model 6,7", "shadermodel 6.7", "shader model 6_7", "shader_model_6_7"]
        let phrases = newestPhrases.map { ($0, newest) } + highestPhrases.map { ($0, highest) }
        return phrases.map { (Array($0.0.utf8), $0.1) } + phrases.map { (Array($0.0.utf8).flatMap { [$0, 0] }, $0.1) }
    }()

    private static let lock = NSLock()
    nonisolated(unsafe) private static var scanned: [String: String] = [:]

    /// Games known to need 6.6 whose program may build the message at run time (Final Fantasy VII Rebirth: "this
    /// video card does not support Shader Model 6,6").
    static let knownToNeedNewest: Set<String> = ["ff7rebirth_.exe", "ff7rebirth.exe", "ghostoftsushima.exe",
                                                 "aomrt_s.exe", "aomrt.exe"]
    /// Games known to need 6.7 (Microsoft Flight Simulator 2024 builds its message with the numbers).
    static let knownToNeedHighest: Set<String> = ["flightsimulator2024.exe"]

    /// The shader model the game's program asks for, if it asks: 6.7 when it names 6.7, else 6.6. Reads the program
    /// once per size and date (a 400 MB program takes about a second).
    public static func modelProgramAsksFor(_ program: URL, fileManager: FileManager = .default) -> String? {
        let name = program.lastPathComponent.lowercased()
        if knownToNeedHighest.contains(name) { return highest }
        if knownToNeedNewest.contains(name) { return newest }
        let attributes = try? fileManager.attributesOfItem(atPath: program.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        let date = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(program.path)|\(size)|\(date)"
        lock.lock(); let known = scanned[key]; lock.unlock()
        if let known { return known.isEmpty ? nil : known }
        let found = BinaryScan.indexes(of: needles.map(\.bytes), in: program, maxBytes: 768 * 1024 * 1024)
        let models = Set(found.map { needles[$0].model })
        let asked = models.contains(highest) ? highest : models.contains(newest) ? newest : ""
        lock.lock(); scanned[key] = asked; lock.unlock()
        return asked.isEmpty ? nil : asked
    }

    /// True when the game's program asks for 6.6 or newer.
    public static func programAsksForNewest(_ program: URL, fileManager: FileManager = .default) -> Bool {
        modelProgramAsksFor(program, fileManager: fileManager) != nil
    }

    /// Said when Automatic gave the game a newer model because its program asked for it.
    public static func note(for model: String) -> String {
        "The game's program asks for Shader Model \(model), so it is told the Mac has \(model)."
    }

    public static let note = note(for: newest)

    public static let help = "What DirectX 12 games on Alloy's engine are told about shader support. Automatic gives Shader Model 6.7 to games that need it (such as Microsoft Flight Simulator 2024), 6.6 to games that ask for it (such as Ghost of Tsushima) and 6.0 to the rest, which keeps their shaders as they are. Choose 6.7 or 6.6 if a game says it needs that shader model, or 6.0 if its picture breaks with a newer one."
}
