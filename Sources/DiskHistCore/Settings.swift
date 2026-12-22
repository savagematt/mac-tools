import Foundation

public struct Settings: Sendable {
    /// The Data volume holds everything that isn't part of macOS itself.
    public static let defaultRoot = "/System/Volumes/Data"

    public var root: String
    public var store: Store
    public var floor: Int64

    public init(root: String, store: Store, floor: Int64) {
        self.root = root
        self.store = store
        self.floor = floor
    }

    /// DISKHIST_ROOT, DISKHIST_DIR and DISKHIST_FLOOR are for trying things
    /// out; set the first two together.
    public static func current() -> Settings {
        let env = ProcessInfo.processInfo.environment
        let dir = env["DISKHIST_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/diskhist")
        return Settings(root: env["DISKHIST_ROOT"] ?? defaultRoot, store: Store(dir: dir),
                        floor: env["DISKHIST_FLOOR"].flatMap(parseSize) ?? 1_000_000_000)
    }

    /// Whether today already has a full scan.
    public func scannedToday() -> Bool {
        let today = day(of: Date())
        return store.days().contains(today) && (try? store.load(today))?.basedOn == nil
    }

    /// Scans just one directory and puts the result into the latest snapshot.
    /// An earlier day's snapshot is left alone, and today's is made from it.
    @discardableResult
    public func rescan(_ path: String, progress: ((ScanProgress) -> Void)? = nil) throws -> Snapshot {
        guard !path.isEmpty, let last = store.days().last else { return try takeSnapshot(progress: progress) }
        var s = try store.load(last)
        let full = s.root + "/" + path
        var info = stat()
        var result: ScanResult?
        if lstat(full, &info) == 0 {
            if info.st_mode & S_IFMT == S_IFDIR {
                result = try scan(root: full, floor: s.floor, progress: progress)
                // Don't take a directory we couldn't open for an empty one.
                if result!.unreadable.contains("") { throw ScanError(description: "Couldn't read \(full)") }
            }
        } else if errno != ENOENT {
            throw ScanError(description: "Couldn't read \(full): \(String(cString: strerror(errno)))")
        }
        s = s.replacing(path, with: result)
        try store.saveFiles(DiskHistCore.replacing(path, in: store.loadFiles(), with: result?.files ?? [:]))

        let now = Date(), today = day(of: now)
        if s.day != today {
            s.basedOn = s.basedOn ?? s.day
            s.day = today
            s.taken = now
            s.seconds = nil
        }
        var fs = statfs()
        if statfs(s.root, &fs) == 0 { s.volumeFree = Int64(fs.f_bavail) * Int64(fs.f_bsize) }
        try store.save(s)
        return s
    }

    /// Scans, saves today's snapshot and thins out old ones.
    @discardableResult
    public func takeSnapshot(progress: ((ScanProgress) -> Void)? = nil) throws -> Snapshot {
        let start = Date()
        let r = try scan(root: root, floor: floor, progress: progress)
        var fs = statfs()
        guard statfs(root, &fs) == 0 else { throw ScanError(description: "statfs failed on \(root)") }
        var s = Snapshot(day: day(of: start), taken: start, root: root, floor: floor, total: r.total,
                         volumeSize: Int64(fs.f_blocks) * Int64(fs.f_bsize),
                         volumeFree: Int64(fs.f_bavail) * Int64(fs.f_bsize),
                         unreadableCount: r.unreadable.count,
                         unreadable: Array(r.unreadable.sorted().prefix(200)),
                         dirs: r.dirs)
        s.seconds = Date().timeIntervalSince(start)
        try store.save(s)
        try store.saveFiles(r.files)
        for old in expired(days: store.days(), today: s.day) { try store.remove(old) }
        return s
    }
}

/// The day to compare `latest` with: the previous one, or else the last one on
/// or before `target`, or the oldest if they're all newer than that.
public func baselineDay(_ days: [String], latest: String, target: String?) -> String? {
    let before = days.filter { $0 < latest }.sorted()
    guard let target else { return before.last }
    return before.last { $0 <= target } ?? before.first
}

/// The day `n` days before `date`.
public func day(_ n: Int, before date: Date) -> String {
    day(of: Calendar.current.date(byAdding: .day, value: -n, to: date) ?? date)
}

public struct Node: Identifiable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let size: Int64
    /// Its size in the older snapshot; nil if it wasn't recorded there.
    public let before: Int64?
    public let children: [Node]?
}

/// The directories of at least `min` bytes as a tree, biggest first.
public func nodes(_ s: Snapshot, min: Int64, since old: Snapshot?) -> Node {
    var children: [String: [String]] = [:]
    for (path, size) in s.dirs where !path.isEmpty && size >= min {
        children[parent(path), default: []].append(path)
    }
    func node(_ path: String) -> Node {
        let below = (children[path] ?? []).map(node).sorted { ($0.size, $1.name) > ($1.size, $0.name) }
        return Node(path: path, name: path.isEmpty ? s.root : (path as NSString).lastPathComponent,
                    size: s.dirs[path] ?? 0, before: old?.dirs[path], children: below.isEmpty ? nil : below)
    }
    return node("")
}
