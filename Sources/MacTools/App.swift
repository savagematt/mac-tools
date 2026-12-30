// The menu bar item and the window.
import AppKit
import Controllers
import Moonlight
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var timer: Timer?
    private var scanTimer: Timer?
    private var window: NSWindow?
    private let navigation = Navigation()
    private let headphones = HeadphonesModel()
    private let disk = DiskModel()
    private let moonlight = MoonlightModel()
    private let controllers = ControllersModel()

    func applicationDidFinishLaunching(_ n: Notification) {
        // A second copy would record everything twice.
        let mine = Bundle.main.bundleIdentifier
        if let mine, NSRunningApplication.runningApplications(withBundleIdentifier: mine).count > 1 {
            NSApp.terminate(nil)
        }
        NSApp.mainMenu = mainMenu()
        menu.delegate = self
        item.menu = menu
        startAtLoginByDefault()
        headphones.start()
        refresh()
        timer = every(2) { [weak self] in self?.refresh() }
        // Hourly, so a Mac that was off or asleep catches up.
        scanTimer = every(3600) { [weak self] in self?.disk.scanIfDue() }
        disk.scanIfDue()
        controllers.reload()
        // Stay out of the way when macOS starts us at login.
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue != keyAELaunchedAsLogInItem {
            show(navigation.page)
        }
    }

    private func every(_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Timer {
        let t = Timer(timeInterval: seconds, repeats: true) { _ in MainActor.assumeIsolated(action) }
        t.tolerance = seconds / 4
        // .common keeps it going while a menu is open.
        RunLoop.main.add(t, forMode: .common)
        return t
    }

    func applicationWillTerminate(_ n: Notification) { headphones.save() }

    /// Opening the app again while it runs brings up the window.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        show(navigation.page)
        return false
    }

    private func refresh() {
        headphones.refresh()
        moonlight.refresh()
        let h = headphones.headset
        guard let b = item.button else { return }
        b.image = menuBarIcon(callMode: h?.callMode == true, description: h?.mode ?? "No headphones")
        b.imagePosition = .imageLeading
        b.title = headphones.listeners.isEmpty ? "" : " mic"
        b.toolTip = "MacTools: " + (h.map { "\($0.name): \($0.mode)" } ?? "no Bluetooth headphones")
    }

    func show(_ page: Page) {
        navigation.page = page
        if window == nil {
            let root = RootView(navigation: navigation, headphones: headphones, disk: disk, moonlight: moonlight,
                                controllers: controllers)
            let w = NSWindow(contentViewController: NSHostingController(rootView: root))
            w.title = "MacTools"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.setContentSize(NSSize(width: 1280, height: 780))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        disk.reload()
        disk.scanIfDue()
        // A Dock icon and app menu while the window is open.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Such as after granting Full Disk Access.
    func applicationDidBecomeActive(_ n: Notification) { disk.scanIfDue() }

    func windowWillClose(_ n: Notification) { NSApp.setActivationPolicy(.accessory) }

    /// Without one, ⌘W, ⌘Q and copying don't work.
    private func mainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [(String, Selector, String)]) {
            let m = NSMenu(title: title)
            for (t, action, key) in items { m.addItem(withTitle: t, action: action, keyEquivalent: key) }
            let i = NSMenuItem()
            i.submenu = m
            main.addItem(i)
        }
        submenu("MacTools", [("Quit MacTools", #selector(NSApplication.terminate(_:)), "q")])
        submenu("Edit", [("Copy", #selector(NSText.copy(_:)), "c")])
        submenu("Window", [("Close", #selector(NSWindow.performClose(_:)), "w"),
                           ("Minimise", #selector(NSWindow.performMiniaturize(_:)), "m")])
        return main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func line(_ t: String, indent: Int = 0) {
            let i = NSMenuItem(title: t, action: nil, keyEquivalent: "")
            i.isEnabled = false
            i.indentationLevel = indent
            menu.addItem(i)
        }
        @discardableResult
        func action(_ t: String, _ sel: Selector, enabled: Bool = true) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: enabled ? sel : nil, keyEquivalent: "")
            i.target = self
            i.isEnabled = enabled
            menu.addItem(i)
            return i
        }

        refresh()
        let h = headphones.headset
        line(h.map { "\($0.name): \($0.mode)" } ?? "No Bluetooth headphones connected")
        line("Default mic: \(headphones.defaultMic)")
        for x in headphones.listeners {
            line("\(x.app) is recording\(x.bluetooth ? "  ⚠︎ headphone mic" : "")", indent: 1)
        }
        action("Force out of call mode", #selector(fix), enabled: h?.callMode == true)
        if let message = headphones.message { line(message) }
        action("Keep Bluetooth mics off the default input", #selector(toggleGuard)).state = headphones.guardOn ? .on : .off
        menu.addItem(.separator())
        if !controllers.controllers.isEmpty {
            let sub = NSMenu()
            for c in controllers.controllers {
                let choices = NSMenu()
                for (title, does) in [("Re-pair", #selector(repairController(_:))), ("Forget", #selector(forgetController(_:)))] {
                    let i = NSMenuItem(title: title, action: controllers.current == nil ? does : nil, keyEquivalent: "")
                    i.target = self
                    i.representedObject = c.address
                    choices.addItem(i)
                }
                let i = NSMenuItem(title: c.name, action: nil, keyEquivalent: "")
                i.submenu = choices
                sub.addItem(i)
            }
            let i = NSMenuItem(title: "Controllers", action: nil, keyEquivalent: "")
            i.submenu = sub
            menu.addItem(i)
            menu.addItem(.separator())
        }
        action("Bump Moonlight", #selector(bumpMoonlight), enabled: !moonlight.running)
        if let message = moonlight.message { line(message) }
        if let up = moonlight.radioUp {
            action(up ? "Turn AirDrop radio off" : "Turn AirDrop radio on", #selector(toggleRadio),
                   enabled: !moonlight.switchingRadio)
        }
        if let message = moonlight.radioFailure { line(message) }
        menu.addItem(.separator())
        if disk.blocked { action("⚠︎ Daily disk scans need Full Disk Access…", #selector(openDisk)) }
        action("Open MacTools…", #selector(open))
        menu.addItem(NSMenuItem(title: "Quit MacTools", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func openDisk() { show(.disk) }
    @objc private func open() { show(navigation.page) }
    @objc private func fix() { headphones.fix() }
    @objc private func toggleGuard() { headphones.guardOn.toggle() }
    @objc private func toggleRadio() {
        if let up = moonlight.radioUp { moonlight.setRadio(up: !up) }
    }
    @objc private func repairController(_ sender: NSMenuItem) { controller(sender, .paired) }
    @objc private func forgetController(_ sender: NSMenuItem) { controller(sender, .forgotten) }
    private func controller(_ sender: NSMenuItem, _ goal: Goal) {
        guard let c = controllers.controllers.first(where: { $0.address == sender.representedObject as? String }) else { return }
        // The window says when to press the pair button.
        show(.controllers)
        controllers.repair(c, goal: goal)
    }
    @objc private func bumpMoonlight() {
        // The window shows how it goes.
        show(.moonlight)
        moonlight.bump()
    }
}
