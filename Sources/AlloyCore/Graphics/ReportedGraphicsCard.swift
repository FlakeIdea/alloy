import Foundation

/// The graphics card Alloy's engine tells a game the Mac has (`dxgi.customVendorId` and its companions).
///
/// The engine used to say "Apple" (vendor 106B) to every game. Many Windows games only know AMD, NVIDIA and Intel:
/// with another vendor they stop at start, refuse the card as unsupported, or skip whole feature sets. Asked the same
/// questions by a test program (Tests/engine/capsdump.cpp, 20 Dec), D3DMetal answers "AMD" (1002:66AF) to every
/// program except a short list it answers "Apple" to, and one it answers "NVIDIA" to. Alloy's engine now answers
/// the same way, so a game sees the same card on both.
public enum ReportedGraphicsCard {
    public enum Setting: String, Codable, Sendable, CaseIterable {
        /// AMD, except for the games known to want Apple or NVIDIA, and NVIDIA while DLSS is on.
        case automatic
        case apple
        case amd

        public var title: String {
            switch self {
            case .automatic: return "Automatic"
            case .apple: return "Apple (the Mac's own)"
            case .amd: return "AMD Radeon"
            }
        }
    }

    public enum Identity: Equatable, Sendable { case apple, amd, nvidia }

    /// Programs told the card is Apple's: with AMD they load AMD's own libraries or take paths made for Radeon
    /// drivers (Frostbite games, Naughty Dog's ports, Deathloop).
    static let wantApple: Set<String> = [
        "bf1.exe", "bfv.exe", "starwarsbattlefrontii.exe", "masseffectandromeda.exe", "deathloop.exe",
        "tlou-i.exe", "tlou-i-l.exe", "tlou-ii.exe", "tlou-ii-l.exe", "tll.exe", "tll-l.exe", "u4.exe", "u4-l.exe",
    ]
    static let wantNVIDIA: Set<String> = ["spaceengineers2.exe"]

    /// What the game is told. `nvidiaMode`: DLSS is on for this run, and the engine then names an NVIDIA card itself.
    public static func identity(_ setting: Setting, program: URL, nvidiaMode: Bool) -> Identity {
        if nvidiaMode { return .nvidia }
        switch setting {
        case .apple: return .apple
        case .amd: return .amd
        case .automatic:
            let name = program.lastPathComponent.lowercased()
            if wantApple.contains(name) { return .apple }
            if wantNVIDIA.contains(name) { return .nvidia }
            return .amd
        }
    }

    /// The engine settings for it; none for Apple (the engine's own answer) and for DLSS runs (the engine's NVIDIA mode).
    public static func engineConfig(_ setting: Setting, program: URL, nvidiaMode: Bool) -> [String] {
        if nvidiaMode { return [] }
        switch identity(setting, program: program, nvidiaMode: false) {
        case .apple: return []
        // 66AF is the Radeon VII, the card D3DMetal names.
        case .amd: return ["dxgi.customVendorId=1002", "dxgi.customDeviceId=66AF", "dxgi.customDeviceDesc=\"AMD Radeon VII\""]
        case .nvidia: return ["dxgi.customVendorId=10DE", "dxgi.customDeviceId=2684", "dxgi.customDeviceDesc=\"NVIDIA GeForce RTX 4090\""]
        }
    }

    public static let help = "Which graphics card games on Alloy's engine are told the Mac has. Automatic says AMD Radeon, which most Windows games expect (Apple's D3DMetal does the same), NVIDIA while DLSS is on, and Apple for the few games that work better with it. If a game stops at start or says the graphics card isn't supported, try the other choice."
}
