// Re-pairing as a control loop. macOS's Bluetooth calls often do nothing, or undo
// themselves later, so no step trusts the one before: each time round it reads
// the real state, picks the one action that should bring it closer to the goal,
// and looks again.
//
// The goals, in order: the old entry off every list and staying off, then, unless
// it's only to be forgotten, the controller paired and staying connected.
import Foundation

/// How long the old entry must stay away to count as gone.
let goneSeconds = 3.0
/// How long the controller must stay connected to count as working.
let steadySeconds = 5.0
/// How long a new pairing gets to become steady.
let settleSeconds = 15.0
/// Long, as short scans often miss devices. One that sees the controller ends early.
let scanSeconds = 12.0
/// Scans that see only an Xbox controller with an unknown address before using it.
let unknownScans = 2
/// How often something may change nothing before trying something else.
let futileTries = 3
/// How often to try pairing while not believing a list, before believing it again.
let doubtingTries = 2
/// Without pairing at all, so that it doesn't try for ever.
let patienceSeconds = 900.0

public enum Goal: Sendable {
    /// Off every list, and staying off.
    case forgotten
    /// Paired and staying connected. Forgets an old entry first if there is one.
    case paired
}

/// What is known at one moment: what macOS says, and what has happened so far.
struct State {
    var goal = Goal.paired
    var now = 0.0
    var problem: String?
    /// The controller's address, and any other that pairing was tried with.
    var statuses: [String: ControllerStatus] = [:]
    /// The entry made by the last pairing, as opposed to an old one.
    var ours: String?
    var pairedAt = 0.0
    var pairFailed = false
    var connectedSince: Double?
    var askedToConnect = 0.0
    /// Since when no old entry has been listed.
    var goneSince: Double?
    /// In pairing mode, as of the last scan.
    var visible: Controller?
    var searchingSince: Double?
    /// How often in a row each way of pairing hasn’t led to a steady connection.
    var misses: [Int] = []

    var stale: String? { statuses.filter { $0.key != ours && $0.value.paired }.keys.sorted().first }
}

enum Action: Equatable {
    case wait(Double)
    case forget(String)
    case scan
    case pair(Controller, method: Int)
    case connect(String)
    case finish(String)
    case finishForgotten
    case giveUp
}

func decide(_ s: State) -> (action: Action, why: String) {
    if let problem = s.problem { return (.wait(3), problem) }

    if let ours = s.ours {
        let age = s.now - s.pairedAt
        if let since = s.connectedSince {
            return s.now - since >= steadySeconds
                ? (.finish(ours), "it has stayed connected") : (.wait(1), "connected, seeing if it lasts")
        }
        if s.pairFailed { return (.forget(ours), "a failed pairing stops the next one from working") }
        if age >= settleSeconds { return (.forget(ours), "it paired but didn’t stay connected") }
        if s.now - s.askedToConnect >= 5 { return (.connect(ours), "paired but not connected") }
        return (.wait(1), "paired, waiting for it to connect")
    }

    if let stale = s.stale { return (.forget(stale), "an old entry is listed") }
    guard let gone = s.goneSince, s.now - gone >= goneSeconds else {
        return (.wait(1), "no pairing, seeing if it stays away")
    }
    if s.goal == .forgotten { return (.finishForgotten, "no list has it") }

    // Before trying again, as a leftover entry can be there without the controller.
    if let since = s.searchingSince, s.now - since >= patienceSeconds { return (.giveUp, "it hasn’t paired for too long") }
    if let visible = s.visible {
        // The way that has failed least lately.
        let method = s.misses.indices.min { (s.misses[$0], $0) < (s.misses[$1], $1) } ?? 0
        return (.pair(visible, method: method), "nothing is in the way and it’s in pairing mode")
    }
    return (.scan, "nothing is in the way")
}

/// Runs until the goal is reached or `cancelled`. `known` are all the
/// controllers with names, so that the wrong one isn't used.
public func repair(_ system: ControllerSystem, _ wanted: Controller, known: [Controller], goal: Goal = .paired,
                   cancelled: @escaping () -> Bool, report: @escaping (RepairEvent) -> Void) -> RepairOutcome {
    var loop = Loop(system: system, wanted: wanted, known: known, report: report)
    loop.state.goal = goal
    while !cancelled() {
        loop.observe()
        if let outcome = loop.act() { return outcome }
    }
    return loop.stopped()
}

private struct Loop {
    let system: ControllerSystem
    let wanted: Controller
    let known: [Controller]
    let report: (RepairEvent) -> Void
    var state = State()
    var cleared = false
    var unknown = 0
    var steps = 0, forgets = 0, pairings = 0
    /// Tries in a row that changed nothing, or that didn't lead to a steady connection.
    var futileForgets = 0, futilePairings = 0
    /// Lists not believed, by address, as they go on showing what was forgotten.
    var doubted: [String: Set<String>] = [:]
    var lastSeen = "", lastDecision = ""

