// Getting System Settings to its Bluetooth page from any state: not running, on
// another page, or stuck behind an open panel, which stops it changing page.

/// How System Settings is at one moment.
public struct SettingsState: Equatable, Sendable {
    public var allowed: Bool
    public var running: Bool
    public var onPage: Bool

    public init(allowed: Bool, running: Bool, onPage: Bool) {
        (self.allowed, self.running, self.onPage) = (allowed, running, onPage)
    }
}

public enum OpenStep: Equatable, Sendable {
    case ready
    case openPage
    /// Quitting clears any panel, and System Settings has nothing to save.
    case quit
    case forceQuit
    /// MacTools isn't allowed to look, so nothing it does would help.
    case notAllowed
}

/// `tried` are the steps since System Settings was last seen not running, each of
/// which got a few seconds to work. `restart` is for when the page is open but the
/// last try got nowhere on it.
public func openStep(_ s: SettingsState, tried: [OpenStep], restart: Bool) -> OpenStep {
    if !s.allowed { return .notAllowed }
    if !s.running { return .openPage }
    let quits = tried.filter { $0 == .quit }.count
    if s.onPage && !restart { return .ready }
    if quits > 0 { return .forceQuit }
    if restart || tried.filter({ $0 == .openPage }).count >= 2 { return .quit }
    return .openPage
}
