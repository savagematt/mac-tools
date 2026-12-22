// btmic: a menu bar app that shows whether Bluetooth headphones are in
// stereo or call mode, which apps are listening to a mic, and can force the
// headphones out of call mode.
//
// It also keeps a history of mic use (History.swift, HistoryWindow.swift).
//
// `btmic --status` prints the same information in a terminal.
import Cocoa
import CoreAudio
import IOBluetooth
import SwiftUI

// MARK: - Core Audio

let sys = AudioObjectID(kAudioObjectSystemObject)
let global = kAudioObjectPropertyScopeGlobal
let inputScope = kAudioObjectPropertyScopeInput
let outputScope = kAudioObjectPropertyScopeOutput

func addr(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = global) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func u32(_ o: AudioObjectID, _ s: AudioObjectPropertySelector) -> UInt32 {
    var a = addr(s), v: UInt32 = 0, n = UInt32(4)
    return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr ? v : 0
}

func str(_ o: AudioObjectID, _ s: AudioObjectPropertySelector) -> String? {
    var a = addr(s), v: Unmanaged<CFString>? = nil
    var n = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr, let v else { return nil }
    return v.takeRetainedValue() as String
}

func ids(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = global) -> [AudioObjectID] {
    var a = addr(s, scope), n: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(o, &a, 0, nil, &n) == noErr, n > 0 else { return [] }
    var out = [AudioObjectID](repeating: 0, count: Int(n) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(o, &a, 0, nil, &n, &out) == noErr else { return [] }
    return Array(out.prefix(Int(n) / MemoryLayout<AudioObjectID>.size))
}

func channels(_ d: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
    var a = addr(kAudioDevicePropertyStreamConfiguration, scope), n: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(d, &a, 0, nil, &n) == noErr, n > 0 else { return 0 }
    let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(n), alignment: 16)
    defer { raw.deallocate() }
    guard AudioObjectGetPropertyData(d, &a, 0, nil, &n, raw) == noErr else { return 0 }
    let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
    return list.reduce(0) { $0 + Int($1.mNumberChannels) }
}

func sampleRate(_ d: AudioObjectID) -> Double {
    var a = addr(kAudioDevicePropertyNominalSampleRate), v: Float64 = 0, n = UInt32(8)
    return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr ? v : 0
}

func name(_ d: AudioObjectID) -> String { str(d, kAudioObjectPropertyName) ?? "device \(d)" }

func isBluetooth(_ d: AudioObjectID) -> Bool {
    let t = u32(d, kAudioDevicePropertyTransportType)
    return t == kAudioDeviceTransportTypeBluetooth || t == kAudioDeviceTransportTypeBluetoothLE
}

func devices() -> [AudioObjectID] { ids(sys, kAudioHardwarePropertyDevices) }

func defaultInput() -> AudioObjectID { u32(sys, kAudioHardwarePropertyDefaultInputDevice) }

@discardableResult
func setDefaultInput(_ d: AudioObjectID) -> Bool {
    var a = addr(kAudioHardwarePropertyDefaultInputDevice), v = d
    return AudioObjectSetPropertyData(sys, &a, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &v) == noErr
}

func builtInMic() -> AudioObjectID? {
    devices().first {
        u32($0, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeBuiltIn && channels($0, inputScope) > 0
    }
}

// MARK: - State

struct Headset {
    let name: String
    let uid: String
    let channels: Int
    let rate: Double
    var callMode: Bool { channels == 1 }
    /// Bluetooth devices' UIDs start with their address, e.g. "EC-66-D1-CE-A2-E1:output".
    var address: String? {
        let a = String(uid.prefix(17))
        return a.range(of: "^([0-9A-Fa-f]{2}[-:]){5}[0-9A-Fa-f]{2}$", options: .regularExpression) != nil ? a : nil
    }
    var mode: String { callMode ? "Call mode (mono, low quality)" : "Stereo (high quality)" }
}

/// The Bluetooth output in use, or else the first connected one.
func headset() -> Headset? {
    let out = u32(sys, kAudioHardwarePropertyDefaultOutputDevice)
    let bt = devices().filter { isBluetooth($0) && channels($0, outputScope) > 0 }
    guard let d = bt.first(where: { $0 == out }) ?? bt.first else { return nil }
    return Headset(name: name(d), uid: str(d, kAudioDevicePropertyDeviceUID) ?? "",
                   channels: channels(d, outputScope), rate: sampleRate(d))
}

struct Listener {
    let app: String
    var mics: [String]
    var bluetooth: Bool
}

/// The app a process belongs to: helpers inside Foo.app count as Foo.
func appName(_ pid: pid_t) -> String {
    var buf = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return "pid \(pid)" }
    let path = String(cString: buf)
    if let r = path.range(of: ".app/") {
        return (String(path[..<r.lowerBound]) as NSString).lastPathComponent
    }
    return (path as NSString).lastPathComponent
}

