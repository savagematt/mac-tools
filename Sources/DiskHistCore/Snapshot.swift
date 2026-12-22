import Foundation

public struct Snapshot: Codable, Sendable {
    /// Local date, "yyyy-MM-dd". One snapshot is kept per day.
    public var day: String
    public var taken: Date
    public var root: String
    public var floor: Int64
    public var total: Int64
    public var volumeSize: Int64
    public var volumeFree: Int64
    public var unreadableCount: Int
    public var unreadable: [String]
    public var dirs: [String: Int64]
    /// How long the scan took; snapshots from before this was noted lack it.
    public var seconds: Double?
    /// Set when only some directories were rescanned: the day of the full scan
    /// that the rest comes from.
    public var basedOn: String?

    public init(day: String, taken: Date, root: String, floor: Int64, total: Int64, volumeSize: Int64,
                volumeFree: Int64, unreadableCount: Int, unreadable: [String], dirs: [String: Int64]) {
        self.day = day
        self.taken = taken
        self.root = root
        self.floor = floor
        self.total = total
        self.volumeSize = volumeSize
        self.volumeFree = volumeFree
        self.unreadableCount = unreadableCount
        self.unreadable = unreadable
        self.dirs = dirs
    }
}

extension Snapshot {
    /// This snapshot with the directory `path` (not the root) as a new scan
    /// found it, and its parents' sizes adjusted to match. Nil means it's gone.
    public func replacing(_ path: String, with result: ScanResult?) -> Snapshot {
        var s = self
        let prefix = path + "/"
        func inside(_ p: String) -> Bool { p == path || p.hasPrefix(prefix) }
        func joined(_ p: String) -> String { p.isEmpty ? path : prefix + p }

        let change = (result?.total ?? 0) - (dirs[path] ?? 0)
        s.dirs = dirs.filter { !inside($0.key) }
        for (p, size) in result?.dirs ?? [:] where size >= floor { s.dirs[joined(p)] = size }

        var above = path
        repeat {
            above = parent(above)
            guard let size = s.dirs[above] else { continue }
            s.dirs[above] = above.isEmpty || size + change >= floor ? size + change : nil
        } while !above.isEmpty
        s.total += change

        let found = (result?.unreadable ?? []).map(joined)
        let kept = unreadable.filter { !inside($0) }
        s.unreadableCount += found.count - (unreadable.count - kept.count)
        s.unreadable = Array((kept + found).sorted().prefix(200))
        return s
    }
}

public func day(of date: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: date)
}

public struct Store: Sendable {
    public let dir: URL
    public init(dir: URL) { self.dir = dir }

    func file(_ day: String) -> URL { dir.appendingPathComponent("\(day).json") }

    public func days() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.range(of: #"^\d{4}-\d{2}-\d{2}\.json$"#, options: .regularExpression) != nil }
            .map { String($0.dropLast(5)) }.sorted()
    }

    private var filesURL: URL { dir.appendingPathComponent("files.json") }

    /// Only the latest lists are kept: they're bulky, and only say what's there now.
    public func loadFiles() -> BigFiles {
        (try? JSONDecoder().decode(BigFiles.self, from: Data(contentsOf: filesURL))) ?? [:]
    }

    public func saveFiles(_ files: BigFiles) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(files).write(to: filesURL, options: .atomic)
    }

    private var stagedURL: URL { dir.appendingPathComponent("staged.json") }

    public func loadStaging() -> Staging {
        (try? JSONDecoder().decode(Staging.self, from: Data(contentsOf: stagedURL))) ?? Staging()
    }

    public func saveStaging(_ staging: Staging) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(staging).write(to: stagedURL, options: .atomic)
    }

    public func remove(_ day: String) throws {
        try FileManager.default.removeItem(at: file(day))
    }

    public func load(_ day: String) throws -> Snapshot {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode(Snapshot.self, from: Data(contentsOf: file(day)))
    }

    public func save(_ s: Snapshot) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        try e.encode(s).write(to: file(s.day), options: .atomic)
    }
}
