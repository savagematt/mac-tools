// What to press next on the Bluetooth page of System Settings. macOS lets only its
// own software forget a Low Energy device, so MacTools works those buttons instead.
import CoreGraphics

/// Something on screen, as Accessibility describes it.
public struct ScreenItem: Equatable, Sendable {
    public var role: String
    /// Its title, value and description. A button's include those of what's inside it.
    public var texts: [String]
    public var frame: CGRect

    public init(role: String, texts: [String], frame: CGRect) {
        self.role = role
        self.texts = texts
        self.frame = frame
    }

    var pressable: Bool { ["AXButton", "AXMenuItem", "AXMenuButton"].contains(role) }
    func says(_ label: String) -> Bool { texts.contains(label) }
}

/// The page's wording, in the Mac's language.
public struct PageLabels: Sendable {
    public var forgetThisDevice = "Forget This Device…"
    /// The same, in the menu from right-clicking a device.
    public var forget = "Forget…"
    public var forgetDevice = "Forget Device"
    /// "%@" stands for the device.
    public var question = "Are you sure you want to forget “%@”?"
    public var cancel = "Cancel"
    public var done = "Done"
    public var connect = "Connect"
    public init() {}
}

/// Numbers are places in the list of items.
public enum PageStep: Equatable, Sendable {
    /// Confirms forgetting the right device. The last step.
    case confirm(Int)
    /// "Forget This Device…"
    case choose(Int)
    /// The button that shows a device's details.
    case details(Int)
    /// The device's name, for its menu, where its row has no button.
    case menu(Int)
    /// Backs out of a dialog about another device.
    case cancel(Int)
    /// Closes the details of another device.
    case close(Int)
    case missing(String)
}

/// `wrongDevice` is whether the details on show turned out to be another device's.
/// `byMenu` is to right-click the device, instead of opening its details.
public func forgetStep(_ items: [ScreenItem], name: String, labels: PageLabels, wrongDevice: Bool = false,
                       byMenu: Bool = false) -> PageStep {
    func button(_ label: String) -> Int? { items.firstIndex { $0.pressable && $0.says(label) } }

    if let confirm = button(labels.forgetDevice) {
        // Never confirm without seeing the name in the question.
        let question = labels.question.replacingOccurrences(of: "%@", with: name)
        if items.contains(where: { $0.texts.contains { $0.contains(question) } }) { return .confirm(confirm) }
        return button(labels.cancel).map(PageStep.cancel) ?? .missing("the question isn’t about \(name), and there’s no Cancel button")
    }
    if let forget = button(labels.forgetThisDevice) {
        guard wrongDevice else { return .choose(forget) }
        return button(labels.done).map(PageStep.close) ?? .missing("another device’s details are open, and there’s no Done button")
    }
    // A menu that's open. If it's another device's, the question will say so.
    if !wrongDevice, let forget = items.firstIndex(where: { $0.role == "AXMenuItem" && $0.says(labels.forget) }) {
        return .choose(forget)
    }
    switch row(items, name) {
    case .one(let text, let button): return byMenu ? .menu(text) : button.map(PageStep.details) ?? .menu(text)
    case .none: return .missing("\(name) isn’t on the page")
    case .several: return .missing("more than one device is called \(name)")
    }
}

/// Ways to get at a device's Connect button, which the page shows only while the
/// pointer is over the row.
public enum ConnectWay: String, CaseIterable, Sendable {
    case menu = "its right-click menu", details = "its details", hover = "pointing at it"
}

public enum ConnectStep: Equatable, Sendable {
    case press(Int)
    /// Do this to the item, to bring up the button.
    case reveal(ConnectWay, Int)
    case missing(String)
}

/// `revealed` is the way just used on this device's row, so that what is open is
/// known to be about it.
public func connectStep(_ items: [ScreenItem], name: String, labels: PageLabels, way: ConnectWay,
                        revealed: Bool = false) -> ConnectStep {
    let names = items.indices.filter { items[$0].role == "AXStaticText" && items[$0].says(name) }
    if revealed, way == .menu, let i = items.firstIndex(where: { $0.role == "AXMenuItem" && $0.says(labels.connect) }) { return .press(i) }
    // The details have the button that forgets.
    let detailsOpen = items.contains { $0.role == "AXButton" && $0.says(labels.forgetThisDevice) }
    if revealed, way == .details, detailsOpen,
       let i = items.firstIndex(where: { $0.role == "AXButton" && $0.says(labels.connect) }) { return .press(i) }
    // A leftover entry can be on the page as well as the controller nearby, which is lower.
    guard let text = names.max(by: { items[$0].frame.midY < items[$1].frame.midY }) else { return .missing("\(name) isn’t on the page") }
    func level(_ i: Int) -> Bool {
        names.contains { items[i].frame.minY <= items[$0].frame.midY && items[$0].frame.midY <= items[i].frame.maxY }
    }
    if let i = items.indices.first(where: { items[$0].role == "AXButton" && items[$0].says(labels.connect) && level($0) }) { return .press(i) }
    if revealed { return .missing("no Connect in \(way.rawValue)") }
    if way == .details {
        let y = items[text].frame.midY
        let button = items.indices.filter {
            items[$0].role == "AXButton" && items[$0].frame.minX >= items[text].frame.minX && items[$0].frame.minY <= y && y <= items[$0].frame.maxY
        }.max { items[$0].frame.minX < items[$1].frame.minX }
        return button.map { .reveal(.details, $0) } ?? .missing("\(name) has no details button")
    }
    return .reveal(way, text)
}

/// What the page says on a device's row, such as "Not Connected", for the log.
public func rowText(_ items: [ScreenItem], name: String) -> String {
    let names = items.filter { $0.role == "AXStaticText" && $0.says(name) }
    guard !names.isEmpty else { return "not on the page" }
    // The state is on a line of its own below the name.
    let near = items.filter { i in
        ["AXStaticText", "AXButton"].contains(i.role) && !i.texts.isEmpty
            && names.contains { abs(i.frame.midY - $0.frame.midY) < 25 }
    }
    return near.map { ($0.role == "AXButton" ? "button " : "") + $0.texts.joined(separator: " / ") }.joined(separator: ", ")
}

/// Whether to go on waiting after pressing Connect `seconds` ago. When it works it
/// takes about a second, and up to four to be on every list. `unseen` is how long
/// the device has been off the page.
public func keepWaiting(offered: Bool, unseen: Double, seconds: Double) -> Bool {
    // The button takes a moment to go.
    if offered { return seconds < 4 }
    return unseen < 10 && seconds < 20
}

private enum Row {
    case none, several
    case one(text: Int, button: Int?)
}

/// A device's name, and the rightmost button level with it.
private func row(_ items: [ScreenItem], _ name: String) -> Row {
    let names = items.indices.filter { items[$0].role == "AXStaticText" && items[$0].says(name) }
    guard let text = names.first else { return .none }
    // One row's name can be there twice, at the same height.
    let y = items[text].frame.midY
    guard names.allSatisfy({ abs(items[$0].frame.midY - y) < 5 }) else { return .several }
    let buttons = items.indices.filter {
        let f = items[$0].frame
        return items[$0].pressable && f.minY <= y && y <= f.maxY && f.minX >= items[text].frame.minX
    }
    return .one(text: text, button: buttons.max { items[$0].frame.minX < items[$1].frame.minX })
}
