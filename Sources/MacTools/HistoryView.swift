// Mic history: a timeline of the last day, or time per app
// by day or month.
import Charts
import MicHistory
import SwiftUI

/// Colour-blind safe in this order. Apps past the seventh share grey.
private let appColors = [
    Theme.adaptive(0x257de0, 0x338ced), Theme.adaptive(0xf47230, 0xe76624), Theme.adaptive(0x00b894, 0x00a888),
    Theme.adaptive(0xf2a600, 0xd28e05), Theme.adaptive(0xee7fac, 0xe24d8b), Theme.adaptive(0x008a17, 0x0aac23),
    Theme.adaptive(0x6a4ce2, 0x9887ef),
]
private let otherColor = Theme.adaptive(0x8a8a8a, 0x8a8a8a)
private let callColor = Theme.adaptive(0xdc3c3d, 0xeb6263)

func duration(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    if s < 60 { return "\(s) s" }
    if s < 3600 { return "\(s / 60) min" }
    return "\(s / 3600) h \(s % 3600 / 60) min"
}

enum HistoryRange: String, CaseIterable, Identifiable {
    case log = "Log", day = "24 hours", week = "Week", month = "Month", year = "Year", all = "All"
    var id: Self { self }
}

struct HistoryView: View {
    let history: History
    /// The apps recording now.
    var live: Set<String> = []
    @State var range = HistoryRange.log

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Range", selection: $range) {
                ForEach(HistoryRange.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            if range == .log {
                LogView(history: history, live: live)
            } else if range == .day {
                DayView(history: history)
            } else {
                PeriodView(history: history, range: range)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    static func color(_ app: String, _ history: History) -> Color {
        guard let i = history.apps.firstIndex(of: app), i < appColors.count else { return otherColor }
        return appColors[i]
    }
}

private struct Swatch: View {
    let color: Color
    var body: some View { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10) }
}

private struct Empty: View {
    var body: some View {
        Text("Nothing recorded in this time.\nHistory is collected while MacTools is running.")
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private extension Span {
    var rowID: String { "\(start.timeIntervalSinceReferenceDate) \(app)" }
}

/// Which app used the mic and when, a section per day.
private struct LogView: View {
    let history: History
    let live: Set<String>

    var body: some View {
        let entries = history.accesses
        let days = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.start) }
        // The newest entry of each app still recording.
        let ongoing = live.compactMap { app in entries.first { $0.app == app } }

        if entries.isEmpty {
            Text("No app has used the mic" + (history.since.map {
                " since MacTools started watching, on \($0.formatted(.dateTime.day().month().hour().minute()))."
            } ?? " yet."))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(days.keys.sorted(by: >), id: \.self) { day in
                    Section(day.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
                        // Rows need ids that are unique across sections.
                        ForEach(days[day]!, id: \.rowID) { s in
                            row(s, ongoing: ongoing.contains(s))
                        }
                    }
                }
            }
            .listStyle(.inset)
            Text("Sessions are listed for 30 days; after that only totals are kept.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ s: Span, ongoing: Bool) -> some View {
        let time = Date.FormatStyle.dateTime.hour().minute().second()
        return HStack(spacing: 10) {
            Text(s.start.formatted(time) + " – " + (ongoing ? "now" : s.end.formatted(time)))
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 180, alignment: .leading)
            Swatch(color: HistoryView.color(s.app, history))
            Text(s.app)
            AppInfoButton(app: s.app, path: history.paths?[s.app])
            Text(s.mics.isEmpty ? "no mic reported" : s.mics.joined(separator: ", ")).foregroundStyle(.secondary).lineLimit(1)
            if s.headset {
                Label("headphone mic", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
            Spacer()
            Text(ongoing ? "recording" : duration(s.end.timeIntervalSince(s.start))).monospacedDigit()
        }
    }
}

/// The last 24 hours: a row per app, and one for call mode.
private struct DayView: View {
    let history: History

    var body: some View {
        let now = Date(), from = now.addingTimeInterval(-86400)
        let spans = history.spans.filter { $0.end > from }
        let used = history.apps.filter { app in spans.contains { $0.app == app } }
        let rows = (spans.contains { $0.app == callModeKey } ? ["Call mode"] : []) + used

        let newest = spans.sorted { $0.start > $1.start }

        HStack(spacing: 36) {
            Stat(label: "Mic in use", value: duration(total(spans.filter { $0.app != callModeKey }, from, now)))
            Stat(label: "Headphones in call mode", value: duration(total(spans.filter { $0.app == callModeKey }, from, now)))
        }
        if spans.isEmpty {
            Empty()
        } else {
            Chart {
                ForEach(spans.indices, id: \.self) { i in
                    let s = spans[i], start = max(s.start, from)
                    BarMark(xStart: .value("Start", start),
                            // Wide enough to see however brief it was.
                            xEnd: .value("End", max(min(s.end, now), start.addingTimeInterval(240))),
                            y: .value("App", s.app == callModeKey ? "Call mode" : s.app),
                            height: 14)
                        .foregroundStyle(s.app == callModeKey ? callColor : HistoryView.color(s.app, history))
                        .cornerRadius(3)
                }
            }
            .chartXScale(domain: from...now, range: .plotDimension(endPadding: 40))
            .chartYScale(domain: rows)
            .frame(height: CGFloat(rows.count) * 30 + 30)

            List(newest.indices, id: \.self) { i in
                let s = newest[i]
                HStack {
                    Swatch(color: s.app == callModeKey ? callColor : HistoryView.color(s.app, history))
                    Text(s.app == callModeKey ? "Call mode" : s.app)
                    if s.headset && s.app != callModeKey {
                        Label("headphone mic", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    }
                    Text(s.mics.joined(separator: ", ")).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Text(s.start.formatted(.dateTime.weekday().hour().minute())).foregroundStyle(.secondary)
                    Text(duration(s.end.timeIntervalSince(s.start))).monospacedDigit().frame(width: 90, alignment: .trailing)
                }
            }
            .listStyle(.inset)
        }
    }

    private func total(_ spans: [Span], _ from: Date, _ to: Date) -> Double {
        spans.reduce(0) { $0 + max(0, min($1.end, to).timeIntervalSince(max($1.start, from))) }
    }
}

/// Time per app, stacked by day (week, month) or by month (year, all).
private struct PeriodView: View {
    let history: History
    let range: HistoryRange
    @State private var hovered: Date?

    private var monthly: Bool { range == .year || range == .all }

    private func date(_ period: String) -> Date {
        let p = period.split(separator: "-").compactMap { Int($0) }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p.count > 2 ? p[2] : 1))!
    }

    private var totals: [Total] {
        let cal = Calendar.current, now = Date()
        func back(_ c: Calendar.Component, _ n: Int) -> String { dayKey(cal.date(byAdding: c, value: -n, to: now)!) }
        switch range {
        case .week: return history.daily(since: back(.day, 6))
        case .month: return history.daily(since: back(.day, 29))
        case .year: return history.monthly(since: String(back(.month, 11).prefix(7)))
        case .log, .day, .all: return history.monthly()
        }
    }

    var body: some View {
        let all = totals
        let mic = all.filter { $0.app != callModeKey }
        let call = all.filter { $0.app == callModeKey }.reduce(0) { $0 + $1.seconds }
        // Apps without a colour of their own are stacked together.
        let shown = mic.map { t -> Total in
            var t = t
            if (history.apps.firstIndex(of: t.app) ?? appColors.count) >= appColors.count { t.app = "Other" }
            return t
        }
        let bars = combined(shown)
        let names = history.apps.filter { a in bars.contains { $0.app == a } }
            + (bars.contains { $0.app == "Other" } ? ["Other"] : [])
        let longest = Dictionary(grouping: bars, by: \.period).values.map { $0.reduce(0) { $0 + $1.seconds } }.max() ?? 0
        let hours = longest >= 7200
        let scale = hours ? 3600.0 : 60.0
        let unit: Calendar.Component = monthly ? .month : .day
        let picked = hovered.map { d in String(dayKey(d).prefix(monthly ? 7 : 10)) }
        let inPick = bars.filter { $0.period == picked }

        HStack(spacing: 36) {
            Stat(label: "Mic in use", value: duration(mic.reduce(0) { $0 + $1.seconds }))
            Stat(label: "On the headphone mic", value: duration(mic.reduce(0) { $0 + $1.headsetSeconds }))
            Stat(label: "Headphones in call mode", value: duration(call))
        }
        if all.isEmpty {
            Empty()
        } else {
            Text(picked.map { p in
                "\(p): " + (inPick.isEmpty ? "nothing" : inPick.map { "\($0.app) \(duration($0.seconds))" }.joined(separator: ", "))
            } ?? "\(hours ? "Hours" : "Minutes") per \(monthly ? "month" : "day"). Point at a bar for detail.")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Chart {
                ForEach(bars.indices, id: \.self) { i in
                    BarMark(x: .value("When", date(bars[i].period), unit: unit),
                            y: .value(hours ? "Hours" : "Minutes", bars[i].seconds / scale),
                            width: .ratio(0.6))
                        .foregroundStyle(by: .value("App", bars[i].app))
                        .opacity(picked == nil || picked == bars[i].period ? 1 : 0.4)
                }
            }
            .chartForegroundStyleScale(domain: names, range: names.map { HistoryView.color($0, history) })
            .chartXScale(domain: domain(all))
            .chartXSelection(value: $hovered)
            .frame(height: 220)

            List(perApp(mic), id: \.app) { t in
                HStack {
                    Swatch(color: HistoryView.color(t.app, history))
                    Text(t.app)
                    Spacer()
                    Text("\(t.sessions) \(t.sessions == 1 ? "time" : "times")").foregroundStyle(.secondary)
                    Text(duration(t.seconds)).monospacedDigit().frame(width: 110, alignment: .trailing)
                }
            }
            .listStyle(.inset)
        }
    }

    /// The whole range, even where nothing happened.
    private func domain(_ all: [Total]) -> ClosedRange<Date> {
        let cal = Calendar.current, now = Date()
        let end = cal.dateInterval(of: monthly ? .month : .day, for: now)!.end
        let start: Date
        switch range {
        case .week: start = cal.date(byAdding: .day, value: -7, to: end)!
        case .month: start = cal.date(byAdding: .day, value: -30, to: end)!
        case .year: start = cal.date(byAdding: .month, value: -12, to: end)!
        case .log, .day, .all: start = all.map { date($0.period) }.min() ?? cal.date(byAdding: .month, value: -1, to: end)!
        }
        return Swift.min(start, end.addingTimeInterval(-86400))...end
    }

    private func perApp(_ totals: [Total]) -> [Total] {
        combined(totals.map { t in
            var t = t
            t.period = ""
            return t
        }).sorted { $0.seconds > $1.seconds }
    }
}
