// The window showing mic history: a timeline of the last day, or time per app
// by day or month.
import Charts
import Cocoa
import SwiftUI

private func adaptive(_ light: Int, _ dark: Int) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
        let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        return NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
                       blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    })
}

/// Colour-blind safe in this order. Apps past the seventh share grey.
private let appColors = [
    adaptive(0x257de0, 0x338ced), adaptive(0xf47230, 0xe76624), adaptive(0x00b894, 0x00a888),
    adaptive(0xf2a600, 0xd28e05), adaptive(0xee7fac, 0xe24d8b), adaptive(0x008a17, 0x0aac23),
    adaptive(0x6a4ce2, 0x9887ef),
]
private let otherColor = adaptive(0x8a8a8a, 0x8a8a8a)
private let callColor = adaptive(0xdc3c3d, 0xeb6263)

func duration(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    if s < 60 { return "\(s) s" }
    if s < 3600 { return "\(s / 60) min" }
    return "\(s / 3600) h \(s % 3600 / 60) min"
}

enum HistoryRange: String, CaseIterable, Identifiable {
    case day = "24 hours", week = "Week", month = "Month", year = "Year", all = "All"
    var id: Self { self }
}

final class HistoryModel: ObservableObject {
    @Published var history = History()
}

struct HistoryView: View {
    @ObservedObject var model: HistoryModel
    @State var range = HistoryRange.week

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Range", selection: $range) {
                ForEach(HistoryRange.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            if range == .day {
                DayView(history: model.history)
            } else {
                PeriodView(history: model.history, range: range)
            }
        }
        .padding(20)
        .frame(minWidth: 620, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity, alignment: .topLeading)
    }

    static func color(_ app: String, _ history: History) -> Color {
        guard let i = history.apps.firstIndex(of: app), i < appColors.count else { return otherColor }
        return appColors[i]
    }
}

private struct Stat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 22, weight: .semibold))
        }
    }
}

private struct Swatch: View {
    let color: Color
    var body: some View { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10) }
}

private struct Empty: View {
    var body: some View {
        Text("Nothing recorded in this time.\nHistory is collected while btmic is running.")
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        case .day, .all: return history.monthly()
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
        case .day, .all: start = all.map { date($0.period) }.min() ?? cal.date(byAdding: .month, value: -1, to: end)!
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
