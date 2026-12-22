import Darwin
import Foundation

public struct ScanResult {
    /// Directories of at least `floor` bytes, by path relative to the root ("" is the root).
    public var dirs: [String: Int64] = [:]
    public var total: Int64 = 0
    /// The biggest files under each directory in `dirs`.
    public var files: BigFiles = [:]
    /// Relative paths of directories and files that couldn't be read.
    public var unreadable: [String] = []
}

/// How far a scan has got.
public struct ScanProgress: Sendable, Equatable {
    public var items = 0
    public var bytes: Int64 = 0
    /// The directory being read, relative to the root.
    public var path = ""

    public init() {}
}

public struct ScanError: Error, CustomStringConvertible {
    public let description: String
}

/// Adds up the space allocated under `root`, without following symlinks or
/// crossing into other volumes. Hard-linked files are counted once.
public func scan(root: String, floor: Int64,
                 progress: ((ScanProgress) -> Void)? = nil) throws -> ScanResult {
    // Looking into an iCloud (or other cloud) folder must not download it.
    setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                   IOPOL_MATERIALIZE_DATALESS_FILES_OFF)

    var rootStat = stat()
    guard stat(root, &rootStat) == 0, rootStat.st_mode & S_IFMT == S_IFDIR else {
        throw ScanError(description: "\(root) is not a readable directory")
    }
    guard let cRoot = strdup(root) else { throw ScanError(description: "out of memory") }
    defer { free(cRoot) }
    var argv: [UnsafeMutablePointer<CChar>?] = [cRoot, nil]
    guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else {
        throw ScanError(description: "can't open \(root): \(String(cString: strerror(errno)))")
    }
    defer { fts_close(fts) }

    var result = ScanResult()
    var sizes: [Int64] = []  // running totals of the directories being walked
    var linked = Set<UInt64>()
    var biggest: [[BigFile]] = []  // alongside `sizes`
    var done = ScanProgress()
    var reported = DispatchTime.now()
    let prefix = root.hasSuffix("/") ? root.utf8.count : root.utf8.count + 1

    func relative(_ e: UnsafeMutablePointer<FTSENT>) -> String {
        let path = String(cString: e.pointee.fts_path)
        return path.utf8.count <= prefix ? "" : String(decoding: path.utf8.dropFirst(prefix), as: UTF8.self)
    }
    func allocated(_ e: UnsafeMutablePointer<FTSENT>) -> Int64 {
        guard let s = e.pointee.fts_statp, s.pointee.st_dev == rootStat.st_dev else { return 0 }
        return Int64(s.pointee.st_blocks) * 512
    }
    func close(_ e: UnsafeMutablePointer<FTSENT>) {
        let size = sizes.removeLast()
        let top = biggest.removeLast()
        if size >= floor || sizes.isEmpty {
            let path = relative(e)
            result.dirs[path] = size
            result.files[path] = top
        }
        if sizes.isEmpty {
            result.total = size
        } else {
            sizes[sizes.count - 1] += size
            for file in top {
                // Biggest first, so once one doesn't make it none of the rest will.
                guard qualifies(file.size, biggest[biggest.count - 1]) else { break }
                insert(file, into: &biggest[biggest.count - 1])
            }
        }
    }

    while let e = fts_read(fts) {
        done.items += 1
        // A few times a second is plenty.
        if let progress, Int32(e.pointee.fts_info) == FTS_D,
           DispatchTime.now().uptimeNanoseconds - reported.uptimeNanoseconds > 200_000_000 {
            reported = .now()
            done.path = relative(e)
            progress(done)
        }
        switch Int32(e.pointee.fts_info) {
        case FTS_D:
            let size = allocated(e)
            sizes.append(size)
            biggest.append([])
            done.bytes += size
        case FTS_DP:
            close(e)
        case FTS_DNR:  // comes instead of FTS_DP
            result.unreadable.append(relative(e))
            close(e)
        case FTS_ERR, FTS_NS:
            result.unreadable.append(relative(e))
        default:
            guard !sizes.isEmpty, let s = e.pointee.fts_statp else { continue }
            if s.pointee.st_nlink > 1, !linked.insert(s.pointee.st_ino).inserted { continue }
            let size = allocated(e)
            sizes[sizes.count - 1] += size
            done.bytes += size
            if qualifies(size, biggest[biggest.count - 1]) {
                insert(BigFile(path: relative(e), size: size), into: &biggest[biggest.count - 1])
            }
        }
    }
    return result
}
