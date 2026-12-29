import AppKit
import Charts
import DiskHistCore
import SwiftUI

private func signed(_ bytes: Int64) -> String { (bytes > 0 ? "+" : "") + format(bytes) }

struct DiskView: View {
    @ObservedObject var model: DiskModel

    var body: some View {
        Group {
            if let latest = model.latest, let root = model.root {
                VStack(spacing: 0) {
                    Header(model: model, latest: latest)
                    if model.blocked { BlockedBanner(last: latest.taken).padding([.horizontal, .bottom], 16) }
                    if model.scanning {
                        ScanProgressView(model: model)
                            .padding([.horizontal, .bottom], 16)
                    }
                    Divider()
                    HistoryChart(model: model)
                        .frame(height: 170)
                        .padding(16)
                    Divider()
                    HSplitView {
                        DirectoryList(model: model, root: root)
                            .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
                        BigFilesView(model: model)
                            .frame(minWidth: 260, idealWidth: 340, maxWidth: 560, maxHeight: .infinity)
                    }
                    if !model.staging.isEmpty || !model.trashFailures.isEmpty {
                        Divider()
                        StagedBar(model: model, free: latest.volumeFree)
                    }
                    Footer(model: model, latest: latest)
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "internaldrive").font(.system(size: 40)).foregroundStyle(.secondary)
                    Text("No snapshots yet").font(.title3)
                    Text("The first scan can take a few minutes.").foregroundStyle(.secondary)
                    if !hasFullDiskAccess() {
                        Text("Give MacTools Full Disk Access first, or macOS will ask about folders one by one\nand sizes will come out low. Daily scans start once it has it.")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary)
                        Button("Full Disk Access…", action: openFullDiskAccess)
                    }
                    ScanButton(model: model)
                    if model.scanning { ScanProgressView(model: model).padding(.horizontal, 40) }
                    if let error = model.error { Text(error).foregroundStyle(Theme.grew) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// Daily scans would otherwise just stop.
struct BlockedBanner: View {
    let last: Date

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.grew)
            Text("No daily scan since \(last.formatted(.dateTime.day().month())): MacTools needs Full Disk Access. If it’s already on in the list, switch it off and on.")
                // Not fixedSize: measured at its narrowest, that made the page taller than the window.
                .lineLimit(3)
            Spacer()
            Button("Full Disk Access…", action: openFullDiskAccess)
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct ScanButton: View {
    @ObservedObject var model: DiskModel

    var body: some View {
        Button(action: model.scanNow) {
            if model.scanning {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Scanning…") }
            } else {
                Label("Scan now", systemImage: "arrow.clockwise")
            }
        }
        .disabled(model.scanning)
    }
}

struct ScanProgressView: View {
    @ObservedObject var model: DiskModel

    var body: some View {
        TimelineView(.periodic(from: model.scanStarted, by: 1)) { context in
            let elapsed = context.date.timeIntervalSince(model.scanStarted)
            let done = fraction(model.progress.bytes, of: model.expected)
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: done).tint(Theme.accent)
                HStack {
                    Text("About \(Int(done * 100))%: \(format(model.progress.bytes)), \(model.progress.items.formatted()) items")
                    Spacer()
                    Text("\(formatDuration(elapsed)) so far" + remaining(elapsed, done))
                }
                .monospacedDigit()
                Text("/" + [model.rescanning, model.progress.path].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "/")).lineLimit(1).truncationMode(.middle)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    /// From how long the last scan took, or else from the rate so far.
    private func remaining(_ elapsed: Double, _ done: Double) -> String {
        let left: Double
        if model.rescanning == nil, let last = model.lastDuration {
            left = last - elapsed
        } else if done > 0.05 {
            left = elapsed / done - elapsed
        } else {
            return ""
        }
        return left > 1 ? ", about \(formatDuration(left)) to go" : ""
    }
}

/// How long each scan took.
struct ScanTimes: View {
    let snapshots: [Snapshot]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Scan times").font(.headline)
            ScrollView {
                Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 4) {
                    ForEach(snapshots.reversed(), id: \.day) { s in
                        GridRow {
                            Text(s.taken.formatted(.dateTime.day().month().hour().minute()))
                            Text(s.seconds.map(formatDuration) ?? "not noted")
                            Text(format(s.total)).foregroundStyle(.secondary)
                        }
                    }
                }
                .monospacedDigit()
            }
            .frame(maxHeight: 260)
        }
        .padding(14)
    }
}

struct Stat: View {
    let label: String
    let value: String
    var detail: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 24, weight: .semibold))
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct Header: View {
    @ObservedObject var model: DiskModel
    let latest: Snapshot
    @State private var showingTimes = false

    var body: some View {
        let used = latest.volumeSize - latest.volumeFree
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 36) {
                Stat(label: "Free", value: format(latest.volumeFree), detail: "of \(format(latest.volumeSize))")
                if let old = model.old {
                    let d = used - (old.volumeSize - old.volumeFree)
                    Stat(label: "Used since \(old.day)", value: signed(d), detail: d > 0 ? "more in use" : "freed")
                }
                Stat(label: "Last scan", value: latest.taken.formatted(.dateTime.day().month()),
                     detail: latest.basedOn.map { "some folders only; the rest from \($0)" }
                        ?? latest.taken.formatted(date: .omitted, time: .shortened)
                            + (latest.seconds.map { ", took \(formatDuration($0))" } ?? ""))
                Button { showingTimes = true } label: { Image(systemName: "clock.arrow.circlepath") }
                    .buttonStyle(.borderless)
                    .help("How long past scans took")
                    .popover(isPresented: $showingTimes) { ScanTimes(snapshots: model.snapshots) }
                Spacer()
                ScanButton(model: model)
            }
            ProgressView(value: Double(used), total: Double(max(latest.volumeSize, 1)))
                .tint(Theme.accent)
                .help("\(format(used)) used")
            HStack(spacing: 20) {
                Picker("Compare with", selection: $model.compare) {
                    ForEach(Compare.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                Picker("Show over", selection: $model.minimum) {
                    ForEach([1, 5, 10, 25, 50], id: \.self) { Text("\($0) GB").tag(Int64($0) * 1_000_000_000) }
                }
                .fixedSize()
            }
        }
        .padding(16)
    }
}

