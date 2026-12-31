// Presses the buttons on the Bluetooth page of System Settings, through
// Accessibility. SettingsPage.swift chooses which. Call from a background thread.
import AppKit
import ApplicationServices
import Controllers

final class SettingsClicker {
    private static let bundle = "com.apple.systempreferences"
    /// Draws what's on the Bluetooth page, and from macOS 27.3 is allowed separately.
    private static let pageBundle = "com.apple.BluetoothSettings"
    private static let pagePath = "/System/Library/ExtensionKit/Extensions/Bluetooth.appex"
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

    /// To control every app. Just System Settings and the Bluetooth page's own
    /// program ought to do, but macOS 27.3.1 allows that and then refuses to say
    /// what's on the page. It counts until that's seen to happen.
    static var allowed: Bool {
        guard targetOption != nil else { return AXIsProcessTrusted() }
        return allAllowed || check(bundle) && !foundPageEmpty
    }

    private static var allAllowed: Bool { allApps.map { check($0) } ?? false }

    /// Whether the page had nothing on it for want of permission.
    private static var foundPageEmpty = false
    static var pageHidden: Bool { foundPageEmpty && targetOption != nil && check(bundle) && !allAllowed }

    /// Whether the user has to add MacTools to the page's list with +. From macOS
    /// 27.3 asking shows nothing, and at most puts MacTools in that button's menu.
    static var addedByHand: Bool { targetOption != nil }

    /// For the log.
    static var access: String {
        "any app \(AXIsProcessTrusted()), System Settings \(check(bundle)), its Bluetooth page \(check(pageBundle)), every app \(allApps.map { "\(check($0))" } ?? "?")"
    }

    static func askForPermission() {
        _ = check(allApps ?? bundle, prompt: true)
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
        l.forget = text("forget", l.forget)
        l.forgetDevice = text("forget_device", l.forgetDevice)
        l.question = text("unpair_confirm", l.question)
        l.cancel = text("cancel", l.cancel)
        l.done = text("done", l.done)
        l.connect = text("connect", l.connect)
        return l
    }()
    /// What was last written to the log about a page that wasn't as expected.
    private var described = ""

    private var byMenu = true

    /// Goes through the page's steps up to confirming. True once that's pressed.
    func forget(_ name: String, log: (String) -> Void) -> Bool {
        // One way, then the other.
        byMenu.toggle()
        return run(log) { items, wrong in forgetStep(items, name: name, labels: self.labels, wrongDevice: wrong, byMenu: self.byMenu) }
    }

    /// The next way to try first. One that led nowhere goes to the back.
    private var ways = ConnectWay.allCases

