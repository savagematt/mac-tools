// Where a bad stream is going wrong: the local network, or beyond the router.
import CoreWLAN
import Foundation

public struct Ping: Equatable, Sendable {
    public var sent: Int
    public var received: Int
    /// Milliseconds, one for each reply.
    public var times: [Double]

    public var average: Double { times.isEmpty ? 0 : times.reduce(0, +) / Double(times.count) }
    public var worst: Double { times.max() ?? 0 }
    public var lost: Double { sent == 0 ? 0 : Double(sent - received) / Double(sent) }
    /// Slow enough to upset a stream.
    public var spikes: Bool { worst > 50 }
}

/// Nil if this isn't the output of a ping that ran to the end.
public func parsePing(_ output: String) -> Ping? {
    var times: [Double] = []
    var counts: (Int, Int)?
    for line in output.split(separator: "\n") {
        if let r = line.range(of: "time="), let t = Double(line[r.upperBound...].prefix { $0 != " " }) {
            times.append(t)
        } else if line.contains("packets transmitted") {
            let words = line.split(separator: " ")
            if words.count > 3, let sent = Int(words[0]), let received = Int(words[3]) { counts = (sent, received) }
        }
    }
    return counts.map { Ping(sent: $0.0, received: $0.1, times: times) }
}

/// The bytes received so far, from `nettop -P -x -L 1 -J bytes_in`. Nil if it
/// printed no table.
public func parseBytesIn(_ output: String) -> Int64? {
    let rows = output.split(separator: "\n").map { $0.split(separator: ",", omittingEmptySubsequences: false) }
    guard let header = rows.firstIndex(where: { $0.contains("bytes_in") }),
          let column = rows[header].firstIndex(of: "bytes_in") else { return nil }
    return rows.dropFirst(header + 1).reduce(0) { $0 + ($1.count > column ? Int64($1[column]) ?? 0 : 0) }
}

/// The value of a "key: value" line from `route -n get`.
public func routeField(_ key: String, in output: String) -> String? {
    for line in output.split(separator: "\n") {
        let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2, parts[0] == key { return parts[1] }
    }
    return nil
}

public struct WiFi: Equatable, Sendable {
    public var interface: String
    /// dBm.
    public var signal: Int
    public var noise: Int
    /// Mbps.
    public var rate: Double
    public var channel: String
}

public protocol ConnectionSystem: Sendable {
    /// Nil when not connected to Wi-Fi.
    func wifi() -> WiFi?
    func router(wifi: WiFi?) -> String?
    /// The output of `route -n get` for an address.
    func route(to address: String) -> String
    /// The output of one ping a second for `count` seconds.
    func ping(_ address: String, count: Int) -> String
    func moonlightPids() -> [Int32]
    /// The output of nettop for the bytes Moonlight has received.
    func traffic(of pid: Int32) -> String
    func radioIsUp() -> Bool?
    func now() -> Date
    func wait(seconds: Double)
}

public enum StreamState: Equatable, Sendable {
    case notRunning, unknown, idle
    case receiving(mbps: Double)
}

public struct Measurements: Equatable, Sendable {
    public var wifi: WiFi?
    public var router: Ping?
    public var internet: Ping?
    public var stream = StreamState.notRunning
    public var radioUp: Bool?
    public var vpn = false
}

public let checkSeconds = 20
private let internetAddress = "1.1.1.1"

/// Takes about `checkSeconds`, measuring everything at once.
public func measure(_ system: ConnectionSystem) -> Measurements {
    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var measurements = Measurements()

        var value: Measurements { lock.withLock { measurements } }
        func store(_ change: (inout Measurements) -> Void) { lock.withLock { change(&measurements) } }
    }
    let box = Box(), group = DispatchGroup()
    func start(_ work: @escaping @Sendable () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async(group: group, execute: work)
    }

    let wifi = system.wifi()
    let router = system.router(wifi: wifi)
    let radio = system.radioIsUp()
    let vpn = routeField("interface", in: system.route(to: internetAddress))?.hasPrefix("utun") == true
    box.store {
        $0.wifi = wifi
        $0.radioUp = radio
        $0.vpn = vpn
    }
    if let router {
        start {
            let ping = parsePing(system.ping(router, count: checkSeconds))
            box.store { $0.router = ping }
        }
    }
    start {
        let ping = parsePing(system.ping(internetAddress, count: checkSeconds))
        box.store { $0.internet = ping }
    }
    start {
        let stream = measureStream(system)
        box.store { $0.stream = stream }
    }
    group.wait()
    return box.value
}

/// nettop's count only grows, so this takes the difference of two readings.
private func measureStream(_ system: ConnectionSystem) -> StreamState {
    guard let pid = system.moonlightPids().first else { return .notRunning }
    let start = system.now()
    let first = parseBytesIn(system.traffic(of: pid))
    system.wait(seconds: max(0, 10 - system.now().timeIntervalSince(start)))
    let again = system.now()
    let second = parseBytesIn(system.traffic(of: pid))
    let seconds = again.timeIntervalSince(start)
    guard let first, let second, second >= first, seconds > 0 else { return .unknown }
    let mbps = Double(second - first) * 8 / seconds / 1e6
    // With only its window open there's next to no traffic.
    return mbps < 0.5 ? .idle : .receiving(mbps: mbps)
}

