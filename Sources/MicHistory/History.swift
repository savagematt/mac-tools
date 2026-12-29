// What has used the mic over time, and when the headphones were in call mode.
// It gets sparser with age: every session for 30 days, then daily totals per
// app for a year, then monthly totals.
import Foundation

/// An app recording without a break. The app "" stands for call mode.
public struct Span: Codable, Equatable, Sendable {
    public var app: String
    public var start: Date
    public var end: Date
    public var mics: [String] = []
    public var headset = false

    public init(app: String, start: Date, end: Date, mics: [String] = [], headset: Bool = false) {
        self.app = app
        self.start = start
        self.end = end
        self.mics = mics
        self.headset = headset
    }
}

/// An app's time in one day ("yyyy-MM-dd") or month ("yyyy-MM").
public struct Total: Codable, Equatable, Sendable {
    public var period: String
    public var app: String
    public var seconds: Double = 0
    public var headsetSeconds: Double = 0
    public var sessions = 0

    public init(period: String, app: String, seconds: Double = 0, headsetSeconds: Double = 0, sessions: Int = 0) {
        self.period = period
        self.app = app
        self.seconds = seconds
        self.headsetSeconds = headsetSeconds
        self.sessions = sessions
    }
}

public let callModeKey = ""

public func dayKey(_ date: Date, _ calendar: Calendar = .current) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
}

/// A span's time, divided at midnights. Its session counts on the first day.
public func byDay(_ s: Span, _ calendar: Calendar = .current) -> [Total] {
    var out: [Total] = [], from = s.start
    repeat {
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: from))!
        let seconds = max(0, min(s.end, midnight).timeIntervalSince(from))
        out.append(Total(period: dayKey(from, calendar), app: s.app, seconds: seconds,
                         headsetSeconds: s.headset ? seconds : 0, sessions: out.isEmpty ? 1 : 0))
        from = midnight
    } while from < s.end
    return out
}

/// Adds together the totals for the same period and app.
public func combined(_ totals: [Total]) -> [Total] {
    var byKey: [String: Total] = [:]
    for t in totals {
        let key = t.period + "\n" + t.app
        var sum = byKey[key] ?? Total(period: t.period, app: t.app)
        sum.seconds += t.seconds
        sum.headsetSeconds += t.headsetSeconds
        sum.sessions += t.sessions
        byKey[key] = sum
    }
    return byKey.values.sorted { ($0.period, $0.app) < ($1.period, $1.app) }
}

public struct History: Codable, Sendable {
    public var spans: [Span] = []
    public var days: [Total] = []
    public var months: [Total] = []
    /// Every app seen, in the order first seen, so each keeps its colour.
    public var apps: [String] = []
    /// The program last seen recording under each name. Optional, as older files lack it.
    public var paths: [String: String]?
    /// When recording first began.
    public var since: Date?

    /// The start of each span still going, and when we last looked.
    private var open: [String: Date] = [:]
    private var lastSeen: Date?

    enum CodingKeys: String, CodingKey { case spans, days, months, apps, paths, since }

    public init() {}

    /// Notes what is recording now; call it every `interval` seconds. After a
    /// longer break (sleep, say) everything starts afresh. Returns whether
    /// anything started or stopped.
    @discardableResult
    public mutating func record(_ active: [Span], at now: Date, interval: TimeInterval = 2) -> Bool {
        if let last = lastSeen, now.timeIntervalSince(last) > 30 || now < last { open = [:] }
        lastSeen = now
        if since == nil { since = now }
        let before = Set(open.keys)
        var still: [String: Date] = [:]
        for a in active {
            let end = now.addingTimeInterval(interval)
            if let start = open[a.app], let i = spans.lastIndex(where: { $0.app == a.app && $0.start == start }) {
                spans[i].end = end
                spans[i].headset = spans[i].headset || a.headset
                for m in a.mics where !spans[i].mics.contains(m) { spans[i].mics.append(m) }
                still[a.app] = start
            } else {
                spans.append(Span(app: a.app, start: now, end: end, mics: a.mics, headset: a.headset))
                still[a.app] = now
                if a.app != callModeKey && !apps.contains(a.app) { apps.append(a.app) }
            }
        }
        open = still
        return before != Set(still.keys)
    }

    public mutating func compact(now: Date, calendar: Calendar = .current) {
        let detail = calendar.date(byAdding: .day, value: -30, to: now)!
        let old = spans.filter { $0.end < detail }
        if !old.isEmpty {
            spans.removeAll { $0.end < detail }
            days = combined(days + old.flatMap { byDay($0, calendar) })
        }
        let year = dayKey(calendar.date(byAdding: .day, value: -365, to: now)!, calendar)
        let older = days.filter { $0.period < year }
        if !older.isEmpty {
            days.removeAll { $0.period < year }
            months = combined(months + older.map { t in
                var m = t
                m.period = String(t.period.prefix(7))
                return m
            })
        }
    }

    /// Each time an app used the mic, newest first, for as long as sessions are kept.
    public var accesses: [Span] {
        spans.filter { $0.app != callModeKey }.sorted { $0.start > $1.start }
    }

    /// Totals per day since `first` (a day), from sessions and daily totals.
    public func daily(since first: String, calendar: Calendar = .current) -> [Total] {
        combined((days + spans.flatMap { byDay($0, calendar) }).filter { $0.period >= first })
    }

    /// Totals per month since `first` (a month), from everything.
    public func monthly(since first: String = "", calendar: Calendar = .current) -> [Total] {
        let recent = (days + spans.flatMap { byDay($0, calendar) }).map { t in
            var m = t
            m.period = String(t.period.prefix(7))
            return m
        }
        return combined((months + recent).filter { $0.period >= first })
    }
}

/// History saved as JSON. A file that can't be read is set aside, not overwritten.
public struct HistoryFile: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public static let standard = HistoryFile(url: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/btmic/history.json"))

    public func load() -> History {
        guard let data = try? Data(contentsOf: url) else { return History() }
        if let h = try? JSONDecoder().decode(History.self, from: data) { return h }
        let aside = url.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.moveItem(at: url, to: aside)
        return History()
    }

    public func save(_ h: History) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(h).write(to: url, options: .atomic)
        } catch {
            NSLog("MacTools: couldn't save history: \(error)")
        }
    }
}
