// Forgetting and pairing with controllers. Renaming, and reading the Low Energy
// list, have no public API, so those calls are checked for before use.
import AppKit
import Controllers
import CoreBluetooth
import Foundation
import IOBluetooth

/// Call from a background thread: IOBluetooth is used on the main one, which must
/// be free to run.
///
/// macOS keeps two lists of paired devices, Classic and Low Energy, and Xbox
/// controllers are usually only on the second. Taking one off that needs the
/// entitlement com.apple.bluetooth.system, which only Apple can have: the calls
/// that blueutil uses do nothing, and don't say so. Hence SettingsClicker.
final class RealControllers: ControllerSystem {
    /// Devices from the last scan. Pairing needs these objects, not new ones.
    private var found: [String: IOBluetoothDevice] = [:]
    /// Core Bluetooth's names for devices, by address. They outlast the pairing.
    private var identifiers: [String: UUID] = [:]

    private func main<T>(_ work: () -> T) -> T { DispatchQueue.main.sync(execute: work) }

    private static let rename = NSSelectorFromString("rename:")
    private let settings = SettingsClicker()
    /// Checked during long waits, so that Stop works at once.
    private let cancelled: () -> Bool
    init(cancelled: @escaping () -> Bool = { false }) { self.cancelled = cancelled }

    /// The result of a private getter, or nil where it no longer exists.
    private static func value(_ object: NSObject?, _ getter: String) -> NSObject? {
        let selector = NSSelectorFromString(getter)
        guard let object, object.responds(to: selector) else { return nil }
        return object.perform(selector)?.takeUnretainedValue() as? NSObject
    }

    private static var coordinator: NSObject? {
        guard let c = NSClassFromString("IOBluetoothCoreBluetoothCoordinator") as? NSObject.Type else { return nil }
        let selector = NSSelectorFromString("sharedInstance")
        return c.responds(to: selector) ? c.perform(selector)?.takeUnretainedValue() as? NSObject : nil
    }
    private static var central: CBCentralManager? { value(coordinator, "centralManager") as? CBCentralManager }
    private static var agent: NSObject? { value(central, "sharedPairingAgent") }

    private static func lowEnergyPaired() -> [CBPeripheral] {
        value(agent, "retrievePairedPeers") as? [CBPeripheral] ?? []
    }

