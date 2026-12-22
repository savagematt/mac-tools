import Foundation
import Testing
@testable import DiskHistCore

private func tempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("diskhist-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func write(_ url: URL, bytes: Int) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    // Random, so that the filesystem can't store it as less than its length.
    try Data((0..<bytes).map { _ in UInt8.random(in: 0...255) }).write(to: url)
}

private func snapshot(_ day: String, _ dirs: [String: Int64]) -> Snapshot {
    Snapshot(day: day, taken: Date(timeIntervalSince1970: 0), root: "/r", floor: 1_000_000_000,
             total: dirs[""] ?? 0, volumeSize: 0, volumeFree: 0, unreadableCount: 0, unreadable: [], dirs: dirs)
}

@Test func scanAddsUpNestedDirectories() throws {
    let root = try tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    try write(root.appendingPathComponent("big/inner/a"), bytes: 3_000_000)
    try write(root.appendingPathComponent("big/b"), bytes: 2_000_000)
    try write(root.appendingPathComponent("small/c"), bytes: 1_000)

    let r = try scan(root: root.path, floor: 1_000_000)
    #expect(Set(r.dirs.keys) == ["", "big", "big/inner"])
    #expect(r.dirs["big/inner"]! >= 3_000_000)
    #expect(r.dirs["big"]! >= 5_000_000)
    #expect(r.total >= r.dirs["big"]!)
    #expect(r.total < 5_500_000)
}

@Test func scanCountsHardLinksOnceAndSkipsSymlinks() throws {
    let root = try tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("a/file")
    try write(file, bytes: 2_000_000)
    try FileManager.default.linkItem(at: file, to: root.appendingPathComponent("a/link"))
    try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias"),
                                               withDestinationURL: root.appendingPathComponent("a"))

    let r = try scan(root: root.path, floor: 0)
    #expect(r.total >= 2_000_000 && r.total < 2_500_000)
    #expect(r.dirs["alias"] == nil)
}

@Test func scanReportsUnreadableDirectoriesAndCarriesOn() throws {
    let root = try tempDir()
    let locked = root.appendingPathComponent("locked")
    defer {
        chmod(locked.path, 0o755)
        try? FileManager.default.removeItem(at: root)
    }
    try write(locked.appendingPathComponent("hidden"), bytes: 1_000)
    try write(root.appendingPathComponent("z/after"), bytes: 2_000_000)
    chmod(locked.path, 0)

    let r = try scan(root: root.path, floor: 1_000_000)
    #expect(r.unreadable == ["locked"])
    #expect(r.dirs["z"] != nil)
    #expect(r.total >= 2_000_000)
}

@Test func scanOfAMissingRootFails() {
    #expect(throws: ScanError.self) { try scan(root: "/nonexistent-diskhist", floor: 0) }
}

@Test func treeShowsChangesAndWhatDropped() {
    let old = snapshot("2026-01-01", ["": 50_000_000_000, "a": 20_000_000_000, "gone": 15_000_000_000])
    let new = snapshot("2026-01-02", ["": 60_000_000_000, "a": 25_000_000_000, "a/b": 12_000_000_000,
                                      "little": 2_000_000_000])
    let text = tree(new, min: 10_000_000_000, since: old).joined(separator: "\n")
    #expect(text.contains("a/  (+5.0 GB)"))
    #expect(text.contains("b/  (up from under 1.0 GB)"))
    #expect(!text.contains("little"))
    #expect(text.contains("gone/  15.0 GB -> under 1.0 GB"))
}

@Test func sizesParse() {
    #expect(parseSize("10GB") == 10_000_000_000)
    #expect(parseSize("500 mb") == 500_000_000)
    #expect(parseSize("10") == nil)
    #expect(parseSize("-1GB") == nil)
}

@Test func storeRoundTripsAndKeepsOnePerDay() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Store(dir: dir)
    try store.save(snapshot("2026-01-02", ["": 1]))
    try store.save(snapshot("2026-01-02", ["": 2]))
    try store.save(snapshot("2026-01-01", ["": 3]))
    #expect(store.days() == ["2026-01-01", "2026-01-02"])
    #expect(try store.load("2026-01-02").dirs[""] == 2)
}

