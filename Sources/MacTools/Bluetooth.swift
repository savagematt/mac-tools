// Forgetting and pairing with controllers, through IOBluetooth. Forgetting and
// renaming have no public API, so those calls are checked for before use.
import Controllers
import CoreBluetooth
import Foundation
import IOBluetooth

/// Call from a background thread: IOBluetooth is used on the main one, which must
/// be free to run.
final class RealControllers: ControllerSystem {
    /// Devices from the last scan. Pairing needs these objects, not new ones.
    private var found: [String: IOBluetoothDevice] = [:]

    private func main<T>(_ work: () -> T) -> T { DispatchQueue.main.sync(execute: work) }

    /// Private, as `blueutil --unpair` uses.
    private static let removeSelector = NSSelectorFromString("remove")
    private static let renameSelector = NSSelectorFromString("rename:")

    static func pairedControllers() -> [Controller] {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["-json", "SPBluetoothDataType"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parseControllers(data)
    }

    func problem() -> String? {
        if [.denied, .restricted].contains(CBManager.authorization) {
            return "MacTools isn’t allowed to use Bluetooth. Allow it in System Settings → Privacy & Security → Bluetooth."
        }
        return main {
            if IOBluetoothHostController.default()?.powerState != kBluetoothHCIPowerStateON { return "Bluetooth is off." }
            if !IOBluetoothDevice.instancesRespond(to: Self.removeSelector) {
                return "This version of macOS doesn’t let apps forget Bluetooth devices."
            }
            return nil
        }
    }

    private func paired(_ address: String) -> IOBluetoothDevice? {
        (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice])?
            .first { $0.addressString.map(normalize) == address }
    }

    func isPaired(_ address: String) -> Bool { main { paired(address) != nil } }

    func forget(_ address: String) {
        main { _ = paired(address)?.perform(Self.removeSelector) }
    }

    func scan(for address: String, seconds: Double) -> [Controller] {
        let search = Search(wanted: address)
        let inquiry = main { () -> IOBluetoothDeviceInquiry? in
            guard let i = IOBluetoothDeviceInquiry(delegate: search) else { return nil }
            // Newer Xbox controllers are Low Energy, older ones Classic.
            i.searchType = kIOBluetoothDeviceSearchClassic.rawValue | kIOBluetoothDeviceSearchLE.rawValue
            i.inquiryLength = UInt8(seconds)
            i.updateNewDeviceNames = false
            i.start()
            return i
        }
        _ = search.seen.wait(timeout: .now() + seconds)
        return main {
            inquiry?.stop()
            inquiry?.delegate = nil
            found = search.devices
            return search.devices.map { Controller(address: $0.key, name: $0.value.name ?? "") }
        }
    }

    func pair(_ address: String) -> String? {
        guard let device = found[address] else { return "it disappeared" }
        let attempt = Attempt()
        let (pair, status) = main { () -> (IOBluetoothDevicePair?, IOReturn) in
            let p = IOBluetoothDevicePair(device: device)
            p?.delegate = attempt
            return (p, p?.start() ?? kIOReturnError)
        }
        guard status == kIOReturnSuccess else { return "pairing didn’t start (error \(hex(status)))" }
        let answered = attempt.done.wait(timeout: .now() + 20) == .success
        if answered && attempt.status == kIOReturnSuccess { return nil }
        // Go by whether it's paired: the answer can go missing.
        if !answered && isPaired(address) { return nil }
        main { pair?.stop() }
        return answered ? "macOS refused the pairing (error \(hex(attempt.status)))" : "pairing timed out"
    }

    private func hex(_ status: IOReturn) -> String { "0x" + String(UInt32(bitPattern: status), radix: 16) }

    func isConnected(_ address: String) -> Bool { main { paired(address)?.isConnected() == true } }

    func connect(_ address: String) {
        // With a target it doesn't block the main thread.
        main { _ = paired(address)?.openConnection(connector) }
    }
    private let connector = Connector()

    func rename(_ address: String, to name: String) -> Bool {
        let sent = main { () -> Bool in
            guard let d = paired(address) else { return false }
            if d.name == name { return true }
            guard d.responds(to: Self.renameSelector) else { return false }
            d.perform(Self.renameSelector, with: name)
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

    func devicePairingFinished(_ sender: Any!, error: IOReturn) {
        status = error
        done.signal()
    }

    /// Controllers have no screen, so there is no number to compare.
    func devicePairingUserConfirmationRequest(_ sender: Any!, numericValue: BluetoothNumericValue) {
        (sender as? IOBluetoothDevicePair)?.replyUserConfirmation(true)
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
        return (all, Set(paired.map(\.address)))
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

@MainActor
final class ControllersModel: ObservableObject {
    @Published private(set) var controllers = RememberedControllers.load()
    @Published private(set) var paired: Set<String> = []
    /// The controller being re-paired.
    @Published private(set) var current: Controller?
    @Published private(set) var message: String?
    @Published private(set) var ok = true
    private var stopFlag = Flag()

    func reload() {
        Task.detached {
            let (all, paired) = RememberedControllers.update()
            await MainActor.run {
                self.controllers = all
                self.paired = paired
            }
        }
    }

    func repair(_ controller: Controller) {
        guard current == nil else { return }
        current = controller
        message = "Starting…"
        let stop = Flag()
        stopFlag = stop
        // A thread of its own, as it blocks for minutes.
        Thread.detachNewThread {
            let known = RememberedControllers.update().all
            let outcome = Controllers.repair(RealControllers(), controller, known: known, cancelled: { stop.isSet }) { step in
                DispatchQueue.main.async { self.message = step }
            }
            if let new = outcome.controller { RememberedControllers.replace(controller, with: new) }
            DispatchQueue.main.async {
                self.current = nil
                self.ok = outcome.ok
                self.message = outcome.message
                self.reload()
            }
        }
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
    guard args.count == 2, args[0] == "repair" else { fail(usage) }
    guard let c = all.first(where: { $0.name.caseInsensitiveCompare(args[1]) == .orderedSame }) else {
        fail("no controller called \(args[1]). There is: \(all.map(\.name).joined(separator: ", "))")
    }
    Thread.detachNewThread {
        var last = ""
        let outcome = repair(RealControllers(), c, known: all, cancelled: { false }) {
            if $0 != last { print($0) }
            last = $0
        }
        if let new = outcome.controller { RememberedControllers.replace(c, with: new) }
        if !outcome.ok { fail(outcome.message) }
        print(outcome.message)
        exit(0)
    }
    // Not dispatchMain(): IOBluetooth needs the main run loop.
    while true { RunLoop.main.run(mode: .default, before: .distantFuture) }
}
