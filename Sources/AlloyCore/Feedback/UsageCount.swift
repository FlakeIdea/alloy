import Foundation

/// How Flake counts how many Macs use Alloy without knowing which Macs they are.
///
/// Once a day, when Alloy opens, it sends four yes/no answers and its version: is this its first count today, this
/// week, this month, ever. The server only adds them to totals for the day it arrived (`server/feedback`), so
/// "first this week" summed over a week is how many Macs used Alloy that week. Nothing identifies the Mac or the
/// person: no id, no name, no hardware, and the server doesn't store addresses. The dates Alloy remembers stay on the
/// Mac. Settings › Include my Mac turns it off (`AppSettings.countActiveUse`).
public enum UsageCount {
    /// What Alloy remembers about its own counting, on this Mac only.
    public struct Memory: Codable, Equatable, Sendable {
        public var day: String?
        public var week: String?
        public var month: String?
        public init(day: String? = nil, week: String? = nil, month: String? = nil) {
            self.day = day
            self.week = week
            self.month = month
        }
    }

    /// What is sent, all of it.
    public struct Ping: Codable, Equatable, Sendable {
        public var firstToday: Bool
        public var firstThisWeek: Bool
        public var firstThisMonth: Bool
        public var firstEver: Bool
        public var version: String
    }

    /// Days, weeks and months in UTC, as the server counts them.
    static var calendar: Calendar {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    static func keys(for date: Date) -> (day: String, week: String, month: String) {
        let c = calendar
        let d = c.dateComponents([.year, .month, .day], from: date)
        let w = c.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return (String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!),
                String(format: "%04d-W%02d", w.yearForWeekOfYear!, w.weekOfYear!),
                String(format: "%04d-%02d", d.year!, d.month!))
    }

    /// The ping due now, or nil when this Mac was already counted today.
    public static func due(now: Date = Date(), memory: Memory, version: String) -> Ping? {
        let k = keys(for: now)
        guard memory.day != k.day else { return nil }
        return Ping(firstToday: true, firstThisWeek: memory.week != k.week, firstThisMonth: memory.month != k.month,
                    firstEver: memory.day == nil, version: String(version.prefix(20)))
    }

    /// Remembers that today was counted (after the server took it).
    public static func record(now: Date = Date(), into memory: inout Memory) {
        let k = keys(for: now)
        memory = Memory(day: k.day, week: k.week, month: k.month)
    }

    /// `…/api/feedback` → `…/api/feedback/usage`.
    public static func endpoint(from feedback: URL?) -> URL? {
        feedback?.appendingPathComponent("usage")
    }

    public static func send(_ ping: Ping, to endpoint: URL, session: URLSession = AlloyHTTP.session) async -> Bool {
        var request = URLRequest(url: endpoint, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(ping)
        guard let (_, response) = try? await session.data(for: request) else { return false }
        return (200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
