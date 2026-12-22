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
