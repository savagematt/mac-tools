import Foundation
import Testing
@testable import Moonlight

private final class FakeRadio: RadioSystem {
    var up: Bool? = true
    var authorized = true
    var flipsBack = false

    func radioIsUp() -> Bool? { up }
    func setRadio(up wanted: Bool) -> Bool {
        guard authorized else { return false }
        if !flipsBack { up = wanted }
        return true
    }
}

@Test func turnsTheRadioOffAndOn() {
    let fake = FakeRadio()
    #expect(setAirDropRadio(fake, up: false).ok)
    #expect(fake.up == false)
    #expect(setAirDropRadio(fake, up: true).ok)
    #expect(fake.up == true)
}

@Test func radioFailuresAreReported() {
    let refused = FakeRadio()
    refused.authorized = false
    #expect(!setAirDropRadio(refused, up: false).ok)
    let flips = FakeRadio()
    flips.flipsBack = true
    #expect(!setAirDropRadio(flips, up: false).ok)
    let missing = FakeRadio()
    missing.up = nil
    #expect(!setAirDropRadio(missing, up: false).ok)
}

@Test func switchesOffAfterTheDelay() {
    var auto = AutoOff()
    let start = Date(timeIntervalSince1970: 0)
    func due(_ t: Double, up: Bool? = true, delay: Double? = 600, streaming: Bool = false) -> Bool {
        auto.isDue(up: up, delay: delay, streaming: streaming, now: start + t)
    }
    let first = due(0), early = due(599), late = due(600)
    #expect(!first && !early && late)
    // Going off and on again starts the wait over.
    let off = due(700, up: false), back = due(800), again = due(1400)
    #expect(!off && !back && again)
    let never = due(9_000, delay: nil), streaming = due(9_001, streaming: true)
    #expect(!never && streaming)
    auto.failed()
    let afterFailure = due(9_002)
    #expect(!afterFailure)
    let reset = due(9_003, up: false), retry = due(9_004, streaming: true)
    #expect(!reset && retry)
}

@Test func theRuleOnlyTakesPlainUserNames() {
    #expect(radioRule(user: "sam.smith")?.hasPrefix("sam.smith ALL=(root) NOPASSWD: /sbin/ifconfig awdl0 down") == true)
    for bad in ["", "a b", "a'b", "a\"b", "ALL ALL", "-x", "a\nb"] {
        #expect(radioRule(user: bad) == nil)
    }
}