func micListeners() -> [Listener] {
    var byApp: [String: Listener] = [:], order: [String] = []
    for p in ids(sys, kAudioHardwarePropertyProcessObjectList) where u32(p, kAudioProcessPropertyIsRunningInput) != 0 {
        let app = appName(pid_t(bitPattern: u32(p, kAudioProcessPropertyPID)))
        let devs = ids(p, kAudioProcessPropertyDevices, inputScope)
        var l = byApp[app] ?? { order.append(app); return Listener(app: app, mics: [], bluetooth: false) }()
        for d in devs where !l.mics.contains(name(d)) { l.mics.append(name(d)) }
        l.bluetooth = l.bluetooth || devs.contains(where: isBluetooth)
        byApp[app] = l
    }
    return order.compactMap { byApp[$0] }
}

// MARK: - The guard helper (local.btmic-guard), if installed

let guardLabel = "local.btmic-guard"
let guardPlist = NSHomeDirectory() + "/Library/LaunchAgents/\(guardLabel).plist"
var guardInstalled: Bool { FileManager.default.fileExists(atPath: guardPlist) }

@discardableResult
func launchctl(_ args: [String]) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return -1 }
    p.waitUntilExit()
    return p.terminationStatus
}

func guardRunning() -> Bool { launchctl(["print", "gui/\(getuid())/\(guardLabel)"]) == 0 }

func setGuard(_ on: Bool) {
    if on { launchctl(["bootstrap", "gui/\(getuid())", guardPlist]) }
    else { launchctl(["bootout", "gui/\(getuid())/\(guardLabel)"]) }
}

// MARK: - Fixing call mode

func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }

/// Move the default input off the headset; if that doesn't bring stereo back,
/// reconnect the headphones. Reports progress through `report`.
func fixCallMode(_ report: @escaping (String) -> Void) {
    guard let h = headset() else { return report("No Bluetooth headphones connected") }
    if isBluetooth(defaultInput()), let mic = builtInMic() {
        setDefaultInput(mic)
        report("Switched the default mic to \(name(mic))…")
    } else {
        report("Checking…")
    }
    after(3) {
        if headset()?.callMode == false { return report("Fixed: back in stereo") }
        if let app = micListeners().first(where: { $0.bluetooth }) {
            return report("\(app.app) is using the headphone mic: change its input or quit it")
        }
        guard let address = h.address, let bt = IOBluetoothDevice(addressString: address) else {
            return report("Still in call mode, and couldn't find the Bluetooth device to reconnect")
        }
        report("Reconnecting \(h.name)…")
        bt.closeConnection()
        after(2) {
            bt.openConnection()
            // macOS often makes the headset mic the default again on reconnect.
            after(5) {
                if isBluetooth(defaultInput()), let mic = builtInMic() { setDefaultInput(mic) }
                after(2) {
                    report(headset()?.callMode == false ? "Fixed: back in stereo"
                                                        : "Still in call mode: try turning the headphones off and on")
                }
            }
        }
    }
}

// MARK: - Terminal output

