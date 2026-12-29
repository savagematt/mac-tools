import AppKit
import CoreAudio
import MicHistory
import Moonlight
import ServiceManagement

/// The headphones now, the mic history, and the guard.
@MainActor
final class HeadphonesModel: ObservableObject {
    @Published private(set) var headset: Headset?
    @Published private(set) var defaultMic = ""
    @Published private(set) var listeners: [Listener] = []
    @Published private(set) var history = History()
    @Published private(set) var message: String?
    /// Keeps Bluetooth mics off the default input, which keeps the headphones
    /// out of call mode.
    @Published var guardOn = UserDefaults.standard.bool(forKey: "keepBluetoothMicsOff") {
        didSet {
            UserDefaults.standard.set(guardOn, forKey: "keepBluetoothMicsOff")
            enforceGuard()
        }
    }

    private let file: HistoryFile
    private var saved = Date.distantPast
    private var recording = History()
    private var watched = Set<AudioObjectID>()

    init(file: HistoryFile = .standard) { self.file = file }

    func start() {
        recording = file.load()
        history = recording
        for selector in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyServiceRestarted] {
            var a = addr(selector)
            AudioObjectAddPropertyListenerBlock(sys, &a, .main) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    self?.enforceGuard()
                    // Again once macOS has settled.
                    after(2) { self?.enforceGuard() }
                }
            }
        }
        var processes = addr(kAudioHardwarePropertyProcessObjectList)
        AudioObjectAddPropertyListenerBlock(sys, &processes, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.watchProcesses() }
        }
        watchProcesses()
        enforceGuard()
    }

    /// Looks again as soon as any process starts or stops recording, so that
    /// brief uses of the mic aren't missed between refreshes.
    private func watchProcesses() {
        let now = Set(ids(sys, kAudioHardwarePropertyProcessObjectList))
        for p in now.subtracting(watched) {
            var running = addr(kAudioProcessPropertyIsRunningInput)
            AudioObjectAddPropertyListenerBlock(p, &running, .main) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        watched = now
        refresh()
    }

    private func enforceGuard() {
        guard guardOn, isBluetooth(defaultInput()), let mic = builtInMic() else { return }
        setDefaultInput(mic)
    }

    /// Looks again and adds what's happening to the history, saving when
    /// something starts or stops and otherwise once a minute.
    func refresh() {
        headset = MacTools.headset()
        defaultMic = name(defaultInput())
        listeners = micListeners()
        let now = Date()
        var active = listeners.map { Span(app: $0.app, start: now, end: now, mics: $0.mics, headset: $0.bluetooth) }
        if headset?.callMode == true { active.append(Span(app: callModeKey, start: now, end: now)) }
        let changed = recording.record(active, at: now)
        for l in listeners { if let path = l.path { recording.paths = (recording.paths ?? [:]).merging([l.app: path]) { $1 } } }
        if changed || now.timeIntervalSince(saved) >= 60 {
            recording.compact(now: now)
            save()
            history = recording
        }
    }

    func save() {
        file.save(recording)
        saved = Date()
    }

    func fix() {
        fixCallMode { [weak self] m in
            MainActor.assumeIsolated { self?.message = m }
        }
    }
}

@MainActor
final class MoonlightModel: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var message: String?
    @Published private(set) var ok = true
    @Published var reopen = true
    /// Nil if this Mac has no AirDrop radio interface.
    @Published private(set) var radioUp = RealSystem().radioIsUp()
    @Published private(set) var switchingRadio = false
    @Published private(set) var radioFailure: String?

    /// Whether the radio can be switched without a password.
    @Published private(set) var radioRuleInstalled = RealSystem().radioRuleInstalled()
    /// Zero for never.
    @Published var offAfterMinutes = UserDefaults.standard.object(forKey: "radioOffAfter") as? Int ?? 10 {
        didSet { UserDefaults.standard.set(offAfterMinutes, forKey: "radioOffAfter") }
    }
    /// When it will be switched off by itself.
    @Published private(set) var offAt: Date?
    private var autoOff = AutoOff()

    /// macOS can change the radio by itself, so this is polled.
    func refresh() {
        let up = RealSystem().radioIsUp()
        if up != radioUp { radioUp = up }
        let delay = radioRuleInstalled && offAfterMinutes > 0 ? Double(offAfterMinutes * 60) : nil
        let streaming = NSWorkspace.shared.runningApplications.contains { $0.localizedName == "Moonlight" }
        let due = autoOff.isDue(up: up, delay: delay, streaming: streaming, now: Date())
        let at = delay.flatMap { d in autoOff.upSince.map { $0 + d } }
        if at != offAt { offAt = at }
        guard due, !switchingRadio else { return }
        switchingRadio = true
        Task.detached {
            let ok = RealSystem().setRadioSilently(up: false)
            await MainActor.run {
                self.switchingRadio = false
                if !ok {
                    self.autoOff.failed()
                    self.radioFailure = "Couldn’t switch the AirDrop radio off by itself. Remove the permission and allow it again."
                }
            }
        }
    }

    func allowAutoOff(_ allow: Bool) {
        guard !switchingRadio else { return }
        switchingRadio = true
        radioFailure = nil
        Task.detached {
            let system = RealSystem()
            let ok = allow ? system.installRadioRule() : system.removeRadioRule()
            await MainActor.run {
                self.switchingRadio = false
                self.radioRuleInstalled = system.radioRuleInstalled()
                if !ok { self.radioFailure = "Nothing was changed: no administrator permission." }
                self.refresh()
            }
        }
    }

    func setRadio(up: Bool) {
        guard !switchingRadio else { return }
        switchingRadio = true
        radioFailure = nil
        Task.detached {
            let outcome = setAirDropRadio(RealSystem(), up: up)
            await MainActor.run {
                self.switchingRadio = false
                self.radioFailure = outcome.ok ? nil : outcome.message
                self.refresh()
            }
        }
    }

    /// When the connection check in progress began.
    @Published private(set) var checkStarted: Date?
    @Published private(set) var report: Report?
    @Published private(set) var reportDate = Date()

    func checkConnection() {
        guard checkStarted == nil else { return }
        checkStarted = Date()
        report = nil
        Task.detached {
            let result = Moonlight.report(measure(RealSystem()))
            await MainActor.run {
                self.report = result
                self.reportDate = Date()
                self.checkStarted = nil
            }
        }
    }

    func bump() {
        guard !running else { return }
        running = true
        ok = true
        message = "Starting…"
        let reopen = reopen
        Task.detached {
            let outcome = Moonlight.bump(RealSystem(), reopen: reopen) { step in
                Task { @MainActor in if self.running { self.message = step } }
            }
            await MainActor.run {
                self.running = false
                self.ok = outcome.ok
                self.message = outcome.message
            }
        }
    }
}

/// Starting at login, through macOS's own Login Items.
enum LoginItem {
    static var enabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}

/// On the first run only, so that turning it off sticks.
func startAtLoginByDefault() {
    guard Bundle.main.bundleIdentifier != nil, !UserDefaults.standard.bool(forKey: "loginItemSet") else { return }
    do {
        try LoginItem.set(true)
        UserDefaults.standard.set(true, forKey: "loginItemSet")
    } catch {
        NSLog("MacTools: couldn't add a login item: \(error)")
    }
}
