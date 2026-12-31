import Foundation
import Testing
@testable import Controllers

private let blue = Controller(address: "AC:8E:BD:00:00:01", name: "Blue XBox")
private let red = Controller(address: "3C:FA:06:00:00:02", name: "Red XBox")
private func original(_ address: String) -> Controller { Controller(address: address, name: "Xbox Wireless Controller") }

private final class Fake: ControllerSystem {
    var off = false
    var paired: Set<String> = [blue.address, red.address]
    /// Which way of pairing works, if only one does.
    var workingMethod: Int?
    var forgetsNeeded = 1
    var forgets = 0
    /// How many times a forgotten entry comes back, and how long that takes.
    var returns = 0
    var returnDelay = 1.0
    private var gone: (address: String, at: Double)?
    var clock = 0.0
    /// What each scan finds; the last one repeats.
    var scans: [[Controller]] = [[original(blue.address)]]
    var scanCount = 0
    /// How many of the first pairings fail, and then how many connect and drop.
    var refusals = 0
    var drops = 0
    var pairCount = 0
    /// Paired and working from the start, until forgotten.
    var working = false
    /// Still shown after it's forgotten.
    var leavesEntry = false
    private var pairedAt = 0.0
    var keepsNames = true
    var names: [String: String] = [:]
    let pairMethods = ["first way", "second way"]

    /// Off for a minute from this time.
    var offFrom = Double.infinity
    func problem() -> String? { off || (offFrom..<offFrom + 60).contains(clock) ? "Bluetooth is off." : nil }
    func status(_ a: String) -> ControllerStatus {
        if let g = gone, g.address == a, returns > 0, clock >= g.at + returnDelay {
            returns -= 1
            gone = nil
            paired.insert(a)
        }
        let connected = paired.contains(a) && forgets == 0 && working || paired.contains(a) && pairCount > refusals && (pairCount > refusals + drops || clock < pairedAt + 3)
        return ControllerStatus(pairedIn: (paired.contains(a) ? ["a list"] : []) + stubborn, connectedIn: connected ? ["a source"] : [],
                                leftIn: leavesEntry && !paired.contains(a) ? ["a slow list"] : [])
    }
    /// Lists that never take it off, and whether macOS can be asked to.
    var stubborn: [String] = []
    var reachable = true
    var refreshes = 0
    func refresh(log: (String) -> Void) { refreshes += 1 }
    func forget(_ a: String, log: (String) -> Void) -> Bool {
        forgets += 1
        guard reachable else { return false }
        if forgets >= forgetsNeeded {
            paired.remove(a)
            gone = (a, clock)
        }
        return true
    }
    func scan(for wanted: Controller, seconds: Double, log: (String) -> Void) -> [Controller] {
        defer { scanCount += 1 }
        clock += seconds
        return scans[min(scanCount, scans.count - 1)]
    }
    func pair(_ c: Controller, method: Int, log: (String) -> Void) -> Bool {
        let a = c.address
        if let workingMethod, method != workingMethod { return false }
        // The old pairing is really still there.
        if forgets < forgetsNeeded && paired.contains(a) { return false }
        pairCount += 1
        pairedAt = clock
        gone = nil
        // A failed try can leave half a pairing behind.
        paired.insert(a)
        if pairCount <= refusals { log("error 5") }
        return pairCount > refusals
    }
    func connect(_ a: String, log: (String) -> Void) {}
    func rename(_ a: String, to name: String) -> Bool { names[a] = name; return keepsNames }
    func wait(seconds: Double) { clock += seconds }
    func now() -> Double { clock }

    func run(_ c: Controller = blue, goal: Goal = .paired, cancelled: @escaping () -> Bool = { false }) -> (outcome: RepairOutcome, status: [String], log: [String]) {
        var status: [String] = [], log: [String] = []
        let outcome = repair(self, c, known: [blue, red], goal: goal,
                             // Not for ever, if the loop is broken.
                             cancelled: { cancelled() || self.clock > 20000 }) {
            switch $0 {
            case .status(let s): status.append(s)
            case .log(let s): log.append(s)
            }
        }
        return (outcome, status, log)
    }
}

@Test func forgetsPairsAndPutsTheNameBack() {
    let fake = Fake()
    let r = fake.run()
    #expect(r.outcome.ok)
    #expect(r.outcome.controller == blue)
    #expect(fake.forgets == 1)
    #expect(fake.names == [blue.address: "Blue XBox"])
    #expect(fake.paired.contains(red.address))
}

@Test func keepsForgettingForAsLongAsItTakes() {
    let fake = Fake()
    fake.forgetsNeeded = 40
    let r = fake.run()
    #expect(r.outcome.ok)
    #expect(fake.forgets >= 40)
    #expect(r.log.contains { $0.contains("Still listed") })
}

@Test func triesEveryWayOfPairing() {
    let fake = Fake()
    fake.workingMethod = 1
    #expect(fake.run().outcome.ok)
    #expect(fake.pairCount == 1)
}

