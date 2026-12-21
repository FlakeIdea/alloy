import Foundation

/// What two open datasets say about a game before it is ever started: which anti-cheat it has and whether that
/// anti-cheat lets it run through Wine (AreWeAntiCheatYet), and how it runs for players on Linux with Proton, which
/// shares Wine with Alloy (ProtonDB). The table ships inside the app (`Resources/compat/compat.json`, built by
/// `scripts/build-compat-data.py`); nothing is looked up over the network, so no one learns which games a person has.
///
/// Both describe Linux, so both are shown as hints. Anti-cheat gets a Mac reading (`AntiCheatVerdict.onAMac`):
/// Easy Anti-Cheat and BattlEye work on Linux through a Proton component that has no macOS version.
public struct CompatDatabase: Sendable {
    public struct AntiCheatEntry: Equatable, Sendable {
        public enum Status: String, Sendable { case supported = "Supported", running = "Running", broken = "Broken", denied = "Denied", planned = "Planned" }
        public let name: String
        public let steamID: UInt32?
        public let status: Status
        public let antiCheats: [String]
    }

    /// Player reports of the last two years.
    public struct ProtonReports: Equatable, Sendable {
        public let reports: Int
        public let working: Int
        public init(reports: Int, working: Int) { self.reports = reports; self.working = working }
        public var share: Double { reports > 0 ? Double(working) / Double(reports) : 0 }
    }

    public enum AntiCheatVerdict: Equatable, Sendable {
        /// The anti-cheat lets the game run through Wine, on a Mac too.
        case works
        /// It works on Linux only: the anti-cheat needs Proton's own component, which macOS doesn't have.
        case linuxOnly
        /// The anti-cheat refuses Wine everywhere.
        case refused
        /// The developer has said support is coming.
        case planned
    }

    public struct Hint: Equatable, Sendable {
        public let antiCheat: AntiCheatEntry?
        /// Reports from Linux players (ProtonDB). Not shown on game pages: they don't describe a Mac.
        public let proton: ProtonReports?
        /// Reports from Mac players. The table has none yet; the page shows this only when it is there.
        public let mac: ProtonReports?
        public var isEmpty: Bool { antiCheat == nil && proton == nil && mac == nil }
        public init(antiCheat: AntiCheatEntry? = nil, proton: ProtonReports? = nil, mac: ProtonReports? = nil) {
            self.antiCheat = antiCheat; self.proton = proton; self.mac = mac
        }
    }

    public let protonThrough: String
    let proton: [UInt32: ProtonReports]
    var mac: [UInt32: ProtonReports] = [:]
    let bySteamID: [UInt32: AntiCheatEntry]
    let byName: [String: AntiCheatEntry]
    let protonByName: [String: UInt32]

    public static let empty = CompatDatabase(protonThrough: "", proton: [:], entries: [])

    /// The table inside the app; empty when the app was built without it.
    public static let bundled: CompatDatabase = {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("compat/compat.json"),
              let data = try? Data(contentsOf: url) else { return .empty }
        return CompatDatabase(json: data) ?? .empty
    }()

    init(protonThrough: String, proton: [UInt32: ProtonReports], entries: [AntiCheatEntry], titles: [UInt32: String] = [:]) {
        self.protonThrough = protonThrough
        self.proton = proton
        var ids: [UInt32: AntiCheatEntry] = [:], names: [String: AntiCheatEntry] = [:]
        for entry in entries {
            if let id = entry.steamID, ids[id] == nil { ids[id] = entry }
            let key = Self.nameKey(entry.name)
            if !key.isEmpty, names[key] == nil { names[key] = entry }
        }
        bySteamID = ids
        byName = names
        // A game not added from Steam is found by its title; of two games with one title, the one with more reports.
        var byTitle: [String: UInt32] = [:]
        for (id, title) in titles {
            let key = Self.nameKey(title)
            guard key.count >= 6 else { continue }
            if let other = byTitle[key], (proton[other]?.reports ?? 0) >= (proton[id]?.reports ?? 0) { continue }
            byTitle[key] = id
        }
        protonByName = byTitle
    }

    public init?(json: Data) {
        struct File: Decodable {
            struct Entry: Decodable { let n: String; let st: String; let ac: [String]; let s: UInt32? }
            let protonThrough: String?
            enum Cell: Decodable {
                case number(Int), text(String)
                init(from decoder: Decoder) throws {
                    let c = try decoder.singleValueContainer()
                    if let n = try? c.decode(Int.self) { self = .number(n) } else { self = .text(try c.decode(String.self)) }
                }
            }
            let proton: [String: [Cell]]?
            let mac: [String: [Int]]?
            let anticheat: [Entry]
        }
        guard let file = try? JSONDecoder().decode(File.self, from: json) else { return nil }
        var proton: [UInt32: ProtonReports] = [:], titles: [UInt32: String] = [:]
        for (key, counts) in file.proton ?? [:] {
            guard let id = UInt32(key), counts.count >= 2, case .number(let all) = counts[0], case .number(let working) = counts[1],
                  all > 0, working >= 0, working <= all else { continue }
            proton[id] = ProtonReports(reports: all, working: working)
            if counts.count > 2, case .text(let title) = counts[2] { titles[id] = title }
        }
        let entries = file.anticheat.compactMap { e in
            AntiCheatEntry.Status(rawValue: e.st).map { AntiCheatEntry(name: e.n, steamID: e.s, status: $0, antiCheats: e.ac) }
        }
        self.init(protonThrough: file.protonThrough ?? "", proton: proton, entries: entries, titles: titles)
        for (key, counts) in file.mac ?? [:] {
            guard let id = UInt32(key), counts.count == 2, counts[0] > 0, counts[1] >= 0, counts[1] <= counts[0] else { continue }
            mac[id] = ProtonReports(reports: counts[0], working: counts[1])
        }
    }