@Test func oldSnapshotsThinOut() throws {
    let today = "2026-06-30"
    let now = date(ofDay: today)!
    var kept: [String] = []
    // Thinning after each day's snapshot, as the agent does.
    for back in stride(from: 800, through: 0, by: -1) {
        let d = date(ofDay: today)!.addingTimeInterval(Double(-back) * 86400)
        kept.append(String(ISO8601DateFormatter().string(from: d).prefix(10)))
        let gone = Set(expired(days: kept, today: kept.last!))
        kept.removeAll(where: gone.contains)
    }
    let ages = kept.map { Int(now.timeIntervalSince(date(ofDay: $0)!) / 86400) }
    #expect((0...30).allSatisfy(ages.contains))
    let weekly = ages.filter { $0 > 30 && $0 <= 365 }
    #expect((47...50).contains(weekly.count))
    #expect((14...16).contains(ages.filter { $0 > 365 }.count))
    #expect(expired(days: kept, today: today).isEmpty)
}

@Test func baselinePicksTheRightDay() {
    let days = ["2026-01-01", "2026-01-05", "2026-01-09", "2026-01-10"]
    #expect(baselineDay(days, latest: "2026-01-10", target: nil) == "2026-01-09")
    #expect(baselineDay(days, latest: "2026-01-10", target: "2026-01-07") == "2026-01-05")
    #expect(baselineDay(days, latest: "2026-01-10", target: "2025-01-01") == "2026-01-01")
    #expect(baselineDay(["2026-01-01"], latest: "2026-01-01", target: nil) == nil)
}

@Test func nodesFormABiggestFirstTree() {
    let s = snapshot("2026-01-02", ["": 90, "a": 20, "b": 50, "b/c": 30, "tiny": 1])
    let root = nodes(s, min: 10, since: snapshot("2026-01-01", ["b": 40]))
    #expect(root.children?.map(\.path) == ["b", "a"])
    #expect(root.children?[0].children?.map(\.name) == ["c"])
    #expect(root.children?[0].before == 40)
}

@Test func scanReportsProgressAndSnapshotsNoteTheTime() throws {
    let root = try tempDir(), data = try tempDir()
    defer {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: data)
    }
    for i in 0..<50 { try write(root.appendingPathComponent("d\(i)/f"), bytes: 1_000) }

    var seen: [ScanProgress] = []
    let r = try scan(root: root.path, floor: 0) { seen.append($0) }
    #expect(seen.allSatisfy { $0.bytes <= r.total })

    let store = Store(dir: data)
    let taken = try Settings(root: root.path, store: store, floor: 0).takeSnapshot()
    #expect(taken.seconds != nil)
    #expect(try store.load(taken.day).seconds == taken.seconds)
}

@Test func oldSnapshotsWithoutATimeStillLoad() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Store(dir: dir)
    try store.save(snapshot("2026-01-01", ["": 1]))
    #expect(try store.load("2026-01-01").seconds == nil)
}

@Test func progressAndDurationsRead() {
    #expect(fraction(50, of: 100) == 0.5)
    #expect(fraction(200, of: 100) == 0.99)
    #expect(fraction(5, of: 0) == 0)
    #expect(formatDuration(45) == "45 s")
    #expect(formatDuration(250) == "4 min 10 s")
    #expect(formatDuration(3900) == "1 h 5 min")
}

@Test func arrowsOpenCloseAndMoveBetweenLevels() {
    let root = nodes(snapshot("2026-01-01", ["": 100, "a": 60, "a/b": 50, "c": 10, "c/d": 5]), min: 1, since: nil)
    var e = Expansion()
    // Big directories start open.
    #expect(e.rows(root).map(\.id) == ["", "a", "a/b", "c"])

    #expect(e.right("c", in: root) == "c")
    #expect(e.rows(root).map(\.id) == ["", "a", "a/b", "c", "c/d"])
    #expect(e.right("c", in: root) == "c/d")
    #expect(e.right("c/d", in: root) == "c/d")

    #expect(e.left("c/d", in: root) == "c")
    #expect(e.left("c", in: root) == "c")
    #expect(e.rows(root).map(\.id) == ["", "a", "a/b", "c"])
    #expect(e.left("c", in: root) == "")
    #expect(e.left("", in: root) == "")
    #expect(e.rows(root).map(\.id) == [""])
    #expect(e.left("", in: root) == "")
}

@Test func rowsKnowTheirParentsSize() {
    let root = nodes(snapshot("2026-01-01", ["": 100, "a": 60, "a/b": 30]), min: 1, since: nil)
    #expect(Expansion().rows(root).map(\.parentSize) == [100, 100, 60])
    #expect(percent(30, of: 60) == "50%")
    #expect(percent(1, of: 1000) == "<1%")
    #expect(percent(997, of: 1000) == "99%")
    #expect(percent(5, of: 5) == "100%")
    #expect(percent(0, of: 0) == "0%")
}

