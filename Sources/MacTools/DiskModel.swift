import AppKit
import DiskHistCore

/// Only an app with Full Disk Access can open this, and trying doesn't prompt.
func hasFullDiskAccess() -> Bool {
    FileHandle(forReadingAtPath: "/Library/Application Support/com.apple.TCC/TCC.db") != nil
}

func openFullDiskAccess() {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
}

struct Point: Identifiable {
    var id: Date { date }
    let date: Date
    /// Nil when the directory was under the floor, or didn't exist.
    let size: Int64?
}

enum Compare: String, CaseIterable, Identifiable {
    case previous = "Previous", week = "1 week", month = "1 month", oldest = "Oldest"
    var id: Self { self }
    var daysBack: Int? {
        switch self {
        case .previous: nil
        case .week: 7
        case .month: 30
        case .oldest: 100_000
        }
    }
}

@MainActor
final class DiskModel: ObservableObject {
    let settings: Settings
    @Published private(set) var snapshots: [Snapshot] = []
    @Published var compare = Compare.week { didSet { rebuild() } }
    @Published var minimum: Int64 = 1_000_000_000 { didSet { rebuild() } }
    @Published var selection: String? = ""
    @Published private(set) var files: BigFiles = [:]
    @Published private(set) var root: Node?
    @Published private(set) var old: Snapshot?
    @Published private(set) var scanning = false
    /// The one directory being rescanned; nil during a full scan.
    @Published private(set) var rescanning: String?
    @Published private(set) var progress = ScanProgress()
    @Published private(set) var scanStarted = Date()
    /// The bytes we expect this scan to find, for the progress bar.
    @Published private(set) var expected: Int64 = 0
    @Published var error: String?
    /// When files were last used, for the folders that have been checked.
    @Published private(set) var activity: [String: Activity] = [:]
    /// The folder being checked.
    @Published private(set) var checking: String?
    @Published private(set) var staging = Staging()
    /// Why staged items couldn't be trashed.
    @Published var trashFailures: [String] = []
    @Published private(set) var deletions: [Deletion] = []

    var latest: Snapshot? { snapshots.last }

    init(settings: Settings = .current()) {
        self.settings = settings
        staging = settings.store.loadStaging()
        do {
            deletions = try settings.store.loadDeletions()
        } catch {
            self.error = "Couldn’t read the cleanup log: \(error)"
        }
        reload()
    }

    func reload() {
        let all = settings.store.days().compactMap { try? settings.store.load($0) }
        snapshots = all.filter { $0.root == all.last?.root }
        files = settings.store.loadFiles()
        rebuild()
    }

    private func rebuild() {
        guard let latest else {
            root = nil
            old = nil
            return
        }
        let target = compare.daysBack.map { day($0, before: latest.taken) }
        let d = baselineDay(snapshots.map(\.day), latest: latest.day, target: target)
        old = snapshots.first { $0.day == d }
        root = nodes(latest, min: minimum, since: old)
    }

    func history(of path: String) -> [Point] {
        snapshots.map { Point(date: $0.taken, size: $0.dirs[path]) }
    }

    /// The path on disk, as Finder would know it.
    func fullPath(_ path: String) -> String {
        guard let latest else { return path }
        return path.isEmpty ? latest.root : latest.root + "/" + path
    }

    let home = FileManager.default.homeDirectoryForCurrentUser.path

    func stage(_ path: String, size: Int64, isFolder: Bool) {
        guard !isProtected(path, home: home) else { return }
        staging.stage(path, size: size, isFolder: isFolder)
        saveStaging()
    }

    func unstage(_ path: String) {
        staging.unstage(path)
        saveStaging()
    }

    func trashStaged() {
        let result = staging.trash { url in
            var went: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &went)
            return went as URL?
        }
        trashFailures = result.failures
        saveStaging()
        guard !result.trashed.isEmpty else { return }
        do {
            deletions = try settings.store.addDeletions(result.trashed)
        } catch {
            self.error = "Couldn’t save the cleanup log: \(error)"
        }
    }

    private func saveStaging() {
        do {
            try settings.store.saveStaging(staging)
        } catch {
            self.error = "\(error)"
        }
    }

    func checkLastUse(_ path: String) {
        guard checking == nil, let latest else { return }
        checking = path
        error = nil
        let root = latest.root
        let wanted = Set(latest.dirs.keys)
        Task {
            do {
                let found = try await Task.detached(priority: .userInitiated) {
                    try DiskHistCore.activity(root: root, path: path, wanted: wanted)
                }.value
                activity.merge(found) { $1 }
            } catch {
                self.error = "\(error)"
            }
            checking = nil
        }
    }

    /// The daily scan. Without Full Disk Access it would set off a string of
    /// permission prompts, so it waits for that.
    /// Whether a daily scan is due but can't run without Full Disk Access.
    @Published private(set) var blocked = false

    func scanIfDue() {
        let due = UserDefaults.standard.object(forKey: "dailyScans") as? Bool ?? true && !settings.scannedToday()
        let access = hasFullDiskAccess()
        blocked = due && !access
        if due && access { scanNow() }
    }

    /// How long the last full scan took.
    var lastDuration: Double? { snapshots.last { $0.seconds != nil }?.seconds }

    func scanNow() { start(nil) }

    func rescan(_ path: String) { start(path.isEmpty ? nil : path) }

    private func start(_ path: String?) {
        guard !scanning else { return }
        rescanning = path
        scanning = true
        error = nil
        progress = ScanProgress()
        scanStarted = Date()
        // What the last scan found, or for the first one everything in use, which
        // is a bit more than a scan can see.
        var fs = statfs()
        let used = statfs(settings.root, &fs) == 0 ? Int64(fs.f_blocks - fs.f_bavail) * Int64(fs.f_bsize) : 0
        if let path {
            expected = latest?.dirs[path] ?? 0
        } else {
            expected = latest?.total ?? used
        }
        let settings = settings
        Task {
            do {
                _ = try await Task.detached(priority: .utility) {
                    let report: (ScanProgress) -> Void = { p in
                        Task { @MainActor in self.progress = p }
                    }
                    if let path { return try settings.rescan(path, progress: report) }
                    return try settings.takeSnapshot(progress: report)
                }.value
            } catch {
                self.error = "\(error)"
            }
            scanning = false
            rescanning = nil
            reload()
            // It may have gone, or shrunk out of the list.
            if let selected = selection, !selected.isEmpty, (latest?.dirs[selected] ?? 0) < minimum {
                selection = parent(selected)
            }
        }
    }
}
