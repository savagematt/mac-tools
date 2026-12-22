import AppKit
import Charts
import DiskHistCore
import SwiftUI

/// The log of what has been moved to the Trash from here.
struct CleanupView: View {
    @ObservedObject var model: DiskModel

    var body: some View {
        let log = model.deletions
        if log.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "trash").font(.system(size: 40)).foregroundStyle(.secondary)
                Text("Nothing cleaned up yet").font(.title3)
                Text("What you move to the Trash from the Disk tab are listed here.").foregroundStyle(.secondary)
                if let error = model.error { Text(error).foregroundStyle(Theme.grew) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let calendar = Calendar.current
            let month = calendar.dateInterval(of: .month, for: Date())?.start ?? Date()
            // Everything trashed in one go has the same time.
            let cleanups = Dictionary(grouping: log, by: \.date).sorted { $0.key > $1.key }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 36) {
                    Stat(label: "Moved to Trash", value: total(log), detail: items(log.count))
                    let recent = log.filter { $0.date >= month }
                    Stat(label: "This month", value: total(recent), detail: items(recent.count))
                }
                .padding(16)
                Chart(Array(log.enumerated()), id: \.offset) { _, d in
                    BarMark(x: .value("Month", d.date, unit: .month), y: .value("GB", Double(d.size) / 1e9),
                            width: .ratio(0.6))
                        .foregroundStyle(Theme.accent)
                }
                .chartXScale(domain: chartStart(log, month)...(calendar.date(byAdding: .month, value: 1, to: month) ?? Date()))
                .chartYAxisLabel("GB")
                .frame(height: 160)
                .padding([.horizontal, .bottom], 16)
                Divider()
                List {
                    ForEach(cleanups, id: \.key) { date, deletions in
                        Section("\(date.formatted(.dateTime.weekday().day().month().year().hour().minute())): \(items(deletions.count)), \(total(deletions))") {
                            ForEach(Array(deletions.enumerated()), id: \.offset) { row($0.element) }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private func total(_ log: [Deletion]) -> String { format(log.reduce(0) { $0 + $1.size }) }

    private func items(_ count: Int) -> String { "\(count) \(count == 1 ? "item" : "items")" }

    /// At least six months, so that one month isn't a single huge bar.
    private func chartStart(_ log: [Deletion], _ month: Date) -> Date {
        let calendar = Calendar.current
        let back = calendar.date(byAdding: .month, value: -5, to: month) ?? month
        let first = log.first.flatMap { calendar.dateInterval(of: .month, for: $0.date)?.start } ?? back
        return min(first, back)
    }

    private func row(_ d: Deletion) -> some View {
        let trashed = d.trashPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: d.isFolder == true ? "folder" : "doc").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text((d.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text(parent(d.path)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 8)
            if trashed { Text("still in Trash").font(.caption).foregroundStyle(.secondary) }
            Text(format(d.size)).monospacedDigit()
        }
        .contentShape(Rectangle())
        .help(d.path)
        .contextMenu {
            if trashed, let path = d.trashPath {
                Button("Show in Trash") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            }
            Button("Copy original path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(d.path, forType: .string)
            }
        }
    }
}
