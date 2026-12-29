import Testing
@testable import Controllers

/// System Settings, with the ways it can be stuck.
private struct Settings {
    var running = false, onPage = false
    /// An open panel, which stops it changing page, and quitting too if `stubborn`.
    var panel = false, stubborn = false

    mutating func apply(_ s: OpenStep) {
        switch s {
        case .openPage: if !running { (running, panel) = (true, false) }; if !panel { onPage = true }
        case .quit: if !(panel && stubborn) { (running, onPage, panel) = (false, false, false) }
        case .forceQuit: (running, onPage, panel) = (false, false, false)
        case .ready, .notAllowed: break
        }
    }
}

@Test func reachesThePageFromAnyState() {
    for bits in 0..<32 {
        func on(_ n: Int) -> Bool { bits & (1 << n) != 0 }
        var s = Settings(running: on(0), onPage: on(0) && on(1), panel: on(0) && on(2), stubborn: on(3))
        var restart = on(4), tried: [OpenStep] = [], steps = 0
        while steps < 10 {
            if !s.running { (tried, restart) = ([], false) }
            let step = openStep(SettingsState(allowed: true, running: s.running, onPage: s.onPage), tried: tried, restart: restart)
            if step == .ready { break }
            tried.append(step)
            s.apply(step)
            steps += 1
        }
        #expect(s.running && s.onPage && steps <= 5, "from state \(bits)")
        if on(4) { #expect(!s.panel, "from state \(bits)") }
    }
}

@Test func leavesSettingsAloneWhenItCanOrMust() {
    #expect(openStep(SettingsState(allowed: true, running: true, onPage: true), tried: [], restart: false) == .ready)
    #expect(openStep(SettingsState(allowed: false, running: true, onPage: false), tried: [.openPage, .openPage], restart: true) == .notAllowed)
}
