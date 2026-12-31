// Real runs, from Logs, played back to the loop. Each action gets the answer that
// macOS gave at the time. Tests/add-log.py adds a run.
import Foundation
import Testing
@testable import Controllers

private let wanted = Controller(address: "00-00-00-00-00-01", name: "Controller")

private struct Reading: Equatable { var listed: [String] = [], connected: [String] = [] }

/// What followed an action, in seconds since it began.
private struct Answer {
    var seconds = 0.0
    var ok = false
    var after: [(at: Double, reading: Reading)] = []
}

private struct Recording {
    var start = Reading()
    /// Changes before MacTools did anything.
    var early: [(at: Double, reading: Reading)] = []
    var forgets: [Answer] = [], pairings: [Answer] = [], scans: [(seconds: Double, seen: Bool)] = []

    init(_ name: String) throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Logs")
        let text = try String(contentsOf: folder.appendingPathComponent(name + ".txt"), encoding: .utf8)
        var began = 0.0, last = "", first = true, waited = -1.0
        for line in text.split(separator: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let time = Double(parts[0]) else { continue }
            let what = parts[1].trimmingCharacters(in: .whitespaces)
            if what.hasPrefix("State: ") {
                let reading = Self.reading(what)
                if first { start = reading } else if last == "forget" {
                    // One seen straight after waiting for the result came during the wait.
                    let at = time - waited < 0.5 ? forgets[forgets.count - 1].seconds : time - began
                    forgets[forgets.count - 1].after.append((at, reading))
                }
                else if last == "pair" { pairings[pairings.count - 1].after.append((time - began, reading)) }
                else { early.append((time, reading)) }
                first = false
            } else if what.hasPrefix("Step ") {
                let action = what.split(separator: " ")[2].filter(\.isLetter)
                if action == "forget" { forgets.append(Answer()) }
                if action == "pair" { pairings.append(Answer(ok: true)) }
                // Changes that show up while scanning still follow from the action before.
                if action == "forget" || action == "pair" { last = action }
                began = action == "scan" ? began : time
                if action == "scan" { scans.append((time, false)) }
            } else if what.hasPrefix("Still listed") || what.hasPrefix("It’s off the lists") {
                waited = time
            } else if what.hasPrefix("Settings: confirmed") {
                forgets[forgets.count - 1].ok = true
                forgets[forgets.count - 1].seconds = time - began
            } else if what.hasPrefix("Settings: pressed Connect") {
                pairings[pairings.count - 1].seconds = time - began
            } else if what.hasPrefix("Not paired after") {
                pairings[pairings.count - 1].ok = false
                pairings[pairings.count - 1].seconds = time - began
            } else if what.hasPrefix("Saw: ") {
                scans[scans.count - 1] = (time - scans[scans.count - 1].seconds, what.hasSuffix("wanted"))
            }
        }
    }

    /// Undoes ControllerStatus.text.
    static func reading(_ line: String) -> Reading {
        func list(_ after: String) -> [String] {
            guard let r = line.range(of: after) else { return [] }
            return line[r.upperBound...].prefix { $0 != ";" }.replacingOccurrences(of: ", but a leftover entry is in ", with: ", ")
                .components(separatedBy: ", ")
        }
        let paired = list(" paired according to ")
        return Reading(listed: paired.isEmpty ? list("a leftover entry is in ") : paired, connected: list("connected according to "))
    }
}

private final class Replay: ControllerSystem {
    let recording: Recording
    /// Off, to see how the loop copes without knowing which list is slow.
    let knowsSlowList: Bool
    var clock = 0.0
    var forgets = 0, pairs = 0, scans = 0, refreshes = 0
    /// The most forgets in a row after which macOS gave the same answer.
    var futile = 0, mostFutile = 0
    var forgetsBeforePairing: Int?
    private var now_ = Reading()
    private var coming: [(at: Double, reading: Reading)]

    init(_ name: String, knowsSlowList: Bool = true) throws {
        recording = try Recording(name)
        self.knowsSlowList = knowsSlowList
        now_ = recording.start
        coming = recording.early
    }

    private var reading: Reading {
        while let next = coming.first, next.at <= clock { now_ = next.reading; coming.removeFirst() }
        return now_
    }

