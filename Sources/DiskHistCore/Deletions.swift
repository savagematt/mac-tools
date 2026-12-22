import Foundation

/// A file or folder that was moved to the Trash from here.
public struct Deletion: Codable, Sendable, Equatable {
    public var date: Date
    public var path: String
    public var size: Int64
    /// Where it went, if the system said.
    public var trashPath: String?
    /// Missing from entries made when only files could be trashed.
    public var isFolder: Bool?

    public init(date: Date, path: String, size: Int64, trashPath: String?, isFolder: Bool = false) {
        self.isFolder = isFolder
        self.date = date
        self.path = path
        self.size = size
        self.trashPath = trashPath
    }
}

extension Store {
    private var deletionsURL: URL { dir.appendingPathComponent("deletions.json") }

    /// Oldest first. Throws rather than returning nothing for a log it can't
    /// read, so that the next addition doesn't write over it.
    public func loadDeletions() throws -> [Deletion] {
        guard FileManager.default.fileExists(atPath: deletionsURL.path) else { return [] }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode([Deletion].self, from: Data(contentsOf: deletionsURL))
    }

    /// The log is small and is the only record, so all of it is kept.
    @discardableResult
    public func addDeletions(_ new: [Deletion]) throws -> [Deletion] {
        let all = try loadDeletions() + new
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        try e.encode(all).write(to: deletionsURL, options: .atomic)
        return all
    }
}
