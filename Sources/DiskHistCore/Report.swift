import Foundation

/// Decimal units, as Finder shows them.
public func format(_ bytes: Int64) -> String {
    let b = Double(abs(bytes)), sign = bytes < 0 ? "-" : ""
    if b >= 1e12 { return sign + String(format: "%.2f TB", b / 1e12) }
    if b >= 1e9 { return sign + String(format: "%.1f GB", b / 1e9) }
    return sign + String(format: "%.0f MB", b / 1e6)
}

/// "45 s", "4 min 10 s", "1 h 5 min".
public func formatDuration(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    if s < 60 { return "\(s) s" }
    if s < 3600 { return "\(s / 60) min \(s % 60) s" }
    return "\(s / 3600) h \(s % 3600 / 60) min"
}

/// "42%", "<1%": how much of `whole` is `part`.
public func percent(_ part: Int64, of whole: Int64) -> String {
    guard whole > 0, part > 0 else { return "0%" }
    let p = Double(part) / Double(whole) * 100
    if p < 1 { return "<1%" }
    // Only the whole thing is 100%.
    return "\(part < whole ? min(99, Int(p.rounded())) : Int(p.rounded()))%"
}

/// How much of a scan is done, from 0 to 0.99, given the bytes we expect.
public func fraction(_ done: Int64, of expected: Int64) -> Double {
    expected > 0 ? min(0.99, max(0, Double(done) / Double(expected))) : 0
}

/// "10GB", "500 MB", "1.5tb" -> bytes.
public func parseSize(_ text: String) -> Int64? {
    let t = text.uppercased().replacingOccurrences(of: " ", with: "")
    for (suffix, scale) in [("TB", 1e12), ("GB", 1e9), ("MB", 1e6)] where t.hasSuffix(suffix) {
        guard let n = Double(t.dropLast(2)), n >= 0, n * scale < 9e18 else { return nil }
        return Int64(n * scale)
    }
    return nil
}

public func parent(_ path: String) -> String {
    path.lastIndex(of: "/").map { String(path[..<$0]) } ?? ""
}

/// How `path` changed since `old`, or "" if it barely did.
private func change(_ path: String, _ now: Int64, since old: Snapshot) -> String {
    guard let before = old.dirs[path] else { return "up from under \(format(old.floor))" }
    let d = now - before
    return abs(d) < 50_000_000 ? "" : (d > 0 ? "+" : "") + format(d)
}

/// A tree of the directories of at least `min` bytes, biggest first, with the
/// change since `old`.
public func tree(_ s: Snapshot, min: Int64, since old: Snapshot?) -> [String] {
    var children: [String: [String]] = [:]
    for (path, size) in s.dirs where !path.isEmpty && size >= min {
        children[parent(path), default: []].append(path)
    }
    var lines: [String] = []
    func pad(_ t: String, _ width: Int) -> String { String(repeating: " ", count: max(0, width - t.count)) + t }
    func add(_ path: String, _ depth: Int) {
        let size = s.dirs[path] ?? 0
        let name = path.isEmpty ? s.root : (path as NSString).lastPathComponent + "/"
        var line = pad(format(size), 9) + "  " + String(repeating: "  ", count: depth) + name
        if let old {
            let c = change(path, size, since: old)
            if !c.isEmpty { line += "  (\(c))" }
        }
        lines.append(line)
        let sorted = (children[path] ?? []).sorted { (s.dirs[$0]!, $1) > (s.dirs[$1]!, $0) }
        for child in sorted { add(child, depth + 1) }
    }
    add("", 0)

    if let old {
        let dropped = old.dirs.filter { !$0.key.isEmpty && $0.value >= min && (s.dirs[$0.key] ?? 0) < min }
            .sorted { $0.value > $1.value }
        if !dropped.isEmpty {
            lines.append("")
            lines.append("No longer over \(format(min)):")
            for (path, before) in dropped {
                let now = s.dirs[path].map(format) ?? "under \(format(s.floor))"
                lines.append("  \(path)/  \(format(before)) -> \(now)")
            }
        }
    }
    return lines
}
