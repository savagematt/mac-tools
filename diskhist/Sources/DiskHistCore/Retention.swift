import Foundation

/// Which snapshots to delete, so that history gets sparser as it ages: every day
/// for 30 days, then the last one of each week for a year, then the last one of
/// each month.
public func expired(days: [String], today: String) -> [String] {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    guard let now = date(ofDay: today) else { return [] }
    var seen = Set<String>()
    var result: [String] = []
    for d in days.sorted(by: >) {
        guard let then = date(ofDay: d) else { continue }
        let age = calendar.dateComponents([.day], from: then, to: now).day ?? 0
        if age <= 30 { continue }
        let c = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear, .year, .month], from: then)
        let bucket = age <= 365 ? "w\(c.yearForWeekOfYear!)-\(c.weekOfYear!)" : "m\(c.year!)-\(c.month!)"
        if !seen.insert(bucket).inserted { result.append(d) }
    }
    return result.sorted()
}

/// Midnight UTC on a "yyyy-MM-dd" day, for arithmetic between days.
public func date(ofDay day: String) -> Date? {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "UTC")
    f.dateFormat = "yyyy-MM-dd"
    return f.date(from: day)
}