    init(system: ControllerSystem, wanted: Controller, known: [Controller], report: @escaping (RepairEvent) -> Void) {
        (self.system, self.wanted, self.known, self.report) = (system, wanted, known, report)
        state.misses = system.pairMethods.map { _ in 0 }
        state.statuses[wanted.address] = ControllerStatus(pairedIn: [], connectedIn: [])
    }

    func say(_ s: String) { report(.status(s)) }
    func log(_ s: String) { report(.log(s)) }
    var ask: String { "Hold the small pair button on top of \(wanted.name) until the Xbox light flashes fast." }

    private func status(_ address: String) -> ControllerStatus {
        system.status(address).doubting(doubted[address] ?? [])
    }

    mutating func observe() {
        state.problem = system.problem()
        for address in state.statuses.keys {
            let raw = system.status(address)
            // A list that takes it off is keeping up after all.
            doubted[address]?.formIntersection(raw.pairedIn)
            state.statuses[address] = status(address)
        }
        state.now = system.now()
        let seen = state.statuses.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.text)" }.joined(separator: " | ")
        if seen != lastSeen { log("State: \(seen)") }
        lastSeen = seen

        // An old entry that works is as good as a new one.
        if state.goal == .paired, state.ours == nil, let s = state.statuses[wanted.address], s.paired, s.connected {
            log(cleared ? "It came back by itself, connected" : "It’s already connected")
            (state.ours, state.pairedAt, state.pairFailed) = (wanted.address, state.now, false)
        }
        if let ours = state.ours, let s = state.statuses[ours] {
            if s.paired && s.connected {
                if state.connectedSince == nil { state.connectedSince = state.now }
            } else {
                if let since = state.connectedSince { log(String(format: "Dropped after %.0f seconds", state.now - since)) }
                state.connectedSince = nil
            }
            // The lists can lag behind a good pairing.
            if !s.paired && (state.pairFailed || state.now - state.pairedAt >= 5) {
                log("The new pairing is gone")
                startOver()
            }
        }