public struct Report: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public var label: String
        public var value: String
        public var bad: Bool
    }
    public var verdict: String
    public var lines: [Line]
    public var advice: [String]
}

public func report(_ m: Measurements) -> Report {
    var lines: [Report.Line] = []
    func add(_ label: String, _ value: String, bad: Bool = false) {
        lines.append(.init(label: label, value: value, bad: bad))
    }
    func describe(_ ping: Ping?) -> String {
        guard let ping else { return "couldn’t measure" }
        guard ping.received > 0 else { return "no replies" }
        return String(format: "%.0f ms average, %.0f ms worst, %.0f%% lost", ping.average, ping.worst, ping.lost * 100)
    }
    func troubled(_ ping: Ping?) -> Bool { ping.map { $0.spikes || ($0.received > 0 && $0.lost > 0) } ?? false }

    add("To your router", describe(m.router), bad: troubled(m.router))
    add("To the internet", describe(m.internet), bad: troubled(m.internet))
    switch m.stream {
    case .notRunning: add("Stream", "Moonlight isn’t running")
    case .unknown: add("Stream", "couldn’t measure")
    case .idle: add("Stream", "not streaming")
    case .receiving(let mbps): add("Stream", String(format: "receiving %.1f Mbps", mbps))
    }
    if let w = m.wifi {
        add("Wi-Fi", "signal \(w.signal) dBm, noise \(w.noise) dBm, link \(Int(w.rate)) Mbps, \(w.channel)")
    } else {
        add("Wi-Fi", "not connected")
    }
    if let up = m.radioUp { add("AirDrop radio", up ? "on" : "off", bad: up && m.wifi != nil) }
    add("VPN", m.vpn ? "carries the internet traffic" : "not in use")

    let radio = m.radioUp == true && m.wifi != nil
    var advice: [String] = []
    let verdict: String
    // A router that answers nothing is no evidence either way.
    if let router = m.router, router.received > 0, router.spikes {
        verdict = "Your local network is delaying traffic."
        advice.append(m.wifi != nil ? "This points at the Wi-Fi, or what’s between it and the router."
                                    : "This points at the wiring between here and the router.")
    } else if let internet = m.internet, internet.received == 0 {
        verdict = "Nothing came back from the internet."
        advice.append("Check that this Mac is online. A VPN or firewall can also block pings.")
    } else if let internet = m.internet, internet.spikes || internet.lost > 0.05 {
        let local = (m.router?.received ?? 0) > 0
        verdict = local ? "The delay is beyond your router." : "Traffic to the internet is being delayed."
        advice.append(local ? "Look at the router, your internet provider\(m.vpn ? " or the VPN" : "")."
                            : "The router didn’t answer, so this can’t say whether it’s local.")
    } else if m.internet == nil {
        verdict = "The check couldn’t measure your connection."
    } else {
        verdict = "Pings look steady, which doesn’t rule out dropped frames."
        advice.append("If frames still drop, try a phone hotspot, then Ethernet.")
    }
    if radio { advice.insert("Turn off the AirDrop radio: it causes dropped frames on Wi-Fi.", at: 0) }
    advice.append("For the stream’s own figure, press Ctrl+Option+Shift+S in it and look at “Frames dropped by your network connection”.")
    return Report(verdict: verdict, lines: lines, advice: advice)
}

extension RealSystem: ConnectionSystem {
    public func wifi() -> WiFi? {
        guard let w = CWWiFiClient.shared().interface(), let name = w.interfaceName,
              w.rssiValue() != 0, let channel = w.wlanChannel() else { return nil }
        let band = switch channel.channelBand {
        case .band2GHz: "2.4 GHz"
        case .band5GHz: "5 GHz"
        case .band6GHz: "6 GHz"
        default: "unknown band"
        }
        return WiFi(interface: name, signal: w.rssiValue(), noise: w.noiseMeasurement(),
                    rate: w.transmitRate(), channel: "channel \(channel.channelNumber) (\(band))")
    }

    public func router(wifi: WiFi?) -> String? {
        // With a VPN on the default route may be the tunnel, so ask Wi-Fi first.
        if let wifi {
            let router = run("/usr/sbin/ipconfig", ["getoption", wifi.interface, "router"], timeout: 5).output
            if !router.isEmpty { return router }
        }
        return routeField("gateway", in: route(to: "default"))
    }

    public func route(to address: String) -> String {
        run("/sbin/route", ["-n", "get", address], timeout: 5).output
    }

    public func ping(_ address: String, count: Int) -> String {
        // No faster than one a second: routers limit their replies.
        run("/sbin/ping", ["-c", String(count), "-i", "1", address], timeout: Double(count) + 5).output
    }

    public func traffic(of pid: Int32) -> String {
        run("/usr/bin/nettop", ["-P", "-x", "-L", "1", "-J", "bytes_in", "-p", String(pid)], timeout: 8).output
    }

    public func now() -> Date { Date() }
}
