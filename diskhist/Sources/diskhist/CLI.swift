import DiskHistCore
import Foundation

let usage = """
usage: diskhist                open the window
       diskhist show [--min 10GB] [--since 7d|yyyy-MM-dd]
       diskhist scan [--if-due]
       diskhist history <directory>
       diskhist list

show     tree of the latest snapshot, with changes since the previous one
         (or since a number of days ago, or a date)
scan     take today's snapshot now; --if-due skips it if there already is one
history  one directory's size in every snapshot
list     the snapshots, with total and free space
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("diskhist: \(message)\n".utf8))
    exit(1)
}

struct CLI {
    let settings = Settings.current()
    var store: Store { settings.store }
    var args: [String]

    /// Removes `name value` from the arguments and returns the value.
    mutating func option(_ name: String) -> String? {
        guard let i = args.firstIndex(of: name) else { return nil }
        guard i + 1 < args.count else { fail("\(name) needs a value") }
        let value = args[i + 1]
        args.removeSubrange(i...(i + 1))
        return value
    }

    func noMoreArguments() {
        if !args.isEmpty { fail("unexpected \(args.joined(separator: " "))\n\(usage)") }
    }

    mutating func run() throws {
        let command = args.first.map { $0.hasPrefix("--min") || $0.hasPrefix("--since") ? "show" : args.removeFirst() } ?? "show"
        switch command {
        case "help", "--help", "-h":
            print(usage)
        case "show":
            let text = option("--min") ?? "10GB"
            guard let min = parseSize(text) else { fail("bad size \(text): use e.g. 10GB or 500MB") }
            let since = option("--since")
            noMoreArguments()
            try show(min: min, since: since)
        case "scan":
            let ifDue = args.contains("--if-due")
            args.removeAll { $0 == "--if-due" }
            noMoreArguments()
            if ifDue && store.days().contains(day(of: Date())) { return }
            let s = try settings.takeSnapshot()
            print("\(s.day): scanned \(format(s.total)) in \(Int(Date().timeIntervalSince(s.taken)))s, "
                + "\(s.unreadableCount) unreadable")
        case "history":
            guard args.count == 1 else { fail(usage) }
            try history(args[0])
        case "list":
            noMoreArguments()
            for d in store.days() {
                let s = try store.load(d)
                print("\(d)  scanned \(format(s.total)), \(format(s.volumeFree)) free")
            }
        default:
            fail("unknown command \(command)\n\(usage)")
        }
    }

    func latestSnapshot() throws -> Snapshot {
        guard let d = store.days().last else { fail("no snapshots yet: run `diskhist scan`") }
        return try store.load(d)
    }

    func baseline(_ since: String?, latest: Snapshot) throws -> Snapshot? {
        var target = since
        if let since {
            if since.hasSuffix("d"), let n = Int(since.dropLast()) {
                target = day(n, before: latest.taken)
            } else if date(ofDay: since) == nil {
                fail("--since takes a number of days (7d) or a date (yyyy-MM-dd)")
            }
        }
        guard let d = baselineDay(store.days(), latest: latest.day, target: target) else { return nil }
        let old = try store.load(d)
        return old.root == latest.root ? old : nil
    }

    func show(min: Int64, since: String?) throws {
        let s = try latestSnapshot()
        let old = try baseline(since, latest: s)
        print("\(s.day)" + (old.map { ", changes since \($0.day)" } ?? "")
            + ": \(format(s.volumeFree)) free of \(format(s.volumeSize))\n")
        if min < s.floor { print("(only directories over \(format(s.floor)) are recorded)\n") }
        for line in tree(s, min: min, since: old) { print(line) }
        let unseen = s.volumeSize - s.volumeFree - s.total
        if s.root == Settings.defaultRoot && unseen > 0 {
            print("\n\(format(unseen)) in use is outside the scan: macOS itself, swap, local")
            print("Time Machine snapshots, and anything unreadable.")
        }
        if s.unreadableCount > 0 {
            print("\(s.unreadableCount) directories or files couldn't be read (see the README).")
        }
    }

    /// Accepts "~/x", "/Users/x" or "/System/Volumes/Data/Users/x".
    func relativePath(_ path: String, in s: Snapshot) -> String {
        var p = ((path as NSString).expandingTildeInPath as NSString).standardizingPath
        if !p.hasPrefix("/") { p = FileManager.default.currentDirectoryPath + "/" + p }
        if p == s.root || p == "/" { return "" }
        if p.hasPrefix(s.root + "/") { return String(p.dropFirst(s.root.count + 1)) }
        return s.root == Settings.defaultRoot ? String(p.dropFirst()) : p
    }

    func history(_ path: String) throws {
        let rel = relativePath(path, in: try latestSnapshot())
        for d in store.days() {
            let s = try store.load(d)
            print("\(d)  \(s.dirs[rel].map(format) ?? "under \(format(s.floor))")")
        }
    }
}
