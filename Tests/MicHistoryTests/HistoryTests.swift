import Foundation
import Testing
@testable import MicHistory

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()
private func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12, _ m: Int = 0, _ s: Int = 0) -> Date {
    cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: m, second: s))!
}
private let zoom = Span(app: "zoom", start: .distantPast, end: .distantPast, mics: ["AirPods"], headset: true)

@Test func sessionsStartStopAndSurviveSleep() {
    var h = History()
    let t = at(2026, 1, 1)
    let started = h.record([zoom], at: t)
    let carriedOn = h.record([zoom], at: t + 2)
    let stopped = h.record([], at: t + 4)
    #expect(started, "starting is a change")
    #expect(!carriedOn, "carrying on isn't")
    #expect(stopped, "stopping is a change")
    h.record([zoom], at: t + 6)
    #expect(h.spans.count == 2, "a gap starts a new session")
    #expect(h.spans[0].end.timeIntervalSince(h.spans[0].start) == 4, "length of the first")
    h.record([zoom], at: t + 3600)
    #expect(h.spans.count == 3 && h.spans[1].end == t + 8, "sleep doesn't stretch a session")
    #expect(h.apps == ["zoom"], "apps are listed once")
}

@Test func logListsAppsNewestFirstWithoutCallMode() {
    var h = History()
    let t = at(2026, 1, 1)
    h.record([], at: t)
    h.record([zoom, Span(app: callModeKey, start: t, end: t)], at: t + 2)
    h.record([], at: t + 4)
    h.record([Span(app: "Discord", start: t, end: t)], at: t + 6)
    #expect(h.accesses.map(\.app) == ["Discord", "zoom"])
    #expect(h.since == t)
}

@Test func timeSplitsAtMidnight() {
    let parts = byDay(Span(app: "a", start: at(2026, 1, 1, 23, 59), end: at(2026, 1, 2, 0, 2)), cal)
    #expect(parts.map(\.period) == ["2026-01-01", "2026-01-02"], "split at midnight")
    #expect(parts.map(\.seconds) == [60, 120], "seconds each side")
    #expect(parts.map(\.sessions) == [1, 0], "counted once")
}

@Test func oldHistoryThinsWithoutLosingTime() {
    var h = History()
    func add(_ d: Date) { h.spans.append(Span(app: "a", start: d, end: d + 60, headset: true)) }
    add(at(2024, 3, 5))
    add(at(2024, 3, 6))
    add(at(2026, 4, 1))
    add(at(2026, 4, 1, 13))
    add(at(2026, 6, 29))
    let before = h.monthly(calendar: cal)
    h.compact(now: at(2026, 6, 30), calendar: cal)
    #expect(h.spans.count == 1, "recent sessions stay")
    #expect(h.days == [Total(period: "2026-04-01", app: "a", seconds: 120, headsetSeconds: 120, sessions: 2)], "then days")
    #expect(h.months == [Total(period: "2024-03", app: "a", seconds: 120, headsetSeconds: 120, sessions: 2)], "then months")
    #expect(h.monthly(calendar: cal) == before, "nothing is lost")
    h.compact(now: at(2026, 6, 30), calendar: cal)
    #expect(h.monthly(calendar: cal) == before, "compacting again changes nothing")
}

@Test func historyFileRoundTripsAndKeepsJunk() {
    let file = HistoryFile(url: URL(fileURLWithPath: NSTemporaryDirectory() + "btmic-\(UUID().uuidString)/history.json"))
    var h = History()
    h.record([zoom], at: at(2026, 1, 1))
    file.save(h)
    #expect(file.load().spans == h.spans, "round trip")
    try! Data("junk".utf8).write(to: file.url)
    #expect(file.load().spans.isEmpty, "junk loads as empty")
    let left = try! FileManager.default.contentsOfDirectory(atPath: file.url.deletingLastPathComponent().path)
    #expect(left.count == 1 && left[0].contains("unreadable"), "junk is kept aside")
    try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent())
}

@Test func readsHistoryFromBeforePathsWereKept() throws {
    let old = #"{"spans":[],"days":[],"months":[],"apps":["Zoom"]}"#
    var h = try JSONDecoder().decode(History.self, from: Data(old.utf8))
    #expect(h.apps == ["Zoom"])
    #expect(h.paths == nil)
    h.paths = ["Zoom": "/Applications/zoom.us.app/Contents/MacOS/zoom.us"]
    #expect(try JSONDecoder().decode(History.self, from: JSONEncoder().encode(h)).paths == h.paths)
}
