import Testing
@testable import Moonlight

private final class Fake: System {
    var pids: [Int32] = [10]
    var survivesKill = false
    var authorized = true
    var pidsAfterOpen: [Int32] = [20]
    var newState = "S"
    var opened = false

    func moonlightPids() -> [Int32] { pids }
    func kill(_ pid: Int32) { if !survivesKill { pids.removeAll { $0 == pid } } }
    func restartControllerServices() -> Bool { authorized }
    func openMoonlight() -> Bool { opened = true; pids = pidsAfterOpen; return true }
    func state(of pid: Int32) -> String { newState }
    func wait(seconds: Double) {}
}

private func run(_ fake: Fake, reopen: Bool = true) -> Outcome { bump(fake, reopen: reopen) { _ in } }

@Test func reopensAfterClearing() {
    let fake = Fake()
    #expect(run(fake).ok)
    #expect(fake.opened)
}

@Test func canLeaveItClosed() {
    let fake = Fake()
    #expect(run(fake, reopen: false).ok)
    #expect(!fake.opened)
}

@Test func refusedPasswordIsAFailure() {
    let fake = Fake()
    fake.authorized = false
    #expect(!run(fake).ok)
    #expect(!fake.opened)
}

@Test func reportsAProcessThatWontDie() {
    let fake = Fake()
    fake.survivesKill = true
    let outcome = run(fake)
    #expect(!outcome.ok && outcome.message.contains("10"))
    #expect(!fake.opened)
}

@Test func noticesAQuitOrAHangAfterReopening() {
    let quit = Fake()
    quit.pidsAfterOpen = []
    #expect(!run(quit).ok)
    let hung = Fake()
    hung.newState = "U+"
    #expect(!run(hung).ok)
}
