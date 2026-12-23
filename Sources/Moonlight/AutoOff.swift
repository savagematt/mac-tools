// Switching the radio off without being asked means doing it without a password
// prompt: a sudoers rule that allows exactly the two ifconfig commands.
import Foundation

/// Decides when the radio has been on long enough.
public struct AutoOff: Sendable {
    public private(set) var upSince: Date?
    private var gaveUp = false

    public init() {}

    /// Call regularly. True when the radio should be switched off now: `delay`
    /// after it was first seen on, or at once while streaming. A nil delay means never.
    public mutating func isDue(up: Bool?, delay: TimeInterval?, streaming: Bool, now: Date) -> Bool {
        guard up == true else {
            upSince = nil
            gaveUp = false
            return false
        }
        let since = upSince ?? now
        upSince = since
        guard let delay, !gaveUp else { return false }
        return streaming || now.timeIntervalSince(since) >= delay
    }

    /// Don't try again until the radio has been off.
    public mutating func failed() { gaveUp = true }
}

public let radioRulePath = "/etc/sudoers.d/mactools-awdl"

/// Nil for a user name that isn't safe to put in the rule.
public func radioRule(user: String) -> String? {
    guard user.range(of: #"^[A-Za-z_][A-Za-z0-9_.-]*$"#, options: .regularExpression) != nil else { return nil }
    return "\(user) ALL=(root) NOPASSWD: /sbin/ifconfig awdl0 down, /sbin/ifconfig awdl0 up"
}

extension RealSystem {
    public func radioRuleInstalled() -> Bool { FileManager.default.fileExists(atPath: radioRulePath) }

    /// Switches the radio if the rule allows, never asking for a password.
    public func setRadioSilently(up: Bool) -> Bool {
        run("/usr/bin/sudo", ["-n", "/sbin/ifconfig", "awdl0", up ? "up" : "down"]).status == 0
    }

    /// Asks for an administrator password. The rule is checked before it goes
    /// in, since a broken one would stop sudo working.
    public func installRadioRule() -> Bool {
        guard let rule = radioRule(user: NSUserName()) else { return false }
        return admin("""
            t=$(/usr/bin/mktemp) && /bin/echo '\(rule)' > $t && /usr/sbin/visudo -cf $t \
            && /usr/bin/install -o root -g wheel -m 0440 $t \(radioRulePath); s=$?; /bin/rm -f $t; exit $s
            """, prompt: "MacTools wants to be able to switch the AirDrop radio without asking each time.")
    }

    public func removeRadioRule() -> Bool {
        admin("/bin/rm -f \(radioRulePath)", prompt: "MacTools wants to remove its permission to switch the AirDrop radio.")
    }

    /// Runs a command as root. It must hold no double quotes or backslashes.
    private func admin(_ command: String, prompt: String) -> Bool {
        run("/usr/bin/osascript", ["-e",
            "do shell script \"\(command)\" with prompt \"\(prompt)\" with administrator privileges"]).status == 0
    }
}
