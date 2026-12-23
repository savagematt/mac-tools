// Recovers Moonlight when it hangs on launch because macOS's game controller
// service (gamecontrollerd) has a stuck virtual controller.
import Foundation

/// What bumping needs from the system, so that it can be tested without it.
public protocol System {
    func moonlightPids() -> [Int32]
    func kill(_ pid: Int32)
    /// Asks for an administrator password. False if that was refused or failed.
    func restartControllerServices() -> Bool
    func openMoonlight() -> Bool
    /// The `ps` state of a process, such as "S" or "U".
    func state(of pid: Int32) -> String
    func wait(seconds: Double)
}

public struct Outcome: Equatable, Sendable {
    public var ok: Bool
    public var message: String
}

public func bump(_ system: System, reopen: Bool, progress: (String) -> Void) -> Outcome {
    let pids = system.moonlightPids()
    if !pids.isEmpty {
        progress("Quitting Moonlight…")
        pids.forEach(system.kill)
    }

    progress("Restarting game controller services…")
    guard system.restartControllerServices() else {
        return Outcome(ok: false, message: "The controller services weren't restarted: no administrator permission.")
    }

    for _ in 0..<10 where !system.moonlightPids().isEmpty { system.wait(seconds: 1) }
    // A process killed while stuck in the kernel can linger.
    if !system.moonlightPids().isEmpty {
        system.moonlightPids().forEach(system.kill)
        system.wait(seconds: 2)
    }
    let stuck = system.moonlightPids()
    if !stuck.isEmpty {
        let list = stuck.map(String.init).joined(separator: ", ")
        return Outcome(ok: false, message: "Moonlight is still stuck (PID \(list)). Turn off or unplug the controllers and try again; if that fails, restart the Mac.")
    }

    guard reopen else { return Outcome(ok: true, message: "Moonlight cleared.") }
    progress("Reopening Moonlight…")
    guard system.openMoonlight() else { return Outcome(ok: false, message: "Cleared, but Moonlight couldn't be opened.") }
    system.wait(seconds: 5)
    guard let pid = system.moonlightPids().first else {
        return Outcome(ok: false, message: "Moonlight quit straight after reopening.")
    }
    if system.state(of: pid).hasPrefix("U") {
        return Outcome(ok: false, message: "Moonlight is hanging again. Turn the controller off and retry.")
    }
    return Outcome(ok: true, message: "Moonlight reopened.")
}

public struct RealSystem: System, Sendable {
    public init() {}

    /// Anything still going after `timeout` seconds is stopped.
    func run(_ path: String, _ args: [String], timeout: Double? = nil) -> (status: Int32, output: String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = pipe
        p.standardInput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (-1, "") }
        let pid = p.processIdentifier
        let stop = DispatchWorkItem { _ = Foundation.kill(pid, SIGKILL) }
        if let timeout { DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop) }
        defer { stop.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func moonlightPids() -> [Int32] {
        run("/usr/bin/pgrep", ["-x", "Moonlight"]).output.split(separator: "\n").compactMap { Int32($0) }
    }

    public func kill(_ pid: Int32) { _ = Foundation.kill(pid, SIGKILL) }

    public func restartControllerServices() -> Bool {
        // killall fails if neither is running, which is fine: launchd starts them on demand.
        run("/usr/bin/osascript", ["-e", """
            do shell script "/usr/bin/killall -9 gamecontrollerd gamecontrolleragentd || true" \
            with prompt "MacTools wants to restart the game controller services." with administrator privileges
            """]).status == 0
    }

    public func openMoonlight() -> Bool { run("/usr/bin/open", ["-a", "Moonlight"]).status == 0 }

    public func state(of pid: Int32) -> String { run("/bin/ps", ["-o", "stat=", "-p", String(pid)]).output }

    public func wait(seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
}
