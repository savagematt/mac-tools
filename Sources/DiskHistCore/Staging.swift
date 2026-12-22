import Foundation

public struct StagedItem: Codable, Sendable, Equatable {
    /// The full path.
    public var path: String
    public var size: Int64
    public var isFolder: Bool
}

/// Files and folders picked out to be deleted together. No item is ever inside
/// another, so their sizes add up.
public struct Staging: Codable, Sendable, Equatable {
    private var items: [String: StagedItem] = [:]

    public init() {}

    public var isEmpty: Bool { items.isEmpty }
    public var total: Int64 { items.values.reduce(0) { $0 + $1.size } }

    public func contains(_ path: String) -> Bool { items[path] != nil }

    /// The staged folder that `path` is inside, if any.
    public func folder(containing path: String) -> String? {
        var above = path
        while above.count > 1 {
            above = (above as NSString).deletingLastPathComponent
            if items[above]?.isFolder == true { return above }
        }
        return nil
    }

    /// Does nothing inside a staged folder. A folder takes the place of anything
    /// staged inside it.
    public mutating func stage(_ path: String, size: Int64, isFolder: Bool) {
        guard folder(containing: path) == nil else { return }
        if isFolder { items = items.filter { !$0.key.hasPrefix(path + "/") } }
        items[path] = StagedItem(path: path, size: size, isFolder: isFolder)
    }

    public mutating func unstage(_ path: String) { items[path] = nil }

    /// Biggest first.
    public var list: [StagedItem] {
        items.values.sorted { ($1.size, $0.path) < ($0.size, $1.path) }
    }

    /// Trashes each staged item and unstages the ones that went. One that's
    /// already gone is just unstaged, and one that has changed between file and
    /// folder is left alone. `move` returns where it went. Returns what was
    /// trashed, and why any others are still staged.
    public mutating func trash(at date: Date = Date(),
                               using move: (URL) throws -> URL?) -> (trashed: [Deletion], failures: [String]) {
        var trashed: [Deletion] = []
        var failures: [String] = []
        for item in list {
            do {
                // Doesn't follow symlinks, so a link put where a folder was is left.
                let type = try FileManager.default.attributesOfItem(atPath: item.path)[.type] as? FileAttributeType
                guard (type == .typeDirectory) == item.isFolder else {
                    failures.append("\(item.path) is no longer a \(item.isFolder ? "folder" : "file")")
                    continue
                }
                let went = try move(URL(fileURLWithPath: item.path))
                trashed.append(Deletion(date: date, path: item.path, size: item.size,
                                        trashPath: went?.path, isFolder: item.isFolder))
                unstage(item.path)
            } catch CocoaError.fileReadNoSuchFile {
                unstage(item.path)
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        return (trashed, failures)
    }
}

/// Whether deleting this is out of the question: anything holding the home
/// folder, the folders every account has, and the system's own.
public func isProtected(_ path: String, home: String) -> Bool {
    if path == home || (home + "/").hasPrefix(path + "/") { return true }
    if path.hasPrefix(home + "/") {
        let parts = path.dropFirst(home.count + 1).split(separator: "/")
        // Home's own folders, Library's, and each cloud service's.
        return parts.count == 1 || parts[0] == ".Trash"
            || (parts[0] == "Library" && (parts.count == 2 || (parts.count == 3 && parts[1] == "CloudStorage")))
    }
    return path == "/System" || path.hasPrefix("/System/") || path.split(separator: "/").count < 2
}

/// What to think about before deleting this.
public func deletionWarning(_ path: String, home: String) -> String? {
    if path.contains(".photoslibrary/") { return "Part of a photo library, which this may break." }
    if path.hasPrefix(home + "/Library/CloudStorage/") || path.hasPrefix(home + "/Dropbox/") {
        return "In cloud storage, so this deletes it from your other devices too."
    }
    let data = ["Containers", "Group Containers", "Application Support"]
    if data.contains(where: { path.hasPrefix(home + "/Library/\($0)/") }) {
        return "An app’s own data: the app may lose things or stop working."
    }
    return nil
}

/// The path as Finder shows it: without the data volume's mount point, when the
/// same file can be reached without it. Trashing that way uses the usual Trash.
public func userPath(_ path: String, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String {
    guard path.hasPrefix(Settings.defaultRoot + "/") else { return path }
    let short = String(path.dropFirst(Settings.defaultRoot.count))
    return exists(short) ? short : path
}
