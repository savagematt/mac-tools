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
    case connect(Int)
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

public func connectStep(_ items: [ScreenItem], name: String, labels: PageLabels) -> PageStep {
    switch row(items, name) {
    case .none: return .missing("\(name) isn’t on the page")
    case .several: return .missing("more than one device is called \(name)")
    case .one(let text, _):
        let y = items[text].frame.midY
        let connect = items.indices.first {
            items[$0].pressable && items[$0].says(labels.connect) && items[$0].frame.minY <= y && y <= items[$0].frame.maxY
        }
        return connect.map(PageStep.connect) ?? .missing("\(name) has no Connect button")
    }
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
