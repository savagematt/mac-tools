import Foundation

/// Files picked out to be deleted later, by full path, with their sizes.
public struct Marks: Codable, Sendable, Equatable {
    public private(set) var files: [String: Int64] = [:]

    public init() {}

    public var isEmpty: Bool { files.isEmpty }

    public func contains(_ path: String) -> Bool { files[path] != nil }

    public mutating func toggle(_ path: String, size: Int64) {
        files[path] = files[path] == nil ? size : nil
    }

    public mutating func unmark(_ path: String) { files[path] = nil }

    /// Biggest first.
    public var list: [BigFile] {
        files.map { BigFile(path: $0.key, size: $0.value) }
            .sorted { ($1.size, $0.path) < ($0.size, $1.path) }
    }

    /// Trashes each marked file and unmarks the ones that went. A file that's
    /// already gone is just unmarked, and a directory now at a marked path is
    /// left alone. Returns why any others are still marked.
    public mutating func trash(using move: (URL) throws -> Void) -> [String] {
        var failures: [String] = []
        for file in list {
            var isDirectory: ObjCBool = false
            if !FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory) {
                unmark(file.path)
            } else if isDirectory.boolValue {
                failures.append("\(file.path) is now a folder")
            } else {
                do {
                    try move(URL(fileURLWithPath: file.path))
                    unmark(file.path)
                } catch {
                    failures.append(error.localizedDescription)
                }
            }
        }
        return failures
    }
}

/// The path as Finder shows it: without the data volume's mount point, when the
/// same file can be reached without it. Trashing that way uses the usual Trash.
public func userPath(_ path: String, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String {
    guard path.hasPrefix(Settings.defaultRoot + "/") else { return path }
    let short = String(path.dropFirst(Settings.defaultRoot.count))
    return exists(short) ? short : path
}
