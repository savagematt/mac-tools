// What re-pairing a game controller needs from macOS. The loop that does it is in
// Loop.swift.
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

/// Where macOS says a controller is. Its lists don't always agree.
public struct ControllerStatus: Equatable, Sendable {
    /// The lists of paired devices that it's on.
    public var pairedIn: [String]
    /// The sources that say it's connected.
    public var connectedIn: [String]
    /// Lists that go on showing it although macOS has deleted the pairing, which
    /// they do for a controller in pairing mode. Forgetting it again only gets the
    /// answer "Not paired"; connecting it works.
    public var leftIn: [String]
    public var paired: Bool { !pairedIn.isEmpty }
    public var connected: Bool { !connectedIn.isEmpty }

    public init(pairedIn: [String], connectedIn: [String], leftIn: [String] = []) {
        self.pairedIn = pairedIn
        self.leftIn = leftIn
        self.connectedIn = connectedIn
    }

    var text: String {
        (paired ? "paired according to \(pairedIn.joined(separator: ", "))" : "not on any paired list")
            + (leftIn.isEmpty ? "" : ", but a leftover entry is in \(leftIn.joined(separator: ", "))")
            + (connected ? "; connected according to \(connectedIn.joined(separator: ", "))" : "; not connected")
    }
}

/// What re-pairing needs from the system, so that it can be tested without it.
/// `log` takes whatever macOS answers along the way.
public protocol ControllerSystem {
    /// Why Bluetooth can't be used, if it can't.
    func problem() -> String?
    func status(_ address: String) -> ControllerStatus
    func forget(_ address: String, log: (String) -> Void)
    /// Devices ready to pair. Returns early once `wanted` is seen.
    func scan(for wanted: Controller, seconds: Double, log: (String) -> Void) -> [Controller]
    /// The ways there are to pair; which one works varies.
    var pairMethods: [String] { get }
    /// Pairs with a device from the last scan. False if that failed.
    func pair(_ device: Controller, method: Int, log: (String) -> Void) -> Bool
    func connect(_ address: String, log: (String) -> Void)
    /// False if macOS didn't keep the name.
    func rename(_ address: String, to name: String) -> Bool
    func wait(seconds: Double)
    /// Seconds, from any starting point.
    func now() -> Double
}

public struct RepairOutcome: Equatable, Sendable {
    public var ok: Bool
    public var message: String
    /// The controller as it is now paired.
    public var controller: Controller?
}

public enum RepairEvent: Equatable, Sendable {
    /// What is happening now, or what the user should do.
    case status(String)
    /// A detail for the log.
    case log(String)
}

/// The paired game controllers in `system_profiler -json SPBluetoothDataType`.
public func parseControllers(_ json: Data) -> [Controller] {
    parseDevices(json).filter(\.gamepad).map(\.device)
}

/// Every device there, whatever its kind.
public func parseDevices(_ json: Data) -> [(device: Controller, gamepad: Bool, connected: Bool)] {
    guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
          let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
    var found: [(device: Controller, gamepad: Bool, connected: Bool)] = []
    for section in sections {
        for key in ["device_connected", "device_not_connected"] {
            for entry in section[key] as? [[String: Any]] ?? [] {
                for (name, value) in entry {
                    guard let device = value as? [String: Any],
                          let address = device["device_address"] as? String else { continue }
                    found.append((Controller(address: address, name: name),
                                  device["device_minorType"] as? String == "Gamepad", key == "device_connected"))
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
