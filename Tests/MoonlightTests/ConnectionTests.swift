import Foundation
import Testing
@testable import Moonlight

private let pingOutput = """
    PING 192.168.0.1 (192.168.0.1): 56 data bytes
    64 bytes from 192.168.0.1: icmp_seq=0 ttl=64 time=6.2 ms
    Request timeout for icmp_seq 1
    64 bytes from 192.168.0.1: icmp_seq=2 ttl=64 time=85.0 ms

    --- 192.168.0.1 ping statistics ---
    3 packets transmitted, 2 packets received, 33.3% packet loss
    round-trip min/avg/max/stddev = 6.200/45.600/85.000/39.400 ms
    """

private func nettop(_ bytes: Int) -> String { ",bytes_in,\nMoonlight.42,\(bytes),\n" }

private final class Fake: ConnectionSystem, @unchecked Sendable {
    var wifiNow: WiFi? = WiFi(interface: "en0", signal: -55, noise: -90, rate: 400, channel: "channel 36 (5 GHz)")
    var pids: [Int32] = [42]
    var readings = [nettop(1_000_000), nettop(13_500_000)]
    var clock = Date(timeIntervalSince1970: 0)

    func wifi() -> WiFi? { wifiNow }
    func router(wifi: WiFi?) -> String? { "192.168.0.1" }
    func route(to address: String) -> String { "   route to: \(address)\n  interface: utun4\n" }
    func ping(_ address: String, count: Int) -> String { pingOutput }
    func moonlightPids() -> [Int32] { pids }
    func traffic(of pid: Int32) -> String { readings.isEmpty ? "" : readings.removeFirst() }
    func radioIsUp() -> Bool? { true }
    func now() -> Date { clock }
    func wait(seconds: Double) { clock += seconds }
}

@Test func readsPingAndNettopOutput() {
    let ping = parsePing(pingOutput)
    #expect(ping == Ping(sent: 3, received: 2, times: [6.2, 85]))
    #expect(ping?.spikes == true)
    #expect(parsePing("ping: sendto: No route to host") == nil)
    #expect(parseBytesIn(nettop(5)) == 5)
    #expect(parseBytesIn("time,,bytes_in,\n10:00,a.1,7,\n10:00,b.2,3,\n") == 10)
    #expect(parseBytesIn(",bytes_in,\n") == 0)
    #expect(parseBytesIn("nettop: NStatManagerCreate failed") == nil)
}

@Test func measuresEverythingTogether() {
    let m = measure(Fake())
    #expect(m.router?.received == 2 && m.internet?.received == 2)
    #expect(m.stream == .receiving(mbps: 10))
    #expect(m.vpn && m.radioUp == true)
}

@Test func tellsWhetherItIsStreaming() {
    let idle = Fake()
    idle.readings = [nettop(1_000), nettop(2_000)]
    #expect(measure(idle).stream == .idle)
    let closed = Fake()
    closed.pids = []
    #expect(measure(closed).stream == .notRunning)
    let restarted = Fake()
    restarted.readings = [nettop(9_000_000), nettop(10)]
    #expect(measure(restarted).stream == .unknown)
}

@Test func saysWhereTheTroubleIs() {
    func ping(_ worst: Double, received: Int = 20) -> Ping {
        Ping(sent: 20, received: received, times: received == 0 ? [] : [5, worst])
    }
    var m = Measurements()
    m.wifi = Fake().wifiNow
    m.radioUp = true
    m.router = ping(90)
    m.internet = ping(120)
    #expect(report(m).verdict.contains("local network"))
    #expect(report(m).advice.first?.contains("AirDrop") == true)

    m.router = ping(8)
    #expect(report(m).verdict.contains("beyond your router"))

    // Clean pings are not a clean bill of health.
    m.internet = ping(20)
    #expect(report(m).verdict.contains("doesn’t rule out"))
    #expect(report(m).advice.first?.contains("AirDrop") == true)
    m.radioUp = false
    #expect(report(m).advice.allSatisfy { !$0.contains("AirDrop") })

    m.router = ping(0, received: 0)
    m.internet = ping(120)
    #expect(report(m).advice.contains { $0.contains("didn’t answer") })
    m.internet = ping(0, received: 0)
    #expect(report(m).verdict.contains("Nothing came back"))
}
