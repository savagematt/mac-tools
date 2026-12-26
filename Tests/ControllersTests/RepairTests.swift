import Foundation
import Testing
@testable import Controllers

private let blue = Controller(address: "AC:8E:BD:00:00:01", name: "Blue XBox")
private let red = Controller(address: "3C:FA:06:00:00:02", name: "Red XBox")
private func original(_ address: String) -> Controller { Controller(address: address, name: "Xbox Wireless Controller") }

private final class Fake: ControllerSystem {
    var off = false
    var paired: Set<String> = [blue.address, red.address]
    var forgetsNeeded = 1
    var forgets = 0
    /// What each scan finds; the last one repeats.
    var scans: [[Controller]] = [[original(blue.address)]]
    var scanCount = 0
    /// What goes wrong in each try at pairing.
    var pairProblems: [String?] = []
    var pairCount = 0
    /// How many of the first pairings connect and then drop.
    var drops = 0
    var secondsSincePair = 0.0
    var keepsNames = true
    var names: [String: String] = [:]

    func problem() -> String? { off ? "Bluetooth is off." : nil }
    func isPaired(_ a: String) -> Bool { paired.contains(a) }
    func forget(_ a: String) {
        forgets += 1
        if forgets >= forgetsNeeded { paired.remove(a) }
    }
    func scan(for a: String, seconds: Double) -> [Controller] {
        defer { scanCount += 1 }
        return scans[min(scanCount, scans.count - 1)]
    }
    func pair(_ a: String) -> String? {
        defer { pairCount += 1 }
        secondsSincePair = 0
        // A failed try can leave half a pairing behind.
        paired.insert(a)
        return pairCount < pairProblems.count ? pairProblems[pairCount] : nil
    }
    func isConnected(_ a: String) -> Bool { pairCount > drops || secondsSincePair < 3 }
    func connect(_ a: String) {}
    func rename(_ a: String, to name: String) -> Bool { names[a] = name; return keepsNames }
    func wait(seconds: Double) { secondsSincePair += seconds }

    func run(_ c: Controller = blue, cancelled: () -> Bool = { false }) -> (RepairOutcome, [String]) {
        var steps: [String] = []
        return (repair(self, c, known: [blue, red], cancelled: cancelled) { steps.append($0) }, steps)
    }
}

@Test func forgetsPairsAndPutsTheNameBack() {
    let fake = Fake()
    let (outcome, _) = fake.run()
    #expect(outcome == RepairOutcome(ok: true, message: "Blue XBox is paired and connected.", controller: blue))
    #expect(fake.forgets == 1)
    #expect(fake.names == [blue.address: "Blue XBox"])
    #expect(fake.paired.contains(red.address))
}

@Test func keepsForgettingUntilItTakes() {
    let fake = Fake()
    fake.forgetsNeeded = 3
    #expect(fake.run().0.ok)
    fake.paired = [blue.address]
    fake.forgets = 0
    fake.forgetsNeeded = 100
    #expect(fake.run().0.message.contains("wouldn’t forget"))
}

@Test func retriesFailedPairings() {
    let fake = Fake()
    fake.pairProblems = ["error 1", "error 2"]
    fake.drops = 3
    #expect(fake.run().0.ok)
    #expect(fake.pairCount == 4)
    // Once to start with, then after each failure.
    #expect(fake.forgets == 4)
}

@Test func givesUpAndSaysWhy() {
    let fake = Fake()
    fake.pairProblems = Array(repeating: "error 5", count: 20)
    let (outcome, _) = fake.run()
    #expect(!outcome.ok)
    #expect(outcome.message.contains("error 5"))
    #expect(fake.pairCount == pairTries)
    #expect(!fake.paired.contains(blue.address))
}

@Test func waitsForPairingMode() {
    let fake = Fake()
    fake.scans = [[], [], [original(blue.address)]]
    #expect(fake.run().0.ok)
    fake.scanCount = 0
    fake.scans = [[]]
    let (outcome, _) = fake.run()
    #expect(outcome.message.contains("never showed up"))
    #expect(fake.scanCount == emptyScans)
}

@Test func doesNotUseAnotherKnownController() {
    let fake = Fake()
    fake.scans = [[original(red.address)]]
    let (outcome, steps) = fake.run()
    #expect(!outcome.ok)
    #expect(fake.pairCount == 0)
    #expect(steps.contains { $0.hasPrefix("That’s Red XBox") })
}

@Test func usesAnUnknownXboxControllerOnlyIfItIsTheOnlyOne() {
    let fake = Fake()
    let stranger = original("0c-35-26-00-00-09")
    fake.scans = [[stranger]]
    let (outcome, _) = fake.run()
    #expect(outcome.controller == Controller(address: stranger.address, name: "Blue XBox"))
    #expect(fake.scanCount == unknownScans)

    let two = Fake()
    two.scans = [[stranger, original("0c-35-26-00-00-08")]]
    #expect(!two.run().0.ok)
    #expect(two.pairCount == 0)

    let tv = Fake()
    tv.scans = [[Controller(address: "00-00-00-00-00-07", name: "65\" QLED")]]
    #expect(!tv.run().0.ok)
    #expect(tv.pairCount == 0)
}

@Test func stopsWhenCancelledAndWhenBluetoothIsOff() {
    let fake = Fake()
    #expect(fake.run(cancelled: { true }).0.message.hasPrefix("Stopped"))
    #expect(fake.pairCount == 0)
    let off = Fake()
    off.off = true
    #expect(off.run().0.message == "Bluetooth is off.")
    #expect(off.forgets == 0)
}

@Test func saysWhenTheNameWasNotKept() {
    let fake = Fake()
    fake.keepsNames = false
    let (outcome, _) = fake.run()
    #expect(outcome.ok)
    #expect(outcome.message.contains("original name"))
}

@Test func listsOnlyGamepads() {
    let json = """
        {"SPBluetoothDataType":[{"controller_properties":{"controller_state":"attrib_on"},
        "device_connected":[{"Blue XBox":{"device_address":"AC:8E:BD:00:00:01","device_minorType":"Gamepad"}}],
        "device_not_connected":[{"Mouse":{"device_address":"00:00:00:00:00:03","device_minorType":"Mouse"}},
        {"Snug":{"device_address":"00:00:00:00:00:04"}},
        {"Red XBox":{"device_address":"3C:FA:06:00:00:02","device_minorType":"Gamepad"}}]}]}
        """
    #expect(parseControllers(Data(json.utf8)) == [blue, red])
    #expect(parseControllers(Data("nonsense".utf8)).isEmpty)
}

@Test func remembersNamesOfForgottenControllers() {
    #expect(merge(remembered: [red, blue], paired: []) == [blue, red])
    #expect(merge(remembered: [blue], paired: [original(blue.address), red]) == [blue, red])
    let renamed = Controller(address: blue.address, name: "Navy")
    #expect(merge(remembered: [blue], paired: [renamed]) == [renamed])
}
