import Darwin
import Foundation

/// The latest dates among the files anywhere inside a folder.
///
/// APFS only notes a read if the file hasn't been read since it last changed, so
/// `accessed` can be much older than the last real use.
public struct Activity: Sendable, Equatable {
    public var accessed: Date?
    public var modified: Date?
    /// The file with the latest of those dates, relative to the root.
    public var file: String?

    public var latest: Date? { [accessed, modified].compactMap { $0 }.max() }

    mutating func add(_ other: Activity) {
        if let d = other.latest, d > (latest ?? .distantPast) { file = other.file }
        accessed = [accessed, other.accessed].compactMap { $0 }.max()
        modified = [modified, other.modified].compactMap { $0 }.max()
    }
}

/// The activity under `root`/`path`, and under each folder inside it that is in
/// `wanted`. Keys, like `path` and `wanted`, are relative to `root`. Only file
/// dates are looked at: listing a folder, as scans do, says nothing about use.
public func activity(root: String, path: String, wanted: Set<String>) throws -> [String: Activity] {
    // Looking into a cloud folder must not download it.
    setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                   IOPOL_MATERIALIZE_DATALESS_FILES_OFF)

    let start = path.isEmpty ? root : root + "/" + path
    var top = stat()
    guard stat(start, &top) == 0, top.st_mode & S_IFMT == S_IFDIR else {
        throw ScanError(description: "\(start) is not a readable directory")
    }
    guard let cStart = strdup(start) else { throw ScanError(description: "out of memory") }
    defer { free(cStart) }
    var argv: [UnsafeMutablePointer<CChar>?] = [cStart, nil]
    guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else {
        throw ScanError(description: "can't open \(start): \(String(cString: strerror(errno)))")
    }
    defer { fts_close(fts) }

    let prefix = root.hasSuffix("/") ? root.utf8.count : root.utf8.count + 1
    func relative(_ e: UnsafeMutablePointer<FTSENT>) -> String {
        let full = String(cString: e.pointee.fts_path)
        return full.utf8.count <= prefix ? "" : String(decoding: full.utf8.dropFirst(prefix), as: UTF8.self)
    }
    func date(_ t: timespec) -> Date {
        Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_nsec) / 1e9)
    }

    var result: [String: Activity] = [:]
    var stack: [Activity] = []  // the directories being walked
    func close(_ e: UnsafeMutablePointer<FTSENT>) {
        let done = stack.removeLast()
        if stack.isEmpty {
            result[path] = done
        } else {
            let p = relative(e)
            if wanted.contains(p) { result[p] = done }
            stack[stack.count - 1].add(done)
        }
    }

    while let e = fts_read(fts) {
        switch Int32(e.pointee.fts_info) {
        case FTS_D: stack.append(Activity())
        case FTS_DP, FTS_DNR: close(e)
        case FTS_F:
            guard !stack.isEmpty, let s = e.pointee.fts_statp else { continue }
            var file = Activity(accessed: date(s.pointee.st_atimespec), modified: date(s.pointee.st_mtimespec))
            // Naming every file would be slow, so only one that's newer.
            if file.latest! > (stack[stack.count - 1].latest ?? .distantPast) { file.file = relative(e) }
            stack[stack.count - 1].add(file)
        default: break
        }
    }
    return result
}
