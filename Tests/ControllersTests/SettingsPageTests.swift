import CoreGraphics
import Testing
@testable import Controllers

private func item(_ role: String, _ text: String, x: Double = 0, y: Double = 0, w: Double = 100, h: Double = 20) -> ScreenItem {
    ScreenItem(role: role, texts: [text], frame: CGRect(x: x, y: y, width: w, height: h))
}
private let labels = PageLabels()
private let list = [
    item("AXStaticText", "Blue XBox", x: 50, y: 100), item("AXStaticText", "Not Connected", x: 50, y: 120),
    item("AXButton", "Info", x: 400, y: 105, w: 20),
    item("AXStaticText", "Red XBox", x: 50, y: 160), item("AXButton", "Info", x: 400, y: 165, w: 20),
    item("AXStaticText", "Xbox Wireless Controller", x: 50, y: 300), item("AXButton", "Connect", x: 380, y: 300, w: 60),
]

@Test func opensTheDetailsOfTheRightRow() {
    #expect(forgetStep(list, name: "Blue XBox", labels: labels) == .details(2))
    #expect(forgetStep(list, name: "Red XBox", labels: labels) == .details(4))
    #expect(forgetStep([list[0]], name: "Blue XBox", labels: labels) == .menu(0))
    #expect(forgetStep(list, name: "Green", labels: labels) == .missing("Green isn’t on the page"))
    let twins = list + [item("AXStaticText", "Blue XBox", x: 50, y: 500)]
    #expect(forgetStep(twins, name: "Blue XBox", labels: labels) == .missing("more than one device is called Blue XBox"))
}

@Test func forgetsOnlyTheDeviceInTheQuestion() {
    let details = list + [item("AXButton", "Forget This Device…"), item("AXButton", "Done")]
    #expect(forgetStep(details, name: "Blue XBox", labels: labels) == .choose(7))
    #expect(forgetStep(details, name: "Blue XBox", labels: labels, wrongDevice: true) == .close(8))

    func asking(_ name: String) -> [ScreenItem] {
        details + [item("AXStaticText", "Are you sure you want to forget “\(name)”?"),
                   item("AXButton", "Cancel"), item("AXButton", "Forget Device")]
    }
    #expect(forgetStep(asking("Blue XBox"), name: "Blue XBox", labels: labels) == .confirm(11))
    #expect(forgetStep(asking("Red XBox"), name: "Blue XBox", labels: labels) == .cancel(10))
    #expect(forgetStep(asking("Blue XBox 2"), name: "Blue XBox", labels: labels) == .cancel(10))
}

@Test func connectsTheRightRow() {
    #expect(connectStep(list, name: "Xbox Wireless Controller", labels: labels) == .connect(6))
    #expect(connectStep(list, name: "Blue XBox", labels: labels) == .missing("Blue XBox has no Connect button"))
}

@Test func forgetsFromTheRightClickMenu() {
    #expect(forgetStep(list, name: "Red XBox", labels: labels, byMenu: true) == .menu(3))
    let menu = list + [item("AXMenuItem", "Connect"), item("AXMenuItem", "Forget…")]
    #expect(forgetStep(menu, name: "Red XBox", labels: labels, byMenu: true) == .choose(8))
}

@Test func readsWhatARowSays() {
    let page = [
        ScreenItem(role: "AXStaticText", texts: ["Blue XBox"], frame: CGRect(x: 100, y: 100, width: 80, height: 16)),
        ScreenItem(role: "AXStaticText", texts: ["Not Connected"], frame: CGRect(x: 100, y: 118, width: 80, height: 14)),
        ScreenItem(role: "AXButton", texts: ["Connect"], frame: CGRect(x: 400, y: 98, width: 60, height: 24)),
        ScreenItem(role: "AXStaticText", texts: ["Red XBox"], frame: CGRect(x: 100, y: 160, width: 80, height: 16)),
    ]
    #expect(rowText(page, name: "Blue XBox") == "Blue XBox, Not Connected, button Connect")
    #expect(rowText(page, name: "White XBox") == "not on the page")
}

@Test func waitsWhileMacOSIsConnecting() {
    #expect(keepWaiting(offered: true, unseen: 0, seconds: 1))
    #expect(!keepWaiting(offered: true, unseen: 0, seconds: 5))
    #expect(keepWaiting(offered: false, unseen: 0, seconds: 70))
    #expect(!keepWaiting(offered: false, unseen: 0, seconds: 91))
    #expect(!keepWaiting(offered: false, unseen: 11, seconds: 20))
}