        if state.stale == nil && state.ours == nil {
            if state.goneSince == nil { state.goneSince = state.now }
            if !cleared && state.now - state.goneSince! >= goneSeconds {
                cleared = true
                log("Goal 1 reached: no pairing for \(Int(goneSeconds)) seconds")
            }
        } else if state.stale != nil {
            if state.goneSince != nil { log("The old entry came back") }
            startOver(keepOurs: true)
        }
    }

    private mutating func startOver(keepOurs: Bool = false) {
        if !keepOurs { (state.ours, state.connectedSince) = (nil, nil) }
        state.goneSince = nil
        state.visible = nil
        cleared = false
    }

    mutating func act() -> RepairOutcome? {
        let (action, why) = decide(state)
        steps += 1
        let decision = "\(describe(action)), as \(why)"
        // Repeated waiting would swamp the log.
        if decision != lastDecision || action != .wait(1) { log("Step \(steps): \(decision)") }
        lastDecision = decision

        switch action {
        case .wait(let seconds):
            if state.problem != nil { say("\(why) Waiting for it…") }
            if state.connectedSince != nil { say("Paired. Checking that it stays connected…") }
            system.wait(seconds: seconds)

        case .forget(let address):
            forgets += 1
            say("Forgetting \(wanted.name), try \(forgets)…")
            let before = status(address)
            let asked = system.forget(address, log: { log("  " + $0) })
            for _ in 0..<8 where status(address).paired { system.wait(seconds: 0.5) }
            let after = status(address), worked = !after.paired
            log(worked ? "  It’s off the lists" : "  Still listed after 4 seconds")
            if worked || state.ours != address { state.visible = nil }
            if worked && state.ours == address { startOver() }
            futileForgets = after.pairedIn == before.pairedIn && !worked ? futileForgets + 1 : 0
            if futileForgets >= futileTries { stuckForgetting(address, asked: asked, lists: after.pairedIn) }

        case .scan:
            if state.searchingSince == nil {
                state.searchingSince = state.now
                say(ask)
            }
            look(system.scan(for: wanted, seconds: scanSeconds, log: { log("  " + $0) }))

        case .pair(let target, let method):
            pairings += 1
            // macOS can offer to connect a controller that isn't in pairing mode.
            say("Found it. Pairing, try \(pairings)…" + (pairings > 1 || state.statuses[target.address]?.leftIn.isEmpty == false ? " \(ask)" : ""))
            let ok = system.pair(target, method: method, log: { log("  " + $0) })
            // Until it proves steady, which ends the loop.
            state.misses[method] += 1
            state.pairFailed = !ok
            state.ours = target.address
            state.statuses[target.address] = status(target.address)
            state.pairedAt = system.now()
            state.askedToConnect = state.pairedAt
            state.connectedSince = nil
            state.visible = nil
            if ok { state.searchingSince = nil }
            futilePairings += 1
            let doubting = doubted.values.contains { !$0.isEmpty }
            if doubting && !ok ? futilePairings > doubtingTries : futilePairings > futileTries { stuckPairing() }

        case .connect(let address):
            state.askedToConnect = state.now
            system.connect(address, log: { log("  " + $0) })

        case .finish(let address):
            let named = system.rename(address, to: wanted.name)
            log(named ? "Named it \(wanted.name)" : "macOS didn’t keep the name \(wanted.name)")
            return RepairOutcome(ok: true, message: "\(wanted.name) is paired and connected\(forgets + pairings == 0 ? " already" : ", after \(tally)")."
                + (named ? "" : " macOS lists it under its original name."),
                controller: Controller(address: address, name: wanted.name))

        case .finishForgotten:
            return RepairOutcome(ok: true, message: forgets == 0 ? "\(wanted.name) wasn’t on any list, so there was nothing to forget."
                : "\(wanted.name) is forgotten, after \(tally)."
                + (state.statuses[wanted.address]?.leftIn.isEmpty == false ? " System Settings can go on showing it for a while, with a Connect button." : ""), controller: nil)

        case .giveUp:
            return RepairOutcome(ok: false, message: "Gave up after 15 minutes, as \(wanted.name) didn’t pair. It’s forgotten, so just try again.", controller: nil)
        }
        return nil
    }

    /// macOS was asked to forget it, and nothing changed. Either the lists are wrong,
    /// and pairing will work, or macOS or its Settings page needs starting afresh.
    private mutating func stuckForgetting(_ address: String, asked: Bool, lists: [String]) {
        futileForgets = 0
        say("Forgetting \(wanted.name) isn’t changing anything, so trying something else…")
        log("Stuck: \(futileTries) tries at forgetting changed nothing. Still in \(lists.joined(separator: ", "))")
        // Only to pair. Saying that it's forgotten needs a list that agrees.
        if asked && state.goal == .paired {
            log("  No longer believing \(lists.joined(separator: ", ")). Trying to connect it as it is")
            doubted[address, default: []].formUnion(lists)
            futilePairings = 0
        }
        system.refresh(log: { log("  " + $0) })
    }

    private mutating func stuckPairing() {
        log("Stuck: \(futilePairings - 1) tries at pairing didn’t last")
        futilePairings = 1
        if doubted.values.contains(where: { !$0.isEmpty }) {
            log("  Believing every list again, as doubting them didn’t help")
            doubted = [:]
        }
        system.refresh(log: { log("  " + $0) })
    }

    private mutating func look(_ found: [Controller]) {
        log("  Saw: " + (found.isEmpty ? "nothing" : found.map { "\($0.address) “\($0.name)”" }.joined(separator: ", ")))
        state.visible = found.first { $0.address == wanted.address }
        if state.visible != nil { return }
        let xboxes = found.filter { $0.name.localizedCaseInsensitiveContains("xbox") }
        let strangers = xboxes.filter { x in !known.contains { $0.address == x.address } }
        unknown = strangers.count == 1 ? unknown + 1 : 0
        if unknown >= unknownScans {
            log("  Using the only Xbox controller in sight, though its address is new")
            state.visible = strangers[0]
        } else if let other = xboxes.compactMap({ x in known.first { $0.address == x.address } }).first {
            say("That’s \(other.name) in pairing mode. \(ask)")
        } else {
            say(ask)
        }
    }

    private func describe(_ action: Action) -> String {
        switch action {
        case .wait: "wait"
        case .forget(let address): "forget \(address)"
        case .scan: "scan"
        case .pair(let c, let method): "pair with \(c.address) by \(system.pairMethods[method])"
        case .connect(let address): "connect to \(address)"
        case .finish, .finishForgotten: "finish"
        case .giveUp: "give up"
        }
    }

    private var tally: String {
        "\(forgets) \(forgets == 1 ? "try" : "tries")" + (state.goal == .paired ? " at forgetting and \(pairings) at pairing" : "")
    }

    func stopped() -> RepairOutcome {
        let s = system.status(wanted.address)
        log("Stopped: \(s.text)")
        return RepairOutcome(ok: false, message: "Stopped after \(tally). \(wanted.name) is \(s.paired ? "still paired" : "forgotten").", controller: nil)
    }
}