    func problem() -> String? { nil }
    func status(_ address: String) -> ControllerStatus {
        guard address == wanted.address else { return ControllerStatus(pairedIn: [], connectedIn: []) }
        let r = reading
        return knowsSlowList ? ControllerStatus(listedIn: r.listed, connectedIn: r.connected)
            : ControllerStatus(pairedIn: r.listed, connectedIn: r.connected)
    }

    private func play(_ answer: Answer) {
        let began = clock
        clock += max(answer.seconds, 0.1)
        if !answer.after.isEmpty { coming = answer.after.map { (began + $0.at, $0.reading) } }
    }
    func forget(_ address: String, log: (String) -> Void) -> Bool {
        let before = reading
        // Past the end of the recording nothing changes any more.
        let answer = forgets < recording.forgets.count ? recording.forgets[forgets] : Answer(seconds: 2, ok: recording.forgets.last?.ok ?? true)
        forgets += 1
        play(answer)
        let changes = answer.after.contains { $0.at < answer.seconds + 5 && $0.reading != before }
        futile = changes ? 0 : futile + 1
        mostFutile = max(mostFutile, futile)
        return answer.ok
    }
    func scan(for wanted: Controller, seconds: Double, log: (String) -> Void) -> [Controller] {
        // One that never got to scan had the controller on the page all along.
        let answer = recording.scans.isEmpty ? (seconds: 0.1, seen: true) : recording.scans[scans % recording.scans.count]
        scans += 1
        clock += max(answer.seconds, 0.1)
        return answer.seen ? [wanted] : []
    }
    let pairMethods = ["one", "another"]
    func pair(_ device: Controller, method: Int, log: (String) -> Void) -> Bool {
        if forgetsBeforePairing == nil { forgetsBeforePairing = forgets }
        futile = 0
        let answer = pairs < recording.pairings.count ? recording.pairings[pairs] : Answer(seconds: 20)
        pairs += 1
        play(answer)
        return answer.ok
    }
    func connect(_ address: String, log: (String) -> Void) {}
    func rename(_ address: String, to name: String) -> Bool { true }
    func refresh(log: (String) -> Void) { refreshes += 1; futile = 0 }
    func wait(seconds: Double) { clock += seconds }
    func now() -> Double { clock }

    func run(_ goal: Goal = .paired) -> RepairOutcome {
        repair(self, wanted, known: [wanted], goal: goal, cancelled: { self.clock > 3000 }) { _ in }
    }
}

private let logs = ["red-leftover-entry", "red-stale-then-paired", "white-forgets-then-pairs", "blue-forgets-then-unseen",
                    "blue-two-failed-connects", "blue-pairs", "blue-page-unreadable"]

/// Whatever macOS did, it never repeats what isn't working, and it ends.
@Test(arguments: logs, [true, false]) func neverRepeatsWhatDoesNotWork(_ log: String, _ knowsSlowList: Bool) throws {
    for goal in [Goal.paired, .forgotten] {
        let replay = try Replay(log, knowsSlowList: knowsSlowList)
        _ = replay.run(goal)
        #expect(replay.mostFutile <= 3)
    }
}

@Test(arguments: ["red-stale-then-paired", "white-forgets-then-pairs", "blue-pairs"]) func succeedsWhereItDidBefore(_ log: String) throws {
    let replay = try Replay(log)
    #expect(replay.run().ok)
    #expect(replay.forgets <= 2)
}

/// This took 16 tries at forgetting, and never got to connecting.
@Test func connectsTheLeftoverEntry() throws {
    let replay = try Replay("red-leftover-entry")
    #expect(replay.recording.forgets.count == 16)
    _ = replay.run()
    #expect(replay.forgetsBeforePairing == 1)
    #expect(try Replay("red-leftover-entry").run(.forgotten).ok)

    // Without knowing that System Information is slow, stuck detection finds out.
    let unaware = try Replay("red-leftover-entry", knowsSlowList: false)
    _ = unaware.run()
    #expect(unaware.forgetsBeforePairing == 1 + futileTries)
}

/// The Forget button couldn't be found, so the lists were right.
@Test func doesNotPairWhileForgettingWasNeverAsked() throws {
    let replay = try Replay("blue-page-unreadable")
    #expect(!replay.run().ok)
    #expect(replay.pairs == 0 && replay.refreshes > 3)
}