@Test func forgetsAgainWhenTheOldEntryComesBack() {
    let soon = Fake()
    soon.returns = 3
    let r = soon.run()
    #expect(r.outcome.ok)
    #expect(soon.forgets == 4)
    #expect(r.log.filter { $0 == "The old entry came back" }.count == 3)

    // Only once we're scanning for it.
    let late = Fake()
    late.returns = 2
    late.returnDelay = 8
    let l = late.run()
    #expect(l.outcome.ok)
    #expect(late.forgets == 3)
    #expect(late.pairCount == 1)
    #expect(l.log.filter { $0 == "The old entry came back" }.count == 2)
}

@Test func keepsPairingUntilItStaysConnected() {
    let fake = Fake()
    fake.refusals = 20
    fake.drops = 3
    let r = fake.run()
    #expect(r.outcome.ok)
    #expect(fake.pairCount == 24)
    // Once to start with, then after each failure.
    #expect(fake.forgets == 24)
    #expect(r.log.contains("  error 5"))
    #expect(r.log.contains { $0.hasPrefix("Dropped after") })
}

@Test func waitsForPairingMode() {
    let fake = Fake()
    fake.scans = [[], [], [original(blue.address)]]
    #expect(fake.run().outcome.ok)
    let never = Fake()
    never.scans = [[]]
    #expect(never.run().outcome.message.contains("Gave up after 15 minutes"))
    #expect(never.clock >= patienceSeconds)
}

@Test func doesNotUseAnotherKnownController() {
    let fake = Fake()
    fake.scans = [[original(red.address)]]
    let r = fake.run()
    #expect(!r.outcome.ok)
    #expect(fake.pairCount == 0)
    #expect(r.status.contains { $0.hasPrefix("That’s Red XBox") })
}

@Test func usesAnUnknownXboxControllerOnlyIfItIsTheOnlyOne() {
    let fake = Fake()
    let stranger = original("0c-35-26-00-00-09")
    fake.scans = [[stranger]]
    #expect(fake.run().outcome.controller == Controller(address: stranger.address, name: "Blue XBox"))
    #expect(fake.scanCount == unknownScans)

    let two = Fake()
    two.scans = [[stranger, original("0c-35-26-00-00-08")]]
    #expect(!two.run().outcome.ok)
    #expect(two.pairCount == 0)

    let tv = Fake()
    tv.scans = [[Controller(address: "00-00-00-00-00-07", name: "65\" QLED")]]
    #expect(!tv.run().outcome.ok)
    #expect(tv.pairCount == 0)
}

@Test func choosesTheNextAction() {
    func status(_ paired: Bool, _ connected: Bool = false) -> ControllerStatus {
        ControllerStatus(pairedIn: paired ? ["a list"] : [], connectedIn: connected ? ["a source"] : [])
    }
    var s = State(now: 100, statuses: [blue.address: status(true)], misses: [0, 0])
    #expect(decide(s).action == .forget(blue.address))

    s.statuses[blue.address] = status(false)
    s.goneSince = 98
    #expect(decide(s).action == .wait(1))
    s.goneSince = 97
    #expect(decide(s).action == .scan)
    s.visible = blue
    #expect(decide(s).action == .pair(blue, method: 0))
    s.misses = [1, 0]
    #expect(decide(s).action == .pair(blue, method: 1))
    s.misses = [1, 1]
    #expect(decide(s).action == .pair(blue, method: 0))

    s.ours = blue.address
    s.statuses[blue.address] = status(true)
    s.pairedAt = 99
    s.askedToConnect = 99
    #expect(decide(s).action == .wait(1))
    s.askedToConnect = 95
    #expect(decide(s).action == .connect(blue.address))
    s.pairedAt = 85
    #expect(decide(s).action == .forget(blue.address))
    s.connectedSince = 96
    #expect(decide(s).action == .wait(1))
    s.connectedSince = 95
    #expect(decide(s).action == .finish(blue.address))
    s.problem = "Bluetooth is off."
    #expect(decide(s).action == .wait(3))
}

@Test func carriesOnWhenBluetoothIsTurnedOffAndOn() {
    let fake = Fake()
    fake.scans = [[], [original(blue.address)]]
    fake.offFrom = 10
    let r = fake.run()
    #expect(r.outcome.ok)
    #expect(r.status.contains("Bluetooth is off. Waiting for it…"))
}

@Test func stopsWhenAsked() {
    let fake = Fake()
    fake.forgetsNeeded = .max
    let r = fake.run(cancelled: { fake.forgets >= 30 })
    #expect(r.outcome.message.hasPrefix("Stopped after 30 tries"))
    #expect(r.outcome.message.contains("still paired"))

    let pairing = Fake()
    pairing.refusals = .max
    #expect(pairing.run(cancelled: { pairing.pairCount >= 10 }).outcome.message.hasPrefix("Stopped"))
}

