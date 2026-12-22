// What has used the mic over time, and when the headphones were in call mode.
// It gets sparser with age: every session for 30 days, then daily totals per
// app for a year, then monthly totals.
import Foundation

/// An app recording without a break. The app "" stands for call mode.
struct Span: Codable, Equatable {
    var app: String
    var start: Date
    var end: Date
    var mics: [String] = []
    var headset = false
}

/// An app's time in one day ("yyyy-MM-dd") or month ("yyyy-MM").
struct Total: Codable, Equatable {
    var period: String
    var app: String
    var seconds: Double = 0
    var headsetSeconds: Double = 0
    var sessions = 0
}

let callModeKey = ""

func dayKey(_ date: Date, _ calendar: Calendar = .current) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
}

/// A span's time, divided at midnights. Its session counts on the first day.
func byDay(_ s: Span, _ calendar: Calendar = .current) -> [Total] {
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
func combined(_ totals: [Total]) -> [Total] {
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

struct History: Codable {
    var spans: [Span] = []
    var days: [Total] = []
    var months: [Total] = []
    /// Every app seen, in the order first seen, so each keeps its colour.
    var apps: [String] = []

    /// The start of each span still going, and when we last looked.
    private var open: [String: Date] = [:]
    private var lastSeen: Date?

    enum CodingKeys: String, CodingKey { case spans, days, months, apps }

    /// Notes what is recording now; call it every `interval` seconds. After a
    /// longer break (sleep, say) everything starts afresh. Returns whether
    /// anything started or stopped.
    @discardableResult
    mutating func record(_ active: [Span], at now: Date, interval: TimeInterval = 2) -> Bool {
        if let last = lastSeen, now.timeIntervalSince(last) > 30 || now < last { open = [:] }
        lastSeen = now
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

    mutating func compact(now: Date, calendar: Calendar = .current) {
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

    /// Totals per day since `first` (a day), from sessions and daily totals.
    func daily(since first: String, calendar: Calendar = .current) -> [Total] {
        combined((days + spans.flatMap { byDay($0, calendar) }).filter { $0.period >= first })
    }

    /// Totals per month since `first` (a month), from everything.
    func monthly(since first: String = "", calendar: Calendar = .current) -> [Total] {
        let recent = (days + spans.flatMap { byDay($0, calendar) }).map { t in
            var m = t
            m.period = String(t.period.prefix(7))
            return m
        }
        return combined((months + recent).filter { $0.period >= first })
    }
}

/// History saved as JSON. A file that can't be read is set aside, not overwritten.
struct HistoryFile {
    let url: URL

    static let standard = HistoryFile(url: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/btmic/history.json"))

    func load() -> History {
        guard let data = try? Data(contentsOf: url) else { return History() }
        if let h = try? JSONDecoder().decode(History.self, from: data) { return h }
        let aside = url.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.moveItem(at: url, to: aside)
        return History()
    }

    func save(_ h: History) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(h).write(to: url, options: .atomic)
        } catch {
            NSLog("btmic: couldn't save history: \(error)")
        }
    }
}
