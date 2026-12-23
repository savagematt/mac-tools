// The AirDrop radio (awdl0) shares the Wi-Fi hardware, and while it's up it
// causes dropped frames in a stream over Wi-Fi.
import Darwin
import Foundation

public protocol RadioSystem {
    /// Whether awdl0 is up. Nil if this Mac has no such interface.
    func radioIsUp() -> Bool?
    /// Asks for an administrator password. False if that was refused or failed.
    func setRadio(up: Bool) -> Bool
}

public func setAirDropRadio(_ system: RadioSystem, up: Bool) -> Outcome {
    let name = up ? "on" : "off"
    guard system.radioIsUp() != nil else {
        return Outcome(ok: false, message: "This Mac has no AirDrop radio interface (awdl0).")
    }
    guard system.setRadio(up: up) else {
        return Outcome(ok: false, message: "The AirDrop radio wasn't turned \(name): no administrator permission.")
    }
    guard system.radioIsUp() == up else {
        return Outcome(ok: false, message: "The AirDrop radio didn't stay \(name). macOS may have changed it back.")
    }
    return Outcome(ok: true, message: "AirDrop radio turned \(name).")
}

extension RealSystem: RadioSystem {
    public func radioIsUp() -> Bool? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var next = list
        while let entry = next {
            if String(cString: entry.pointee.ifa_name) == "awdl0" {
                return entry.pointee.ifa_flags & UInt32(IFF_UP) != 0
            }
            next = entry.pointee.ifa_next
        }
        return nil
    }

    public func setRadio(up: Bool) -> Bool {
        if setRadioSilently(up: up) { return true }
        // The command is fixed text apart from one of two words.
        return run("/usr/bin/osascript", ["-e", """
            do shell script "/sbin/ifconfig awdl0 \(up ? "up" : "down")" \
            with prompt "MacTools wants to turn the AirDrop radio \(up ? "on" : "off")." with administrator privileges
            """]).status == 0
    }
}
