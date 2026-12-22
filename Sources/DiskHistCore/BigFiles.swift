import Foundation

/// How many files are listed for a directory.
public let bigFileLimit = 20

public struct BigFile: Codable, Sendable, Equatable {
    /// Relative to the root.
    public var path: String
    public var size: Int64

    public init(path: String, size: Int64) {
        self.path = path
        self.size = size
    }
}

/// The biggest files under each recorded directory, biggest first.
public typealias BigFiles = [String: [BigFile]]

/// Whether a file of this size would make `list`.
func qualifies(_ size: Int64, _ list: [BigFile]) -> Bool {
    size > 0 && (list.count < bigFileLimit || size > list[list.count - 1].size)
}

/// Puts a file in its place in a list kept biggest first and no longer than the limit.
func insert(_ file: BigFile, into list: inout [BigFile]) {
    var low = 0, high = list.count
    while low < high {
        let mid = (low + high) / 2
        if list[mid].size >= file.size { low = mid + 1 } else { high = mid }
    }
    list.insert(file, at: low)
    if list.count > bigFileLimit { list.removeLast() }
}

/// The lists after the directory `path` (not the root) was scanned again; `found`
/// has paths relative to it, and is empty if it's gone.
public func replacing(_ path: String, in files: BigFiles, with found: BigFiles) -> BigFiles {
    let prefix = path + "/"
    func inside(_ p: String) -> Bool { p == path || p.hasPrefix(prefix) }
    var result = files.filter { !inside($0.key) }
    for (dir, list) in found {
        result[dir.isEmpty ? path : prefix + dir] = list.map { BigFile(path: prefix + $0.path, size: $0.size) }
    }
    var above = path
    repeat {
        above = parent(above)
        guard let old = files[above] else { continue }
        var list = old.filter { !$0.path.hasPrefix(prefix) }
        // Anything smaller than the last of a full list might be outranked by a
        // file that never made it, so leave those out.
        let cutoff = old.count < bigFileLimit ? 0 : old[old.count - 1].size
        for file in result[path] ?? [] where file.size >= cutoff && qualifies(file.size, list) {
            insert(file, into: &list)
        }
        result[above] = list
    } while !above.isEmpty
    return result
}