struct HistoryChart: View {
    @ObservedObject var model: DiskModel
    @State private var hovered: Date?

    var body: some View {
        let path = model.selection ?? ""
        let points = model.history(of: path).filter { $0.size != nil }
        let shown = hovered.flatMap { h in
            points.min { abs($0.date.timeIntervalSince(h)) < abs($1.date.timeIntervalSince(h)) }
        }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(path.isEmpty ? "Everything scanned" : "/" + path).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                if let p = shown ?? points.last, let size = p.size {
                    Text("\(format(size)) on \(p.date.formatted(.dateTime.day().month().year()))")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Chart {
                ForEach(points) { p in
                    AreaMark(x: .value("Day", p.date), y: .value("GB", Double(p.size!) / 1e9))
                        .foregroundStyle(Theme.accent.opacity(0.1))
                    LineMark(x: .value("Day", p.date), y: .value("GB", Double(p.size!) / 1e9))
                        .foregroundStyle(Theme.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                    if points.count < 2 {
                        PointMark(x: .value("Day", p.date), y: .value("GB", Double(p.size!) / 1e9))
                            .foregroundStyle(Theme.accent).symbolSize(64)
                    }
                }
                if let shown, let size = shown.size {
                    RuleMark(x: .value("Day", shown.date)).foregroundStyle(.secondary.opacity(0.5))
                    PointMark(x: .value("Day", shown.date), y: .value("GB", Double(size) / 1e9))
                        .foregroundStyle(Theme.accent).symbolSize(64)
                }
            }
            .chartYAxisLabel("GB")
            .chartXSelection(value: $hovered)
        }
    }
}

struct DirectoryList: View {
    @ObservedObject var model: DiskModel
    let root: Node
    @State private var expansion = Expansion()
    /// The same in every row, so that bars compare; narrow lists leave room for names.
    @State private var barWidth: CGFloat = 120

    var body: some View {
        ScrollViewReader { scroller in
            List(expansion.rows(root), selection: $model.selection) { row in
                Row(model: model, node: row.node, depth: row.depth, whole: root.size, parentSize: row.parentSize,
                    open: row.open, barWidth: barWidth) {
                    expansion.toggle(row.id)
                }
                .tag(row.id)
            }
            .listStyle(.inset)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = min(120, max(36, ($0 - 440) / 2)) }
            // Up and down are the list's own; these open, close and move between levels.
            .onKeyPress(.rightArrow) { arrow { expansion.right($0, in: root) }; return .handled }
            .onKeyPress(.leftArrow) { arrow { expansion.left($0, in: root) }; return .handled }
            .onChange(of: model.selection) { _, selected in
                if let selected { scroller.scrollTo(selected) }
            }
        }
    }

    private func arrow(_ move: (String) -> String) {
        guard let selected = model.selection else { return }
        model.selection = move(selected)
    }
}

struct Row: View {
    @ObservedObject var model: DiskModel
    let node: Node
    let depth: Int
    let whole: Int64
    let parentSize: Int64
    let open: Bool
    let barWidth: CGFloat
    let toggle: () -> Void