    private static func profile() -> [(device: Controller, gamepad: Bool, connected: Bool)] {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["-json", "SPBluetoothDataType"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parseDevices(data)
    }

    static func pairedControllers() -> [Controller] { profile().filter(\.gamepad).map(\.device) }

    static func pairedAddresses() -> Set<String> {
        func get() -> Set<String> {
            Set((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).compactMap { $0.addressString.map(normalize) })
        }
        return Thread.isMainThread ? get() : DispatchQueue.main.sync(execute: get)
    }

    func problem() -> String? {
        if [.denied, .restricted].contains(CBManager.authorization) {
            return "MacTools isn’t allowed to use Bluetooth. Allow it in System Settings → Privacy & Security → Bluetooth."
        }
        if !SettingsClicker.allowed {
            if SettingsClicker.pageHidden { return "MacTools can open the Bluetooth page, but macOS won’t let it see the devices there without Override System Protections." }
            return "MacTools needs permission to press Forget in System Settings for you. Allow it in Privacy & Security → \(SettingsClicker.permissionPage)."
        }
        return main {
            IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON ? nil : "Bluetooth is off."
        }
    }

    private func paired(_ address: String) -> IOBluetoothDevice? {
        let device = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice])?
            .first { $0.addressString.map(normalize) == address }
        if let device { note(device, address) }
        return device
    }

    private func note(_ device: IOBluetoothDevice, _ address: String) {
        if let p = Self.value(device, "peripheral") as? CBPeripheral { identifiers[address] = p.identifier }
    }

    private func lowEnergy(_ address: String) -> CBPeripheral? {
        guard let id = identifiers[address] else { return nil }
        return Self.lowEnergyPaired().first { $0.identifier == id }
    }

    func status(_ address: String) -> ControllerStatus {
        var listed: [String] = [], connected: [String] = []
        main {
            if let d = paired(address) {
                listed.append("IOBluetooth")
                if d.isConnected() { connected.append("IOBluetooth") }
            }
            if lowEnergy(address) != nil { listed.append("the Low Energy list") }
        }
        if let d = Self.profile().first(where: { $0.device.address == address }) {
            listed.append(ControllerStatus.slowList)
            if d.connected { connected.append(ControllerStatus.slowList) }
        }
        return ControllerStatus(listedIn: listed, connectedIn: connected)
    }

    func forget(_ address: String, log: (String) -> Void) -> Bool {
        // The entry can be on one list and not another.
        guard let name = main({ paired(address)?.name }) ?? Self.profile().first(where: { $0.device.address == address })?.device.name
        else {
            log("No list gives its name, which is needed to find it in System Settings")
            return false
        }
        return settings.forget(name, log: log)
    }

    func refresh(log: (String) -> Void) {
        log("Reopening System Settings before the next try")
        settings.startAfresh()
    }

    func scan(for wanted: Controller, seconds: Double, log: (String) -> Void) -> [Controller] {
        let search = Search(wanted: wanted.address)
        let inquiry = main { () -> IOBluetoothDeviceInquiry? in
            guard let i = IOBluetoothDeviceInquiry(delegate: search) else { return nil }
            // Newer Xbox controllers are Low Energy, older ones Classic.
            i.searchType = kIOBluetoothDeviceSearchClassic.rawValue | kIOBluetoothDeviceSearchLE.rawValue
            i.inquiryLength = UInt8(seconds)
            i.updateNewDeviceNames = false
            i.start()
            return i
        }
        // The Bluetooth page often lists a controller that the search above misses.
        let end = now() + seconds
        var onPage = false
        repeat {
            onPage = settings.offers(wanted.name, log: log)
            if onPage { log("System Settings lists it") }
            let says = settings.row(wanted.name).text
            if says != lastSaid { log("The page says: \(says)") }
            lastSaid = says
        } while !onPage && !cancelled() && search.seen.wait(timeout: .now() + 1) == .timedOut && now() < end
        return main {
            inquiry?.stop()
            inquiry?.delegate = nil
            found = search.devices
            for (address, device) in found { note(device, address) }
            var all = found.map { Controller(address: $0.key, name: $0.value.name ?? "") }
            if onPage && found[wanted.address] == nil { all.append(wanted) }
            return all
        }
    }

    /// About the controller, on the Bluetooth page.
    private var lastSaid = ""

    let pairMethods = ["Connect in System Settings", "IOBluetooth"]

    func pair(_ controller: Controller, method: Int, log: (String) -> Void) -> Bool {
        // Only the page has seen it, if it isn't in `found`.
        if method == 0 || found[controller.address] == nil {
            guard settings.connect(controller.name, log: log) else { return false }
            // Searching meanwhile could disturb it, so wait for as long as macOS tries.
            let start = now()
            var last = "", lastListed = start
            while !cancelled() {
                if status(controller.address).paired { return true }
                let row = settings.row(controller.name), seconds = now() - start
                if row.text != last { log(String(format: "%.1f s: the page says: ", seconds) + row.text) }
                last = row.text
                if row.listed { lastListed = now() }
                guard keepWaiting(offered: row.offered, unseen: now() - lastListed, seconds: seconds) else { break }
                wait(seconds: 0.5)
            }
            log(String(format: "Not paired after %.0f seconds", now() - start))
            return false
        }
        guard let device = found[controller.address] else {
            log("It disappeared")
            return false
        }
        let attempt = Attempt()
        let (pair, status) = main { () -> (IOBluetoothDevicePair?, IOReturn) in
            let p = IOBluetoothDevicePair(device: device)
            p?.delegate = attempt
            return (p, p?.start() ?? kIOReturnError)
        }
        guard status == kIOReturnSuccess else {
            log("Pairing didn’t start: \(describe(status))")
            return false
        }
        let answered = attempt.done.wait(timeout: .now() + 20) == .success
        let (steps, result) = main { (attempt.steps, attempt.status) }
        steps.forEach(log)
        if answered && result == kIOReturnSuccess { return true }
        if !answered { log("No answer after 20 seconds") }
        main { pair?.stop() }
        return false
    }

    func connect(_ address: String, log: (String) -> Void) {
        log(main {
            if let p = lowEnergy(address), let central = Self.central {
                central.connect(p)
                return "Asked Core Bluetooth to connect"
            }
            guard let d = paired(address) else { return "Nothing to connect to" }
            // With a target it doesn't block the main thread.
            return "Asked IOBluetooth to connect: \(describe(d.openConnection(connector)))"
        })
    }
    private let connector = Connector()

    func rename(_ address: String, to name: String) -> Bool {
        let sent = main { () -> Bool in
            guard let d = paired(address) else { return false }
            if d.name == name { return true }
            guard d.responds(to: Self.rename) else { return false }
            d.perform(Self.rename, with: name)
            return true
        }
        guard sent else { return false }
        for _ in 0..<6 {
            if main({ paired(address)?.name }) == name { return true }
            wait(seconds: 0.5)
        }
        return false
    }

    func wait(seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
    func now() -> Double { ProcessInfo.processInfo.systemUptime }
}