@Test func replacingADirectoryAdjustsItsParents() {
    var old = snapshot("2026-01-01", ["": 100, "a": 60, "a/b": 40, "a/b/c": 20, "ab": 30])
    old.floor = 10
    old.total = 100
    var found = ScanResult()
    found.total = 15
    found.dirs = ["": 15, "d": 12, "tiny": 1]
    let new = old.replacing("a/b", with: found)
    #expect(new.dirs == ["": 75, "a": 35, "a/b": 15, "a/b/d": 12, "ab": 30])
    #expect(new.total == 75)

    let gone = old.replacing("a/b", with: nil)
    #expect(gone.dirs == ["": 60, "a": 20, "ab": 30])
}

@Test func rescanningUpdatesTodayButNotEarlierDays() throws {
    let root = try tempDir(), data = try tempDir()
    defer {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: data)
    }
    try write(root.appendingPathComponent("a/b/big"), bytes: 3_000_000)
    try write(root.appendingPathComponent("other/f"), bytes: 2_000_000)
    let settings = Settings(root: root.path, store: Store(dir: data), floor: 1_000_000)
    var first = try settings.takeSnapshot()
    // Pretend it was taken on an earlier day.
    try settings.store.remove(first.day)
    first.day = "2026-01-01"
    try settings.store.save(first)

    try FileManager.default.removeItem(at: root.appendingPathComponent("a/b/big"))
    let after = try settings.rescan("a")
    #expect(after.basedOn == "2026-01-01")
    #expect(after.dirs["a"] == nil && after.dirs["a/b"] == nil)
    #expect(after.dirs["other"] == first.dirs["other"])
    #expect(after.total <= first.total - 3_000_000)
    #expect(try settings.store.load("2026-01-01").dirs == first.dirs)
    #expect(!settings.scannedToday())

    try settings.takeSnapshot()
    #expect(settings.scannedToday())
    try FileManager.default.removeItem(at: root.appendingPathComponent("other"))
    let again = try settings.rescan("other")
    #expect(again.basedOn == nil && again.dirs["other"] == nil)
    #expect(settings.scannedToday())
}

@Test func rescanningAnUnreadableDirectoryChangesNothing() throws {
    let root = try tempDir(), data = try tempDir()
    let locked = root.appendingPathComponent("locked")
    defer {
        chmod(locked.path, 0o755)
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: data)
    }
    try write(locked.appendingPathComponent("f"), bytes: 2_000_000)
    let settings = Settings(root: root.path, store: Store(dir: data), floor: 1_000_000)
    let before = try settings.takeSnapshot()
    chmod(locked.path, 0)
    #expect(throws: ScanError.self) { try settings.rescan("locked") }
    #expect(try settings.store.load(before.day).dirs == before.dirs)
}

@Test func scanListsTheBiggestFilesUnderEachDirectory() throws {
    let root = try tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    // 25 files, each a block bigger than the last, split between two folders.
    for i in 1...25 {
        try write(root.appendingPathComponent("\(i % 2 == 0 ? "even" : "odd/deep")/f\(i)"), bytes: i * 16_384)
    }
    let r = try scan(root: root.path, floor: 0)
    #expect(r.files[""]!.map { ($0.path as NSString).lastPathComponent } == (6...25).reversed().map { "f\($0)" })
    #expect(r.files["even"]!.count == 12)
    #expect(r.files["odd"]!.first?.path == "odd/deep/f25")
}

@Test func rescanningAFolderUpdatesTheFileListsAboveIt() {
    let full = (1...bigFileLimit).map { BigFile(path: $0 == 1 ? "a/old" : "b/\($0)", size: Int64(1000 - $0)) }
    let files: BigFiles = ["": full, "a": [BigFile(path: "a/old", size: 999)], "b": []]
    let new = replacing("a", in: files, with: ["": [BigFile(path: "huge", size: 5000), BigFile(path: "small", size: 5)]])
    #expect(new["a"]?.map(\.path) == ["a/huge", "a/small"])
    #expect(new[""]?.first?.path == "a/huge")
    // "small" can't be ranked against files that were never listed.
    #expect(new[""]?.contains { $0.path == "a/small" || $0.path == "a/old" } == false)
    #expect(new[""]?.count == bigFileLimit)

    let gone = replacing("a", in: files, with: [:])
    #expect(gone["a"] == nil && gone[""]?.count == bigFileLimit - 1)
}

