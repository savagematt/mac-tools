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
