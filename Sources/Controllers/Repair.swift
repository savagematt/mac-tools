// Forgets a game controller and pairs with it again, retrying the steps that
// macOS often needs several goes at.
import Foundation

public struct Controller: Codable, Hashable, Identifiable, Sendable {
    /// Lowercase, with dashes: "ac-8e-bd-00-00-00".
    public var address: String
    public var name: String
    public var id: String { address }

    public init(address: String, name: String) {
        self.address = normalize(address)
        self.name = name
    }
}

public func normalize(_ address: String) -> String {
    address.lowercased().replacingOccurrences(of: ":", with: "-")
}

/// What re-pairing needs from the system, so that it can be tested without it.
public protocol ControllerSystem {
    /// Why Bluetooth can't be used, if it can't.
    func problem() -> String?
    func isPaired(_ address: String) -> Bool
    func forget(_ address: String)
    /// Devices ready to pair. Returns early once `address` is seen.
    func scan(for address: String, seconds: Double) -> [Controller]
    /// Pairs with a device from the last scan. Nil if it worked, or what went wrong.
    func pair(_ address: String) -> String?
    func isConnected(_ address: String) -> Bool
    func connect(_ address: String)
    /// False if macOS didn't keep the name.
    func rename(_ address: String, to name: String) -> Bool
    func wait(seconds: Double)
}

public struct RepairOutcome: Equatable, Sendable {
    public var ok: Bool
    public var message: String
    /// The controller as it is now paired.
    public var controller: Controller?
}

let forgetTries = 5
let pairTries = 6
/// Long, as short scans often miss devices. One that sees the controller ends early.
let scanSeconds = 12.0
/// Two minutes without seeing the controller.
let emptyScans = 10
/// Scans that see only an Xbox controller with an unknown address before using it.
let unknownScans = 2

/// `known` are all the controllers with names, so that the wrong one isn't used.
public func repair(_ system: ControllerSystem, _ wanted: Controller, known: [Controller],
                   cancelled: () -> Bool, progress: (String) -> Void) -> RepairOutcome {
    func failed(_ message: String) -> RepairOutcome { RepairOutcome(ok: false, message: message, controller: nil) }
    let stopped = failed("Stopped. \(wanted.name) isn’t paired with this Mac now.")

    if let problem = system.problem() { return failed(problem) }
    progress("Forgetting \(wanted.name)…")
    guard forget(system, wanted.address) else {
        return failed("macOS wouldn’t forget \(wanted.name). Turn Bluetooth off and on, then try again.")
    }

    let ask = "Hold the small pair button on top of \(wanted.name) until the Xbox light flashes fast."
    var lastProblem: String?
    var tries = 0, empty = 0, unknown = 0
    progress(ask)
    while tries < pairTries {
        if cancelled() { return stopped }
        let found = system.scan(for: wanted.address, seconds: scanSeconds)
        if cancelled() { return stopped }

        var target = found.first { $0.address == wanted.address }
        if target == nil {
            let xboxes = found.filter { $0.name.localizedCaseInsensitiveContains("xbox") }
            let strangers = xboxes.filter { x in !known.contains { $0.address == x.address } }
            if strangers.count == 1 {
                unknown += 1
                if unknown >= unknownScans { target = strangers[0] }
            } else {
                unknown = 0
            }
            if target == nil {
                empty += 1
                if empty >= emptyScans {
                    return failed("\(wanted.name) never showed up in pairing mode."
                        + (lastProblem.map { " Before that: \($0)." } ?? "") + " It’s forgotten, so just try again.")
                }
                if let other = xboxes.compactMap({ x in known.first { $0.address == x.address } }).first {
                    progress("That’s \(other.name) in pairing mode. \(ask)")
                } else if tries > 0 {
                    progress("Lost sight of it. \(ask)")
                } else {
                    progress(ask)
                }
                continue
            }
        }
        guard let target else { continue }

        tries += 1
        empty = 0
        progress("Found it. Pairing" + (tries > 1 ? ", try \(tries) of \(pairTries)…" : "…"))
        if let problem = system.pair(target.address) {
            lastProblem = problem
        } else {
            progress("Paired. Checking that it stays connected…")
            if staysConnected(system, target.address, cancelled: cancelled) {
                let named = system.rename(target.address, to: wanted.name)
                return RepairOutcome(ok: true, message: "\(wanted.name) is paired and connected."
                    + (named ? "" : " macOS lists it under its original name."),
                    controller: Controller(address: target.address, name: wanted.name))
            }
            lastProblem = "it paired but didn’t stay connected"
        }
        // A half-made pairing stops the next try from working.
        guard forget(system, target.address) else {
            return failed("Pairing failed, and macOS wouldn’t forget the attempt. Turn Bluetooth off and on, then try again.")
        }
    }
    return failed("Couldn’t pair with \(wanted.name) after \(pairTries) tries: \(lastProblem ?? "unknown problem"). "
        + "Turn the controller off and on, then try again.")
}

/// Forgetting sometimes doesn't take the first time.
func forget(_ system: ControllerSystem, _ address: String) -> Bool {
    for _ in 0..<forgetTries {
        guard system.isPaired(address) else { return true }
        system.forget(address)
        for _ in 0..<4 where system.isPaired(address) { system.wait(seconds: 0.5) }
    }
    return !system.isPaired(address)
}

/// A bad pairing often connects and drops again, so wait for five good seconds.
func staysConnected(_ system: ControllerSystem, _ address: String, cancelled: () -> Bool) -> Bool {
    var good = 0
    for second in 0..<15 {
        if cancelled() { return false }
        if system.isConnected(address) && system.isPaired(address) {
            good += 1
            if good == 5 { return true }
        } else {
            good = 0
            if second % 5 == 3 { system.connect(address) }
        }
        system.wait(seconds: 1)
    }
    return false
}

/// The paired game controllers in `system_profiler -json SPBluetoothDataType`.
public func parseControllers(_ json: Data) -> [Controller] {
    guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
          let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
    var found: [Controller] = []
    for section in sections {
        for key in ["device_connected", "device_not_connected"] {
            for entry in section[key] as? [[String: Any]] ?? [] {
                for (name, value) in entry {
                    guard let device = value as? [String: Any], device["device_minorType"] as? String == "Gamepad",
                          let address = device["device_address"] as? String else { continue }
                    found.append(Controller(address: address, name: name))
                }
            }
        }
    }
    return found
}

/// Adds the paired controllers to the remembered ones, taking their current names
/// unless macOS has gone back to the original one.
public func merge(remembered: [Controller], paired: [Controller]) -> [Controller] {
    var all = remembered
    for c in paired {
        if let i = all.firstIndex(where: { $0.address == c.address }) {
            if c.name != "Xbox Wireless Controller" { all[i].name = c.name }
        } else {
            all.append(c)
        }
    }
    return all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}
