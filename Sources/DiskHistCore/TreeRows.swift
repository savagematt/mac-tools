/// A directory as listed: flattened, so that the keyboard can walk the list.
public struct TreeRow: Identifiable, Sendable {
    public var id: String { node.path }
    public let node: Node
    public let depth: Int
    public let open: Bool
    /// The size of the directory this one is in; the root's is its own.
    public let parentSize: Int64
}

/// Which directories are open: the big ones, unless opened or closed by hand.
public struct Expansion: Sendable {
    private var toggled: Set<String> = []

    public init() {}

    func isOpen(_ node: Node, in root: Node) -> Bool {
        let big = node.path.isEmpty || node.size > root.size / 4
        return node.children != nil && big != toggled.contains(node.path)
    }

    public mutating func toggle(_ path: String) { toggled.formSymmetricDifference([path]) }

    public func rows(_ root: Node) -> [TreeRow] {
        var out: [TreeRow] = []
        func add(_ node: Node, _ depth: Int, in parentSize: Int64) {
            let open = isOpen(node, in: root)
            out.append(TreeRow(node: node, depth: depth, open: open, parentSize: parentSize))
            if open { for child in node.children ?? [] { add(child, depth + 1, in: node.size) } }
        }
        add(root, 0, in: root.size)
        return out
    }

    /// The right arrow: opens a directory, or steps into one already open.
    /// Returns what should be selected.
    public mutating func right(_ selected: String, in root: Node) -> String {
        let rows = rows(root)
        guard let row = rows.first(where: { $0.id == selected }), let first = row.node.children?.first else {
            return selected
        }
        if row.open { return first.path }
        toggle(selected)
        return selected
    }

    /// The left arrow: closes an open directory, or else goes to its parent.
    public mutating func left(_ selected: String, in root: Node) -> String {
        guard let row = rows(root).first(where: { $0.id == selected }) else { return selected }
        if row.open {
            toggle(selected)
            return selected
        }
        return selected.isEmpty ? selected : parent(selected)
    }
}