@Test func stagingAndTrashing() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = dir.appendingPathComponent("folder")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let inner = folder.appendingPathComponent("inner").path
    let stays = dir.appendingPathComponent("stays").path
    let changed = dir.appendingPathComponent("changed").path
    let link = dir.appendingPathComponent("link").path
    for path in [inner, stays, changed] { try Data("a".utf8).write(to: URL(fileURLWithPath: path)) }
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: folder.path)

    var staging = Staging()
    staging.stage(inner, size: 2, isFolder: false)
    staging.stage(folder.path, size: 10, isFolder: true)
    // The folder takes in what was inside it.
    #expect(!staging.contains(inner))
    staging.stage(inner, size: 2, isFolder: false)
    #expect(!staging.contains(inner))
    #expect(staging.folder(containing: inner) == folder.path)
    staging.stage(stays, size: 3, isFolder: false)
    staging.stage(changed, size: 1, isFolder: true)
    staging.stage(link, size: 1, isFolder: true)
    staging.stage(dir.appendingPathComponent("missing").path, size: 4, isFolder: false)
    #expect(staging.total == 19)

    let store = Store(dir: dir.appendingPathComponent("store"))
    try store.saveStaging(staging)
    #expect(store.loadStaging() == staging)

    struct Refused: Error {}
    var moved: [String] = []
    let result = staging.trash { url in
        if url.path == stays { throw Refused() }
        moved.append(url.path)
        return URL(fileURLWithPath: "/trash/folder")
    }
    #expect(moved == [folder.path])
    #expect(result.failures.count == 3)
    #expect(result.trashed.map(\.path) == [folder.path])
    #expect(result.trashed.first?.isFolder == true)
    #expect(Set(staging.list.map(\.path)) == [stays, changed, link])

    staging.unstage(stays)
    #expect(!staging.contains(stays))
}

@Test func someThingsCannotBeDeleted() {
    let home = "/Users/a"
    for path in ["/", "/Users", home, "/Applications", "/System/Volumes/Data", "/System/Library/x",
                 "\(home)/Documents", "\(home)/Library", "\(home)/Library/Group Containers",
                 "\(home)/Library/CloudStorage/Dropbox", "\(home)/.Trash/x"] {
        #expect(isProtected(path, home: home), "\(path)")
    }
    for path in ["\(home)/.gradle/.gradle_bak", "\(home)/Library/Caches/x",
                 "\(home)/Library/CloudStorage/Dropbox/minecraft", "/Applications/x.app"] {
        #expect(!isProtected(path, home: home), "\(path)")
    }
    #expect(deletionWarning("\(home)/Library/Group Containers/x", home: home) != nil)
    #expect(deletionWarning("\(home)/Library/CloudStorage/Dropbox/x", home: home) != nil)
    #expect(deletionWarning("\(home)/.gradle/x", home: home) == nil)
}

@Test func userPathDropsTheDataVolume() {
    #expect(userPath("/System/Volumes/Data/Users/a", exists: { _ in true }) == "/Users/a")
    #expect(userPath("/System/Volumes/Data/only", exists: { _ in false }) == "/System/Volumes/Data/only")
    #expect(userPath("/tmp/a", exists: { _ in true }) == "/tmp/a")
}

@Test func deletionLogGrowsAndIsNotOverwritten() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Store(dir: dir)
    #expect(try store.loadDeletions().isEmpty)

    let first = Deletion(date: Date(timeIntervalSince1970: 1_000), path: "/a", size: 1, trashPath: nil)
    let second = Deletion(date: Date(timeIntervalSince1970: 2_000), path: "/b", size: 2, trashPath: "/t/b", isFolder: true)
    try store.addDeletions([first])
    try store.addDeletions([second])
    #expect(try store.loadDeletions() == [first, second])

    let log = dir.appendingPathComponent("deletions.json")
    try Data("broken".utf8).write(to: log)
    #expect(throws: (any Error).self) { try store.addDeletions([first]) }
    #expect(try Data(contentsOf: log) == Data("broken".utf8))
}

@Test func activityIsTheLatestOfTheFilesInside() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("a/b/c"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("a/empty"), withIntermediateDirectories: true)
    func make(_ name: String, accessed: Int, modified: Int) throws {
        let path = dir.appendingPathComponent(name).path
        try Data("x".utf8).write(to: URL(fileURLWithPath: path))
        var times = [timeval(tv_sec: accessed, tv_usec: 0), timeval(tv_sec: modified, tv_usec: 0)]
        #expect(utimes(path, &times) == 0)
    }
    try make("a/old", accessed: 1_000, modified: 500)
    try make("a/b/read", accessed: 9_000, modified: 100)
    try make("a/b/c/written", accessed: 200, modified: 5_000)

    let found = try activity(root: dir.path, path: "a", wanted: ["a/b", "a/empty"])
    func at(_ t: Double) -> Date { Date(timeIntervalSince1970: t) }
    #expect(Set(found.keys) == ["a", "a/b", "a/empty"])
    #expect(found["a"] == Activity(accessed: at(9_000), modified: at(5_000), file: "a/b/read"))
    #expect(found["a/b"] == found["a"])
    #expect(found["a/empty"] == Activity())
}
