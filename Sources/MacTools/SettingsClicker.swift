// Presses the buttons on the Bluetooth page of System Settings, through
// Accessibility. SettingsPage.swift chooses which. Call from a background thread.
import AppKit
import ApplicationServices
import Controllers

final class SettingsClicker {
    private static let bundle = "com.apple.systempreferences"
    private static let page = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!

    /// From macOS 27.3 an app can be allowed to control only chosen apps, and
    /// AXIsProcessTrusted() is true if it's any app at all. These say which to ask
    /// about. They're looked up because older SDKs don't declare them.
    private static func constant(_ name: String) -> String? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
            .map { $0.load(as: Unmanaged<CFString>.self).takeUnretainedValue() as String }
    }
    private static let targetOption = constant("kAXTrustedCheckOptionTargetBundleIdentifier")
    private static let allApps = constant("kAXTrustedCheckTargetAllApplications")

    private static func check(_ target: String?, prompt: Bool = false) -> Bool {
        var options: [String: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt]
        if let targetOption, let target { options[targetOption] = target }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// To control every app, or just System Settings.
    static var allowed: Bool {
        guard targetOption != nil else { return AXIsProcessTrusted() }
        return check(bundle) || (allApps.map { check($0) } ?? false)
    }

    /// Whether the user has to add MacTools to the page's list with +. From macOS
    /// 27.3 asking shows nothing, and at most puts MacTools in that button's menu.
    static var addedByHand: Bool { targetOption != nil }

    static func askForPermission() {
        _ = check(bundle, prompt: true)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// What this macOS calls the page: it was Accessibility before macOS 27.
    static let permissionPage = Bundle(path: "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex")?
        .localizedString(forKey: "ACCESSIBILITY", value: "Accessibility", table: nil) ?? "Accessibility"

    private let labels: PageLabels = {
        var l = PageLabels()
        guard let b = Bundle(path: "/System/Library/ExtensionKit/Extensions/Bluetooth.appex") else { return l }
        func text(_ key: String, _ otherwise: String) -> String { b.localizedString(forKey: key, value: otherwise, table: nil) }
        l.forgetThisDevice = text("forget_this_device", l.forgetThisDevice)
        l.forgetDevice = text("forget_device", l.forgetDevice)
        l.question = text("unpair_confirm", l.question)
        l.cancel = text("cancel", l.cancel)
        l.done = text("done", l.done)
        l.connect = text("connect", l.connect)
        return l
    }()
    /// What was last written to the log about a page that wasn't as expected.
    private var described = ""

    /// Goes through the page's steps up to confirming. True once that's pressed.
    func forget(_ name: String, log: (String) -> Void) -> Bool {
        run(log) { items, wrong in forgetStep(items, name: name, labels: self.labels, wrongDevice: wrong) }
    }

    func connect(_ name: String, log: (String) -> Void) -> Bool {
        run(log) { items, _ in connectStep(items, name: name, labels: self.labels) }
    }

    private func run(_ log: (String) -> Void, _ choose: ([ScreenItem], Bool) -> PageStep) -> Bool {
        guard let app = open(log) else { return false }
        var wrong = false, missing = 0, last: PageStep?, repeats = 0
        for _ in 0..<60 {
            let (items, elements) = read(app)
            let step = choose(items, wrong)
            // A press takes a moment to show; press again if it seems to do nothing.
            if step == last && repeats < 8 {
                repeats += 1
                Thread.sleep(forTimeInterval: 0.25)
                continue
            }
            (last, repeats) = (step, 0)
            func press(_ i: Int, _ what: String, _ action: String = kAXPressAction) {
                let e = AXUIElementPerformAction(elements[i], action as CFString)
                log("Settings: \(what)\(e == .success ? "" : ", error \(e.rawValue)")")
            }
            switch step {
            case .confirm(let i):
                press(i, "confirmed Forget Device")
                return true
            case .connect(let i):
                press(i, "pressed Connect")
                return true
            case .choose(let i): press(i, "pressed Forget This Device")
            case .details(let i): press(i, "opened the details")
            case .menu(let i): press(i, "opened the menu", kAXShowMenuAction)
            case .cancel(let i):
                wrong = true
                press(i, "cancelled, as the question was about another device")
            case .close(let i):
                wrong = false
                press(i, "closed another device’s details")
            case .missing(let why):
                missing += 1
                // The page can still be loading.
                if missing < 2 { continue }
                log("Settings: \(why)")
                describe(items, log)
                return false
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        log("Settings: gave up after 60 looks at the page")
        return false
    }

    private func open(_ log: (String) -> Void) -> AXUIElement? {
        func running() -> NSRunningApplication? {
            DispatchQueue.main.sync { NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundle).first }
        }
        if let app = running(), case let e = AXUIElementCreateApplication(app.processIdentifier), onPage(e) { return e }
        log("Settings: opening the Bluetooth page")
        DispatchQueue.main.sync { _ = NSWorkspace.shared.open(Self.page) }
        for _ in 0..<40 {
            Thread.sleep(forTimeInterval: 0.25)
            if let app = running(), case let e = AXUIElementCreateApplication(app.processIdentifier), onPage(e) { return e }
        }
        log("Settings: the Bluetooth page didn’t open within 10 seconds")
        if let app = running() { describe(read(AXUIElementCreateApplication(app.processIdentifier)).items, log) }
        return nil
    }

    private func onPage(_ app: AXUIElement) -> Bool {
        // The window has the page's name, as shown in the sidebar.
        let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        return windows.contains { (value($0, kAXTitleAttribute) as? String) == pageTitle }
    }

    private let pageTitle = Bundle(path: "/System/Library/ExtensionKit/Extensions/Bluetooth.appex")?
        .localizedInfoDictionary?["CFBundleDisplayName"] as? String ?? "Bluetooth"

    // MARK: - Reading

    private func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private func frame(_ e: AXUIElement) -> CGRect {
        var p = CGPoint.zero, s = CGSize.zero
        if let v = value(e, kAXPositionAttribute), CFGetTypeID(v) == AXValueGetTypeID() { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
        if let v = value(e, kAXSizeAttribute), CFGetTypeID(v) == AXValueGetTypeID() { AXValueGetValue(v as! AXValue, .cgSize, &s) }
        return CGRect(origin: p, size: s)
    }

    /// Everything in the window except the sidebar.
    private func read(_ app: AXUIElement) -> (items: [ScreenItem], elements: [AXUIElement]) {
        AXUIElementSetMessagingTimeout(app, 2)
        var items: [ScreenItem] = [], elements: [AXUIElement] = []

        /// Returns the texts found, for the button they're in.
        @discardableResult
        func visit(_ e: AXUIElement, _ depth: Int, _ window: CGRect) -> [String] {
            guard depth < 40, items.count < 2000 else { return [] }
            let role = value(e, kAXRoleAttribute) as? String ?? ""
            let f = frame(e)
            // The sidebar names the user's account.
            if ["AXOutline", "AXTable", "AXList"].contains(role), f.width < 300, abs(f.minX - window.minX) < 30 { return [] }
            var texts = [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute]
                .compactMap { value(e, $0) as? String }.filter { !$0.isEmpty }
            let index = items.count
            items.append(ScreenItem(role: role, texts: texts, frame: f))
            elements.append(e)
            for child in value(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { texts += visit(child, depth + 1, window) }
            if role == "AXButton" || role == "AXMenuItem" { items[index].texts = texts }
            return texts
        }
        for w in value(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] { visit(w, 0, frame(w)) }
        // A shortcut menu can hang off the app instead of the window.
        for c in value(app, kAXChildrenAttribute) as? [AXUIElement] ?? [] where value(c, kAXRoleAttribute) as? String == "AXMenu" {
            visit(c, 0, .null)
        }
        return (items, elements)
    }

    /// Logs the page's layout, to see why something wasn't found on it.
    private func describe(_ items: [ScreenItem], _ log: (String) -> Void) {
        let lines = items.filter { !$0.texts.isEmpty || $0.role == "AXButton" }.prefix(150).map { i in
            "  \(i.role) \(i.texts) at \(Int(i.frame.minX)),\(Int(i.frame.minY)) \(Int(i.frame.width))x\(Int(i.frame.height))"
        }
        let text = lines.joined(separator: "\n")
        guard text != described else { return log("  The page is as described before") }
        described = text
        log("  The page had \(items.count) items:")
        lines.forEach(log)
    }
}