    /// True once Connect is pressed.
    func connect(_ name: String, log: (String) -> Void) -> Bool {
        guard let app = open(log) else { return false }
        for way in ways {
            var pointer: CGPoint?
            defer { if let pointer { Self.point(at: pointer) } }
            var revealed = false, why = "", seen = Set<String>()
            for _ in 0..<8 {
                let (items, elements) = read(app)
                switch connectStep(items, name: name, labels: labels, way: way, revealed: revealed) {
                case .press(let i):
                    let e = AXUIElementPerformAction(elements[i], kAXPressAction as CFString)
                    log("Settings: pressed Connect\(revealed ? ", from \(way.rawValue)" : "")\(e == .success ? "" : ", answer \(e.rawValue)")")
                    ways.removeAll { $0 == way }
                    ways.append(way)
                    return true
                case .reveal(_, let i):
                    revealed = true
                    AXUIElementPerformAction(elements[i], "AXScrollToVisible" as CFString)
                    switch way {
                    case .menu: AXUIElementPerformAction(elements[i], kAXShowMenuAction as CFString)
                    case .details: AXUIElementPerformAction(elements[i], kAXPressAction as CFString)
                    case .hover:
                        // Only the front window notices the pointer.
                        DispatchQueue.main.sync { _ = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundle).first?.activate() }
                        Thread.sleep(forTimeInterval: 0.3)
                        pointer = CGEvent(source: nil)?.location
                        let f = frame(elements[i])
                        Self.point(at: CGPoint(x: f.midX - 1, y: f.midY))
                        Self.point(at: CGPoint(x: f.midX, y: f.midY))
                    }
                    log("Settings: looking for Connect by \(way.rawValue)")
                case .missing(let reason):
                    why = reason
                    for t in items where t.role == "AXMenuItem" || revealed && way == .details && t.role == "AXButton" { seen.formUnion(t.texts) }
                }
                Thread.sleep(forTimeInterval: 0.25)
            }
            log("Settings: \(why)" + (seen.isEmpty ? "" : ", only \(seen.sorted())"))
            tidy(app)
        }
        refusals(app, log)
        describe(read(app).items, log)
        restart = true
        return false
    }

    /// Closes a menu or details left open.
    private func tidy(_ app: AXUIElement) {
        let (items, elements) = read(app)
        for (i, e) in zip(items, elements) where i.role == "AXMenu" { AXUIElementPerformAction(e, kAXCancelAction as CFString) }
        guard items.contains(where: { $0.role == "AXButton" && $0.texts.contains(labels.forgetThisDevice) }),
              let done = items.firstIndex(where: { $0.role == "AXButton" && $0.texts.contains(labels.done) }) else { return }
        AXUIElementPerformAction(elements[done], kAXPressAction as CFString)
        Thread.sleep(forTimeInterval: 0.5)
    }

    private static func point(at p: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    /// Whether the page has it now. For one that isn't paired that means it can be
    /// connected, though the button may be hidden.
    func offers(_ name: String, log: (String) -> Void) -> Bool {
        guard let app = open(log) else { return false }
        return read(app).items.contains { $0.role == "AXStaticText" && $0.texts.contains(name) }
    }

    /// What the page says about it now, without opening the page.
    func row(_ name: String) -> (text: String, listed: Bool, offered: Bool) {
        guard let app = running() else { return ("System Settings isn’t open", false, false) }
        let items = read(AXUIElementCreateApplication(app.processIdentifier)).items
        var offered = false
        if case .press = connectStep(items, name: name, labels: labels, way: .hover) { offered = true }
        return (rowText(items, name: name), items.contains { $0.role == "AXStaticText" && $0.texts.contains(name) }, offered)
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
                if missing < 3 { continue }
                log("Settings: \(why)")
                if !hasContent(items) {
                    Self.foundPageEmpty = true
                    log("  The page looks empty. Allowed to control: \(Self.access)")
                }
                refusals(app, log)
                restart = true
                describe(items, log)
                return false
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        log("Settings: gave up after 60 looks at the page")
        restart = true
        return false
    }

    /// Whether there's any text besides the page's title.
    private func hasContent(_ items: [ScreenItem]) -> Bool {
        items.contains { $0.role == "AXStaticText" && !$0.texts.contains(pageTitle) }
    }

    /// Whether the last try got nowhere although the page was open.
    private var restart = false
    /// Quits System Settings before it's next used.
    func startAfresh() { restart = true }

    private func running() -> NSRunningApplication? {
        DispatchQueue.main.sync { NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundle).first { !$0.isTerminated } }
    }

    /// Looks, takes the step that should help, and looks again until on the page.
    private func open(_ log: (String) -> Void) -> AXUIElement? {
        var tried: [OpenStep] = []
        func look() -> (SettingsState, NSRunningApplication?, AXUIElement?) {
            let app = running(), e = app.map { AXUIElementCreateApplication($0.processIdentifier) }
            return (SettingsState(allowed: Self.allowed, running: app != nil, onPage: e.map(onPage) ?? false), app, e)
        }
        for _ in 0..<10 {
            let (state, app, element) = look()
            if app == nil { (tried, restart) = ([], false) }
            let step = openStep(state, tried: tried, restart: restart)
            tried.append(step)
            switch step {
            case .ready: return element
            case .notAllowed:
                log("Settings: not allowed to control it. Allowed: \(Self.access)")
                return nil
            case .openPage:
                log("Settings: opening the Bluetooth page")
                DispatchQueue.main.sync { _ = NSWorkspace.shared.open(Self.page) }
            case .quit:
                // What it was stuck on.
                if let element { explain(element, log) }
                log("Settings: quitting it, to start afresh")
                app?.terminate()
            case .forceQuit:
                log("Settings: it didn’t quit, so forcing it to")
                app?.forceTerminate()
            }
            // Starting up takes longer than changing page.
            for _ in 0..<(state.running ? 16 : 32) {
                Thread.sleep(forTimeInterval: 0.25)
                let now = look().0
                if step == .openPage ? now.onPage : !now.running { break }
            }
        }
        log("Settings: couldn’t get to the Bluetooth page")
        if let e = look().2 { explain(e, log) }
        return nil
    }

    private func explain(_ e: AXUIElement, _ log: (String) -> Void) {
        var v: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(e, kAXWindowsAttribute as CFString, &v)
        let titles = (v as? [AXUIElement] ?? []).map { value($0, kAXTitleAttribute) as? String ?? "?" }
        log("  Allowed to control: \(Self.access)")
        log("  Asking for its windows: error \(error.rawValue), titles \(titles), looking for \(pageTitle)")
        describe(read(e).items, log)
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

    /// The program that draws the page. It isn't an app, so it's found by its path.
    private func pagePrograms() -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(max(0, Int(n))).filter { $0 > 0 && path($0).hasPrefix(Self.pagePath + "/") }
    }

    private func path(_ pid: pid_t) -> String {
        var path = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &path, UInt32(path.count)) > 0 ? String(cString: path) : ""
    }

    private func pid(_ e: AXUIElement) -> pid_t {
        var p: pid_t = 0
        AXUIElementGetPid(e, &p)
        return p
    }

    /// Places on the page, to the right of the sidebar.
    private func points(_ window: CGRect) -> [CGPoint] {
        guard window.width > 300 else { return [] }
        return [0.2, 0.4, 0.6, 0.8].map { CGPoint(x: window.minX + 230 + (window.width - 230) / 2, y: window.minY + window.height * $0) }
    }

    private func element(at p: CGPoint, in app: AXUIElement) -> (AXError, AXUIElement?) {
        var e: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &e)
        return (error, e)
    }

    /// Everything on the page, but not the sidebar.
    private func read(_ app: AXUIElement) -> (items: [ScreenItem], elements: [AXUIElement]) {
        AXUIElementSetMessagingTimeout(app, 2)
        var items: [ScreenItem] = [], elements: [AXUIElement] = []
        var seen: Set<AXUIElement> = []

        /// Returns the texts found, for the button they're in.
        @discardableResult
        func visit(_ e: AXUIElement, _ depth: Int, _ window: CGRect) -> [String] {
            guard depth < 40, items.count < 2000, seen.insert(e).inserted else { return [] }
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
        let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        for w in windows { visit(w, 0, frame(w)) }
        // A shortcut menu can hang off the app instead of the window.
        for c in value(app, kAXChildrenAttribute) as? [AXUIElement] ?? [] where value(c, kAXRoleAttribute) as? String == "AXMenu" {
            visit(c, 0, .null)
        }
        // System Settings' window can leave out what the page's own program draws
        // in it, so ask that program too.
        let programs = pagePrograms().map { AXUIElementCreateApplication($0) }
        for program in programs {
            AXUIElementSetMessagingTimeout(program, 2)
            for name in [kAXWindowsAttribute, kAXChildrenAttribute] {
                for c in value(program, name) as? [AXUIElement] ?? [] { visit(c, 0, .null) }
            }
        }
        // Failing that, start from whatever is at a point on the page.
        if !hasContent(items) {
            for w in windows {
                for p in points(frame(w)) {
                    for source in [app] + programs {
                        guard var top = element(at: p, in: source).1, !seen.contains(top) else { continue }
                        for _ in 0..<40 {
                            guard let v = value(top, kAXParentAttribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { break }
                            let parent = v as! AXUIElement
                            if seen.contains(parent) || value(parent, kAXRoleAttribute) as? String == kAXApplicationRole { break }
                            top = parent
                        }
                        visit(top, 0, .null)
                    }
                }
            }
        }
        return (items, elements)
    }

    /// Logs what can't be read, and what each way of reading the page gives.
    private func refusals(_ app: AXUIElement, _ log: (String) -> Void) {
        func who(_ e: AXUIElement) -> String { "\((path(pid(e)) as NSString).lastPathComponent) (\(pid(e)))" }
        func about(_ e: AXUIElement) -> String {
            let f = frame(e)
            let roles = [kAXRoleAttribute, kAXSubroleAttribute].map { value(e, $0) as? String ?? "-" }.joined(separator: "/")
            return "\(roles) of \(who(e))" + (f.isEmpty ? "" : " at \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))")
        }
        var counts: [String: Int] = [:], refused: [String] = []
        func visit(_ e: AXUIElement, _ parents: [AXUIElement]) {
            guard parents.count < 40 else { return }
            var v: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v)
            counts["\(who(e)): \(error == .success ? "read" : "error \(error.rawValue)")", default: 0] += 1
            if error == .apiDisabled || error == .cannotComplete || error == .failure {
                var names: CFArray?
                let e2 = AXUIElementCopyAttributeNames(e, &names)
                refused.append("  Refused, error \(error.rawValue): \(about(e)), in \(parents.last.map(about) ?? "nothing"); attributes: error \(e2.rawValue), \(names as? [String] ?? [])")
            }
            for c in v as? [AXUIElement] ?? [] { visit(c, parents + [e]) }
        }
        visit(app, [])
        let programs = pagePrograms().map { AXUIElementCreateApplication($0) }
        log("  The page’s own programs running: \(programs.count)")
        for p in programs {
            for name in [kAXRoleAttribute, kAXWindowsAttribute, kAXChildrenAttribute] {
                var v: CFTypeRef?
                let error = AXUIElementCopyAttributeValue(p, name as CFString, &v)
                log("  \(who(p)) \(name): error \(error.rawValue)" + ((v as? [AXUIElement]).map { ", \($0.count) parts" } ?? ""))
            }
            visit(p, [])
        }
        log("  Parts by program: " + counts.sorted { $0.key < $1.key }.map { "\($0.key) x\($0.value)" }.joined(separator: ", "))
        refused.prefix(10).forEach(log)
        for w in value(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
            for p in points(frame(w)) {
                for (name, source) in [("System Settings", app)] + programs.map({ ("the page", $0) }) + [("the whole screen", AXUIElementCreateSystemWide())] {
                    let (error, e) = element(at: p, in: source)
                    log("  At \(Int(p.x)),\(Int(p.y)), asking \(name): error \(error.rawValue)" + (e.map { ", \(about($0))" } ?? ""))
                }
            }
        }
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