private func describe(_ status: IOReturn) -> String {
    if status == kIOReturnSuccess { return "OK" }
    let text = mach_error_string(status).map { String(cString: $0) } ?? "unknown"
    return "error 0x\(String(UInt32(bitPattern: status), radix: 16)) (\(text))"
}

private final class Search: NSObject, IOBluetoothDeviceInquiryDelegate {
    let wanted: String
    let seen = DispatchSemaphore(value: 0)
    var devices: [String: IOBluetoothDevice] = [:]
    init(wanted: String) { self.wanted = wanted }

    func deviceInquiryDeviceFound(_ sender: IOBluetoothDeviceInquiry!, device: IOBluetoothDevice!) {
        guard let device, let address = device.addressString.map(normalize) else { return }
        devices[address] = device
        if address == wanted { seen.signal() }
    }
}

private final class Attempt: NSObject, IOBluetoothDevicePairDelegate {
    let done = DispatchSemaphore(value: 0)
    var status: IOReturn = kIOReturnSuccess
    var steps: [String] = []
    private let start = Date()

    private func step(_ s: String) { steps.append(String(format: "%.1f s: ", Date().timeIntervalSince(start)) + s) }

    func devicePairingStarted(_ sender: Any!) { step("pairing started") }
    func devicePairingConnecting(_ sender: Any!) { step("connecting") }
    func devicePairingConnected(_ sender: Any!) { step("connected") }
    func devicePairingPINCodeRequest(_ sender: Any!) { step("it asked for a PIN, which controllers don’t have") }

    /// Controllers have no screen, so there is no number to compare.
    func devicePairingUserConfirmationRequest(_ sender: Any!, numericValue: BluetoothNumericValue) {
        step("confirmed the pairing")
        (sender as? IOBluetoothDevicePair)?.replyUserConfirmation(true)
    }

    func devicePairingFinished(_ sender: Any!, error: IOReturn) {
        step("finished: \(describe(error))")
        status = error
        done.signal()
    }
}

private final class Connector: NSObject {
    @objc func connectionComplete(_ device: IOBluetoothDevice, status: IOReturn) {}
}

/// Controllers seen on this Mac, kept so that a forgotten one can still be chosen by name.
enum RememberedControllers {
    private static let key = "controllers"