@Test func waitsWhileBluetoothIsOff() {
    let fake = Fake()
    fake.off = true
    let r = fake.run(cancelled: { fake.clock > 60 })
    #expect(r.status.contains("Bluetooth is off. Waiting for it…"))
    #expect(!r.outcome.ok)
    #expect(fake.forgets == 0)
}

@Test func saysWhenTheNameWasNotKept() {
    let fake = Fake()
    fake.keepsNames = false
    let r = fake.run()
    #expect(r.outcome.ok)
    #expect(r.outcome.message.contains("original name"))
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

/// System Settings can offer a controller that isn't in pairing mode.
@Test func remindsAboutThePairButtonWhenPairingFails() {
    let fake = Fake()
    fake.refusals = 1
    let r = fake.run()
    #expect(r.outcome.ok)
    #expect(r.status.contains("Found it. Pairing, try 1…"))
    #expect(r.status.contains { $0.hasPrefix("Found it. Pairing, try 2… Hold the small pair button") })
}

@Test func onlyForgets() {
    let fake = Fake()
    fake.forgetsNeeded = 3
    fake.returns = 1
    let r = fake.run(goal: .forgotten)
    #expect(r.outcome == RepairOutcome(ok: true, message: "Blue XBox is forgotten, after 4 tries.", controller: nil))
    #expect(fake.paired == [red.address])
    #expect(fake.scanCount == 0 && fake.pairCount == 0)
}

@Test func forgetsOneThatIsConnected() {
    let fake = Fake()
    fake.working = true
    #expect(fake.run(goal: .forgotten).outcome.ok)
    #expect(fake.paired == [red.address])
}

@Test func forgetsNothingWhenThereIsNothingToForget() {
    let fake = Fake()
    fake.paired = []
    #expect(fake.run(goal: .forgotten).outcome.message.contains("nothing to forget"))
    #expect(fake.forgets == 0)
}

@Test func forgetsOnlyIfNecessaryToPair() {
    let connected = Fake()
    connected.working = true
    #expect(connected.run().outcome.message == "Blue XBox is paired and connected already.")
    #expect(connected.forgets == 0 && connected.pairCount == 0)

    let absent = Fake()
    absent.paired = []
    #expect(absent.run().outcome.ok)
    #expect(absent.forgets == 0 && absent.pairCount == 1)
}

/// macOS goes on showing a forgotten controller that is in pairing mode.
@Test func connectsALeftoverEntryInsteadOfForgettingItAgain() {
    let fake = Fake()
    fake.leavesEntry = true
    let r = fake.run()
    #expect(r.outcome.ok)
    #expect(fake.forgets == 1 && fake.pairCount == 1)
    #expect(r.log.contains { $0.contains("a leftover entry is in a slow list") })

    let only = Fake()
    only.leavesEntry = true
    let f = only.run(goal: .forgotten)
    #expect(f.outcome.ok && only.forgets == 1)
    #expect(f.outcome.message.contains("go on showing it"))
}

@Test func givesUpOnALeftoverEntryThatNeverPairs() {
    let fake = Fake()
    fake.leavesEntry = true
    fake.workingMethod = 9
    #expect(fake.run().outcome.message.contains("Gave up after 15 minutes"))
    #expect(fake.forgets == 1)
}

@Test func doubtsAListThatForgettingDoesNotChange() {
    let fake = Fake()
    fake.stubborn = ["a wrong list"]
    let r = fake.run()
    #expect(r.outcome.ok)
    // The first changed something, the next three didn't.
    #expect(fake.forgets == 1 + futileTries)
    #expect(fake.pairCount == 1 && fake.refreshes == 1)
    #expect(r.log.contains { $0.hasPrefix("Stuck: 3 tries at forgetting") && $0.hasSuffix("a wrong list") })
}

@Test func neverSaysForgottenOnDoubtAlone() {
    let fake = Fake()
    fake.stubborn = ["a wrong list"]
    let r = fake.run(goal: .forgotten, cancelled: { fake.forgets >= 20 })
    #expect(!r.outcome.ok && r.outcome.message.contains("still paired"))
    #expect(fake.refreshes >= 5)
}

@Test func doesNotDoubtTheListsWhenMacOSWasNotEvenAsked() {
    let fake = Fake()
    fake.reachable = false
    _ = fake.run(cancelled: { fake.forgets >= 20 })
    #expect(fake.pairCount == 0 && fake.refreshes >= 5)
}

@Test func believesTheListsAgainWhenDoubtDoesNotHelp() {
    let fake = Fake()
    fake.stubborn = ["a wrong list"]
    fake.workingMethod = 9
    let r = fake.run()
    #expect(r.outcome.message.contains("Gave up after 15 minutes"))
    #expect(r.log.contains { $0.contains("Believing every list again") })
    #expect(fake.forgets > 1 + futileTries)
}