    /// A name as both lists can be compared by: lower case, letters and digits only, without trademark signs and
    /// edition words ("ELDEN RING™ Deluxe Edition" and "Elden Ring" are one game).
    static func nameKey(_ name: String) -> String {
        var words = name.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let extras: Set<String> = ["edition", "deluxe", "definitive", "complete", "goty", "remastered", "ultimate", "gold",
                                   "standard", "digital", "enhanced", "anniversary", "the", "tm", "r"]
        // Only trailing edition words go: "Gold Rush" keeps its name.
        while let last = words.last, words.count > 1, extras.contains(last) || last == "of" || last == "year" || last == "game" {
            words.removeLast()
        }
        if words.first == "the", words.count > 1 { words.removeFirst() }
        return words.joined()
    }

    /// By Steam's id when there is one (exact), else by name.
    public func hint(steamID: UInt32?, name: String) -> Hint {
        var entry = steamID.flatMap { bySteamID[$0] }
        if entry == nil {
            let key = Self.nameKey(name)
            // Short names are too easy to mistake for another game's ("Rust", "Ark").
            if key.count >= 6, let named = byName[key], steamID == nil || named.steamID == nil { entry = named }
        }
        let proton = steamID.flatMap { self.proton[$0] } ?? entry?.steamID.flatMap { self.proton[$0] }
            ?? (steamID == nil ? protonByName[Self.nameKey(name)].flatMap { self.proton[$0] } : nil)
        return Hint(antiCheat: entry, proton: proton, mac: steamID.flatMap { self.mac[$0] })
    }

    /// Anti-cheat that works on Linux only through Proton's own Easy Anti-Cheat and BattlEye components.
    static let needsProtonComponent: Set<String> = ["easy anti-cheat", "battleye"]

    public static func onAMac(_ entry: AntiCheatEntry) -> AntiCheatVerdict {
        switch entry.status {
        case .denied, .broken: return .refused
        case .planned: return .planned
        case .supported, .running:
            return entry.antiCheats.contains { needsProtonComponent.contains($0.lowercased()) } ? .linuxOnly : .works
        }
    }

    /// One headline and one explanation, in plain words, for the game's page.
    public static func antiCheatText(_ entry: AntiCheatEntry) -> (title: String, detail: String) {
        let list = entry.antiCheats.isEmpty ? "anti-cheat" : entry.antiCheats.joined(separator: " and ")
        let credit = "Source: AreWeAntiCheatYet."
        switch onAMac(entry) {
        case .refused:
            return ("Online play won’t work: \(list)",
                    "\(list) doesn’t let this game run through Wine, on a Mac or on Linux. Offline and single-player modes, where the game has them, often still work. Alloy does not get around anti-cheat. \(credit)")
        case .linuxOnly:
            return ("Online play won’t work on a Mac: \(list)",
                    "The game’s developer allows \(list) through Wine, but only on Linux: it needs a part of Valve’s Proton that has no Mac version. Modes that start without anti-cheat can still work. Alloy does not get around anti-cheat. \(credit)")
        case .planned:
            return ("Anti-cheat support is planned: \(list)",
                    "The developer has said \(list) will allow Wine, but it doesn’t yet. Online play is likely to be refused for now. \(credit)")
        case .works:
            return ("Anti-cheat allows Wine: \(list)",
                    "\(list) is reported to let this game run through Wine. That report comes from Linux; it hasn’t been tried on a Mac by Alloy. \(credit)")
        }
    }

    /// "On Macs with Alloy, 9 of 12 players said it ran well." Nil below five reports: too few to say.
    public static func macText(_ mac: ProtonReports) -> String? {
        guard mac.reports >= 5 else { return nil }
        return "\(mac.working) of \(mac.reports) Mac players who answered in Alloy said this game ran well."
    }

    /// "On Linux with Proton, 92% of 816 recent player reports say it runs." Nil below ten reports: too few to say.
    public static func protonText(_ proton: ProtonReports) -> String? {
        guard proton.reports >= 10 else { return nil }
        let percent = Int((proton.share * 100).rounded())
        return "On Linux with Proton, which shares Wine with Alloy, \(percent)% of \(proton.reports) player reports from the last two years say this game runs. A Mac can differ. Source: ProtonDB."
    }
}