func printStatus() {
    if let h = headset() {
        print("Headphones: \(h.name): \(h.mode) [\(h.channels) ch, \(Int(h.rate)) Hz]")
    } else {
        print("Headphones: no Bluetooth headphones connected")
    }
    print("Default mic: \(name(defaultInput()))")
    let l = micListeners()
    print("Listening to a mic: " + (l.isEmpty ? "nothing" : ""))
    for x in l { print("  \(x.app): \(x.mics.isEmpty ? "unknown mic" : x.mics.joined(separator: ", "))\(x.bluetooth ? "  <- headphone mic" : "")") }
    if guardInstalled { print("Guard: " + (guardRunning() ? "on" : "off")) }
}

// MARK: - Menu bar

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    var message: String?
    var timer: Timer?
    let historyFile = HistoryFile.standard
    let historyModel = HistoryModel()
    var history = History()
    var saved = Date.distantPast
    var historyWindow: NSWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        menu.delegate = self
        item.menu = menu
        history = historyFile.load()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 0.5
        // Keep recording while a menu is open.
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    func applicationWillTerminate(_ n: Notification) { historyFile.save(history) }

    /// Adds what's happening now to the history, saving when something starts
    /// or stops and otherwise once a minute.
    func note(_ listeners: [Listener], callMode: Bool) {
        let now = Date()
        var active = listeners.map { Span(app: $0.app, start: now, end: now, mics: $0.mics, headset: $0.bluetooth) }
        if callMode { active.append(Span(app: callModeKey, start: now, end: now)) }
        let changed = history.record(active, at: now)
        if changed || now.timeIntervalSince(saved) >= 60 {
            history.compact(now: now)
            historyFile.save(history)
            saved = now
        }
        if historyWindow?.isVisible == true { historyModel.history = history }
    }

    func refresh() {
        let h = headset(), listeners = micListeners(), listening = !listeners.isEmpty
        note(listeners, callMode: h?.callMode == true)
        let symbol = h?.callMode == true ? "phone.fill" : "headphones"
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: h?.mode ?? "No headphones")
        img?.isTemplate = true
        guard let b = item.button else { return }
        b.image = img
        b.imagePosition = .imageLeading
        b.appearsDisabled = h == nil
        b.title = listening ? " mic" : ""
        b.toolTip = "btmic: " + (h.map { "\($0.name): \($0.mode)" } ?? "no Bluetooth headphones")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func line(_ t: String, indent: Int = 0) {
            let i = NSMenuItem(title: t, action: nil, keyEquivalent: "")
            i.isEnabled = false
            i.indentationLevel = indent
            menu.addItem(i)
        }
        func action(_ t: String, _ sel: Selector, enabled: Bool = true) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: enabled ? sel : nil, keyEquivalent: "")
            i.target = self
            i.isEnabled = enabled
            menu.addItem(i)
            return i
        }

        let h = headset()
        if let h {
            line("\(h.name): \(h.mode)")
        } else {
            line("No Bluetooth headphones connected")
        }
        line("Default mic: \(name(defaultInput()))")
        menu.addItem(.separator())

        let l = micListeners()
        line(l.isEmpty ? "Nothing is listening to a mic" : "Listening to a mic:")
        for x in l {
            let mics = x.mics.isEmpty ? "" : ": " + x.mics.joined(separator: ", ")
            line("\(x.app)\(mics)\(x.bluetooth ? "  ⚠︎ headphone mic" : "")", indent: 1)
        }
        menu.addItem(.separator())

        _ = action("Mic history…", #selector(showHistory))
        _ = action("Force out of call mode", #selector(fix), enabled: h?.callMode == true)
        if guardInstalled {
            let g = action("Keep Bluetooth mics off the default input", #selector(toggleGuard))
            g.state = guardRunning() ? .on : .off
        }
        if let message { line(message) }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit btmic", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc func showHistory() {
        historyModel.history = history
        if historyWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: HistoryView(model: historyModel)))
            w.title = "Mic history"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 720, height: 600))
            w.isReleasedWhenClosed = false
            w.center()
            historyWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        historyWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func fix() {
        fixCallMode { [weak self] m in
            self?.message = m
            self?.refresh()
        }
    }

    @objc func toggleGuard() {
        setGuard(!guardRunning())
    }
}

if CommandLine.arguments.contains("--status") {
    printStatus()
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