    var body: some View {
        let path = userPath(model.fullPath(node.path))
        let staged = model.staging.contains(path)
        let inside = model.staging.folder(containing: path) != nil
        let gone = !node.path.isEmpty && !FileManager.default.fileExists(atPath: path)
        return HStack(spacing: 10) {
            HStack(spacing: 4) {
                Button(action: toggle) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.caption).frame(width: 14, height: 14).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(node.children == nil ? 0 : 1)
                Image(systemName: staged || inside ? "trash.fill" : "folder")
                    .foregroundStyle(staged ? AnyShapeStyle(Theme.grew) : AnyShapeStyle(.secondary))
                Text(node.path.isEmpty && node.name == Settings.defaultRoot ? "All data" : node.name).strikethrough(gone).lineLimit(1).truncationMode(.middle)
            }
            .padding(.leading, CGFloat(depth) * 16)
            Spacer(minLength: 12)
            lastUse
            change.frame(width: 90, alignment: .trailing)
            // The faint bar behind is the parent directory, on the same scale.
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    bar(Color.primary.opacity(0.18), g.size.width, parentSize)
                    bar(Theme.accent, g.size.width, node.size)
                }
            }
            .frame(width: barWidth, height: 8)
            Text(format(node.size)).monospacedDigit().frame(width: 76, alignment: .trailing)
            Text(percent(node.size, of: parentSize))
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
        }
        // So that right-clicking the gaps works too.
        .contentShape(Rectangle())
        .help("\(percent(node.size, of: parentSize)) of the folder it’s in, \(percent(node.size, of: whole)) of everything scanned")
        .contextMenu {
            Button(node.path.isEmpty ? "Rescan everything" : "Rescan this folder") { model.rescan(node.path) }
                .disabled(model.scanning)
            Button("Check when files were last used") { model.checkLastUse(node.path) }
                .disabled(model.checking != nil || gone)
            Divider()
            StageButton(model: model, path: path, size: node.size, isFolder: true, gone: gone)
            Divider()
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.fullPath(node.path))])
            }
            Button("Copy path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.fullPath(node.path), forType: .string)
            }
        }
    }

    @ViewBuilder private var lastUse: some View {
        if model.checking == node.path {
            ProgressView().controlSize(.small)
        } else if let found = model.activity[node.path] {
            Text(found.latest.map { "used \($0.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))" }
                    ?? "no files")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                .help(explain(found))
        }
    }

    private func explain(_ found: Activity) -> String {
        func when(_ d: Date?) -> String { d?.formatted(date: .abbreviated, time: .shortened) ?? "never" }
        return """
            Latest change to a file in here: \(when(found.modified))
            Latest recorded read: \(when(found.accessed))
            \(found.file.map { "Newest: " + model.fullPath($0) } ?? "")
            macOS only records the first read after a file changes, so it may have been used since.
            """
    }

    private func bar(_ color: Color, _ width: CGFloat, _ size: Int64) -> some View {
        UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4)
            .fill(color)
            .frame(width: max(2, width * CGFloat(size) / CGFloat(max(whole, 1))))
    }

    @ViewBuilder private var change: some View {
        if let old = model.old {
            if let before = node.before {
                let d = node.size - before
                if abs(d) >= 50_000_000 {
                    Label(signed(d), systemImage: d > 0 ? "arrow.up" : "arrow.down")
                        .font(.callout).monospacedDigit()
                        .foregroundStyle(d > 0 ? Theme.grew : Theme.shrank)
                }
            } else {
                Text("was under \(format(old.floor))").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// The biggest files under the selected folder.
struct BigFilesView: View {
    @ObservedObject var model: DiskModel
    @State private var picked: String?

    var body: some View {
        let dir = model.selection ?? ""
        VStack(alignment: .leading, spacing: 0) {
            Text(dir.isEmpty ? "Biggest files" : "Biggest files in \((dir as NSString).lastPathComponent)")
                .font(.headline).lineLimit(1).truncationMode(.middle)
                .padding(12)
            if let files = model.files[dir], !files.isEmpty {
                List(files, id: \.path, selection: $picked) { row($0, in: dir) }
                    .listStyle(.inset)
            } else {
                VStack(spacing: 10) {
                    Text(model.files[dir] == nil ? "The files here haven’t been listed yet." : "No files here take up space.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    if model.files[dir] == nil {
                        Button(dir.isEmpty ? "Scan now" : "Rescan this folder") { model.rescan(dir) }
                            .disabled(model.scanning)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func row(_ file: BigFile, in dir: String) -> some View {
        let path = model.fullPath(file.path)
        let name = (file.path as NSString).lastPathComponent
        // Where it is, from the selected folder.
        let folder = parent(String(file.path.dropFirst(dir.isEmpty ? 0 : dir.count + 1)))
        let gone = !FileManager.default.fileExists(atPath: path)
        let target = userPath(path)
        let staged = model.staging.contains(target) || model.staging.folder(containing: target) != nil
        return HStack(alignment: .firstTextBaseline) {
            if staged {
                Image(systemName: "trash.fill").foregroundStyle(Theme.grew).help("Staged for deletion")
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(name).strikethrough(gone).lineLimit(1).truncationMode(.middle)
                if !folder.isEmpty {
                    Text(folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                }
            }
            Spacer(minLength: 8)
            Text(gone ? "gone" : format(file.size)).monospacedDigit().foregroundStyle(gone ? .secondary : .primary)
        }
        .contentShape(Rectangle())
        .help(path)
        .contextMenu {
            StageButton(model: model, path: target, size: file.size, isFolder: false, gone: gone)
            Divider()
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                .disabled(gone)
            Button("Copy path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(path, forType: .string)
            }
        }
    }
}

struct StageButton: View {
    @ObservedObject var model: DiskModel
    let path: String
    let size: Int64
    let isFolder: Bool
    let gone: Bool

    var body: some View {
        if model.staging.contains(path) {
            Button("Unstage") { model.unstage(path) }
        } else if model.staging.folder(containing: path) != nil {
            Button("Staged with the folder it’s in") {}.disabled(true)
        } else if isProtected(path, home: model.home) {
            Button("Can’t delete this from here") {}.disabled(true)
        } else {
            Button("Stage for deletion") { model.stage(path, size: size, isFolder: isFolder) }
                .disabled(gone)
        }
    }
}

/// What's staged, what deleting it would gain, and the button that does it.
struct StagedBar: View {
    @ObservedObject var model: DiskModel
    let free: Int64
    @State private var reviewing = false
    @State private var confirming = false

    var body: some View {
        let items = model.staging.list
        let count = "\(items.count) \(items.count == 1 ? "item" : "items")"
        let size = format(model.staging.total)
        let warnings = Set(items.compactMap { deletionWarning($0.path, home: model.home) }).sorted()
        VStack(alignment: .leading, spacing: 4) {
            if !items.isEmpty {
                HStack(spacing: 12) {
                    Label("\(count) staged: up to \(size) to gain", systemImage: "trash").monospacedDigit()
                    Text("Free space \(format(free)) → \(format(free + model.staging.total))")
                        .foregroundStyle(.secondary).monospacedDigit()
                    Button("Review…") { reviewing = true }
                        .popover(isPresented: $reviewing) { review(items) }
                    Spacer()
                    Button("Move to Trash…", role: .destructive) { confirming = true }
                }
            }
            if let first = model.trashFailures.first {
                HStack {
                    Text("Couldn’t trash \(model.trashFailures.count): \(first)")
                        .font(.caption).foregroundStyle(Theme.grew).lineLimit(2)
                        .help(model.trashFailures.joined(separator: "\n"))
                    Button("Dismiss") { model.trashFailures = [] }.buttonStyle(.link)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .confirmationDialog("Move \(count) (\(size)) to the Trash?", isPresented: $confirming) {
            Button("Move to Trash", role: .destructive, action: model.trashStaged)
        } message: {
            let folders = items.filter(\.isFolder).count
            Text(((folders == 0 ? [] : ["Folders go with everything in them."]) + warnings
                  + ["The space is freed when you empty the Trash."]).joined(separator: "\n\n"))
        }
    }

    private func review(_ items: [StagedItem]) -> some View {
        List(items, id: \.path) { item in
            HStack {
                Image(systemName: item.isFolder ? "folder" : "doc").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text((item.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Text((item.path as NSString).deletingLastPathComponent).font(.caption)
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    if let warning = deletionWarning(item.path, home: model.home) {
                        Text(warning).font(.caption).foregroundStyle(Theme.grew)
                    }
                }
                Spacer(minLength: 8)
                Text(format(item.size)).monospacedDigit()
                Button { model.unstage(item.path) } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.borderless)
                    .help("Unstage")
            }
            .help(item.path)
        }
        .frame(width: 500, height: 320)
    }
}

struct Footer: View {
    @ObservedObject var model: DiskModel
    let latest: Snapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let error = model.error { Text(error).foregroundStyle(Theme.grew) }
            if latest.unreadableCount > 0 {
                HStack {
                    Text("Couldn’t read \(latest.unreadableCount.formatted()) of the files and folders, so sizes may be low.")
                        .help(latest.unreadable.prefix(30).joined(separator: "\n"))
                    Button("Full Disk Access…", action: openFullDiskAccess).buttonStyle(.link)
                }
            }
            let unseen = latest.volumeSize - latest.volumeFree - latest.total
            if latest.root == Settings.defaultRoot && unseen > 0 {
                Text("\(format(unseen)) in use is outside the scan: macOS, swap, local Time Machine snapshots and unreadable files.")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