    static func load() -> [Controller] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Controller].self, from: $0) } ?? []
    }

    static func save(_ list: [Controller]) {
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key) }
    }

    /// Takes in the paired ones. Slow enough to keep off the main thread.
    static func update() -> (all: [Controller], paired: Set<String>) {
        let paired = RealControllers.pairedControllers()
        let all = merge(remembered: load(), paired: paired)
        save(all)
        // Not those that are only left over.
        let real = RealControllers.pairedAddresses()
        return (all, Set(paired.map(\.address)).intersection(real))
    }

    /// After re-pairing, in case the controller's address changed.
    static func replace(_ old: Controller, with new: Controller) {
        save(merge(remembered: load().filter { $0.address != old.address && $0.address != new.address } + [new], paired: []))
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

struct LogLine: Identifiable {
    let id: Int
    let date: Date
    let text: String
    var line: String { date.formatted(.dateTime.hour().minute().second()) + "  " + text }
}

@MainActor
final class ControllersModel: ObservableObject {
    @Published private(set) var controllers = RememberedControllers.load()
    @Published private(set) var paired: Set<String> = []
    /// The controller being forgotten or re-paired.
    @Published private(set) var current: Controller?
    @Published private(set) var message: String?
    @Published private(set) var ok = true
    @Published private(set) var log: [LogLine] = []
    /// Waiting to be allowed to press buttons in System Settings.
    @Published private(set) var needsPermission = false
    @Published private(set) var refreshing = false
    private var stopFlag = Flag()

    /// Also picks up controllers paired in System Settings since the last time.
    func reload() {
        refreshing = true
        Task.detached {
            let (all, paired) = RememberedControllers.update()
            await MainActor.run {
                self.controllers = all
                self.paired = paired
                self.refreshing = false
            }
        }
    }

    /// Left alone during a run, which reloads the list when it ends.
    func refresh() {
        if current == nil && !refreshing { reload() }
    }

    func repair(_ controller: Controller, goal: Goal) {
        guard current == nil else { return }
        current = controller
        message = "Starting…"
        log = []
        needsPermission = !SettingsClicker.allowed
        if needsPermission {
            message = "Waiting for your permission to control System Settings"
            // Opening the page now would cover the steps to follow there.
            if !SettingsClicker.addedByHand { askForPermission() }
        }
        let stop = Flag()
        stopFlag = stop
        // A thread of its own, as it blocks for minutes.
        Thread.detachNewThread {
            while !SettingsClicker.allowed && !stop.isSet { Thread.sleep(forTimeInterval: 0.5) }
            DispatchQueue.main.async {
                self.needsPermission = false
                if !stop.isSet { NSApp.activate(ignoringOtherApps: true) }
            }
            if stop.isSet {
                DispatchQueue.main.async { (self.current, self.ok, self.message) = (nil, false, "Stopped.") }
                return
            }
            let known = RememberedControllers.update().all
            let file = RunLog(controller, goal)
            let outcome = Controllers.repair(RealControllers(cancelled: { stop.isSet }), controller, known: known, goal: goal, cancelled: { stop.isSet }) { event in
                let now = Date()
                file.add(event)
                DispatchQueue.main.async {
                    switch event {
                    case .status(let s):
                        if !stop.isSet { self.message = s }
                        // It can be taken away half way.
                        self.needsPermission = !SettingsClicker.allowed
                    case .log(let s): self.log.append(LogLine(id: self.log.count, date: now, text: s))
                    }
                }
            }
            if let new = outcome.controller { RememberedControllers.replace(controller, with: new) }
            DispatchQueue.main.async {
                self.current = nil
                self.ok = outcome.ok
                self.message = outcome.message
                self.reload()
            }
            file.finish(outcome)
        }
    }

    func askForPermission() { SettingsClicker.askForPermission() }

    func showLogs() {
        try? FileManager.default.createDirectory(at: RunLog.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(RunLog.folder)
    }

    func stop() {
        stopFlag.set()
        message = "Stopping…"
    }

    func removeFromList(_ controller: Controller) {
        controllers.removeAll { $0 == controller }
        RememberedControllers.save(controllers)
    }
}

/// `MacTools controllers` in a terminal.
func controllersCommand(_ args: [String]) -> Never {
    let (all, paired) = RememberedControllers.update()
    if args.isEmpty || args == ["list"] {
        if all.isEmpty { print("No controllers. Pair one in System Settings first.") }
        for c in all { print("\(c.name)  \(paired.contains(c.address) ? "paired" : "not paired")") }
        exit(0)
    }
    guard args.count == 2, let goal = ["repair": Goal.paired, "forget": .forgotten][args[0]] else { fail(usage) }
    guard let c = all.first(where: { $0.name.caseInsensitiveCompare(args[1]) == .orderedSame }) else {
        fail("no controller called \(args[1]). There is: \(all.map(\.name).joined(separator: ", "))")
    }
    // Shown as it happens, even through a pipe.
    setlinebuf(stdout)
    Thread.detachNewThread {
        var last = ""
        let file = RunLog(c, goal)
        let outcome = repair(RealControllers(), c, known: all, goal: goal, cancelled: { false }) {
            file.add($0)
            switch $0 {
            case .status(let s):
                if s != last { print(s) }
                last = s
            case .log(let s): print("    " + LogLine(id: 0, date: Date(), text: s).line)
            }
        }
        if let new = outcome.controller { RememberedControllers.replace(c, with: new) }
        print(outcome.message)
        file.finish(outcome)
        print("Log: \(file.url.path)")
        if !outcome.ok { exit(1) }
        exit(0)
    }
    // Not dispatchMain(): IOBluetooth needs the main run loop.
    while true { RunLoop.main.run(mode: .default, before: .distantFuture) }
}
