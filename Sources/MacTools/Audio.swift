// What Core Audio knows about the headphones and who is recording, and the fix
// for headphones stuck in call mode.
import CoreAudio
import Foundation
import IOBluetooth

// MARK: - Core Audio

let sys = AudioObjectID(kAudioObjectSystemObject)
let global = kAudioObjectPropertyScopeGlobal
let inputScope = kAudioObjectPropertyScopeInput
let outputScope = kAudioObjectPropertyScopeOutput

func addr(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = global) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func u32(_ o: AudioObjectID, _ s: AudioObjectPropertySelector) -> UInt32 {
    var a = addr(s), v: UInt32 = 0, n = UInt32(4)
    return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr ? v : 0
}

func str(_ o: AudioObjectID, _ s: AudioObjectPropertySelector) -> String? {
    var a = addr(s), v: Unmanaged<CFString>? = nil
    var n = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr, let v else { return nil }
    return v.takeRetainedValue() as String
}

func ids(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = global) -> [AudioObjectID] {
    var a = addr(s, scope), n: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(o, &a, 0, nil, &n) == noErr, n > 0 else { return [] }
    var out = [AudioObjectID](repeating: 0, count: Int(n) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(o, &a, 0, nil, &n, &out) == noErr else { return [] }
    return Array(out.prefix(Int(n) / MemoryLayout<AudioObjectID>.size))
}

func channels(_ d: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
    var a = addr(kAudioDevicePropertyStreamConfiguration, scope), n: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(d, &a, 0, nil, &n) == noErr, n > 0 else { return 0 }
    let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(n), alignment: 16)
    defer { raw.deallocate() }
    guard AudioObjectGetPropertyData(d, &a, 0, nil, &n, raw) == noErr else { return 0 }
    let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
    return list.reduce(0) { $0 + Int($1.mNumberChannels) }
}

func sampleRate(_ d: AudioObjectID) -> Double {
    var a = addr(kAudioDevicePropertyNominalSampleRate), v: Float64 = 0, n = UInt32(8)
    return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr ? v : 0
}

func name(_ d: AudioObjectID) -> String { str(d, kAudioObjectPropertyName) ?? "device \(d)" }

func isBluetooth(_ d: AudioObjectID) -> Bool {
    let t = u32(d, kAudioDevicePropertyTransportType)
    return t == kAudioDeviceTransportTypeBluetooth || t == kAudioDeviceTransportTypeBluetoothLE
}

func devices() -> [AudioObjectID] { ids(sys, kAudioHardwarePropertyDevices) }

func defaultInput() -> AudioObjectID { u32(sys, kAudioHardwarePropertyDefaultInputDevice) }

@discardableResult
func setDefaultInput(_ d: AudioObjectID) -> Bool {
    var a = addr(kAudioHardwarePropertyDefaultInputDevice), v = d
    return AudioObjectSetPropertyData(sys, &a, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &v) == noErr
}

func builtInMic() -> AudioObjectID? {
    devices().first {
        u32($0, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeBuiltIn && channels($0, inputScope) > 0
    }
}

// MARK: - State

struct Headset {
    let name: String
    let uid: String
    let channels: Int
    let rate: Double
    var callMode: Bool { channels == 1 }
    /// Bluetooth devices' UIDs start with their address, e.g. "EC-66-D1-CE-A2-E1:output".
    var address: String? {
        let a = String(uid.prefix(17))
        return a.range(of: "^([0-9A-Fa-f]{2}[-:]){5}[0-9A-Fa-f]{2}$", options: .regularExpression) != nil ? a : nil
    }
    var mode: String { callMode ? "Call mode (mono, low quality)" : "Stereo (high quality)" }
}

/// The Bluetooth output in use, or else the first connected one.
func headset() -> Headset? {
    let out = u32(sys, kAudioHardwarePropertyDefaultOutputDevice)
    let bt = devices().filter { isBluetooth($0) && channels($0, outputScope) > 0 }
    guard let d = bt.first(where: { $0 == out }) ?? bt.first else { return nil }
    return Headset(name: name(d), uid: str(d, kAudioDevicePropertyDeviceUID) ?? "",
                   channels: channels(d, outputScope), rate: sampleRate(d))
}

struct Listener {
    let app: String
    var mics: [String]
    var bluetooth: Bool
    /// The program recording, which may be a helper inside the app.
    var path: String?
}

/// The app a process belongs to: helpers inside Foo.app count as Foo.
func appName(_ pid: pid_t) -> String {
    guard let path = executablePath(pid) else { return "pid \(pid)" }
    if let r = path.range(of: ".app/") {
        return (String(path[..<r.lowerBound]) as NSString).lastPathComponent
    }
    return (path as NSString).lastPathComponent
}

func micListeners() -> [Listener] {
    var byApp: [String: Listener] = [:], order: [String] = []
    for p in ids(sys, kAudioHardwarePropertyProcessObjectList) where u32(p, kAudioProcessPropertyIsRunningInput) != 0 {
        let pid = pid_t(bitPattern: u32(p, kAudioProcessPropertyPID)), app = appName(pid)
        let devs = ids(p, kAudioProcessPropertyDevices, inputScope)
        var l = byApp[app] ?? { order.append(app); return Listener(app: app, mics: [], bluetooth: false, path: executablePath(pid)) }()
        for d in devs where !l.mics.contains(name(d)) { l.mics.append(name(d)) }
        l.bluetooth = l.bluetooth || devs.contains(where: isBluetooth)
        byApp[app] = l
    }
    return order.compactMap { byApp[$0] }
}

// MARK: - Fixing call mode

func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }

/// Move the default input off the headset; if that doesn't bring stereo back,
/// reconnect the headphones. Reports progress through `report`.
func fixCallMode(_ report: @escaping (String) -> Void) {
    guard let h = headset() else { return report("No Bluetooth headphones connected") }
    if isBluetooth(defaultInput()), let mic = builtInMic() {
        setDefaultInput(mic)
        report("Switched the default mic to \(name(mic))…")
    } else {
        report("Checking…")
    }
    after(3) {
        if headset()?.callMode == false { return report("Fixed: back in stereo") }
        if let app = micListeners().first(where: { $0.bluetooth }) {
            return report("\(app.app) is using the headphone mic: change its input or quit it")
        }
        guard let address = h.address, let bt = IOBluetoothDevice(addressString: address) else {
            return report("Still in call mode, and couldn't find the Bluetooth device to reconnect")
        }
        report("Reconnecting \(h.name)…")
        bt.closeConnection()
        after(2) {
            bt.openConnection()
            // macOS often makes the headset mic the default again on reconnect.
            after(5) {
                if isBluetooth(defaultInput()), let mic = builtInMic() { setDefaultInput(mic) }
                after(2) {
                    report(headset()?.callMode == false ? "Fixed: back in stereo"
                                                        : "Still in call mode: try turning the headphones off and on")
                }
            }
        }
    }
}

// MARK: - Terminal output

func printStatus() {
    if let h = headset() {
        print("Headphones: \(h.name): \(h.mode) [\(h.channels) ch, \(Int(h.rate)) Hz]")
    } else {
        print("Headphones: no Bluetooth headphones connected")
    }
    print("Default mic: \(name(defaultInput()))")
    let l = micListeners()
    print("Listening to a mic: " + (l.isEmpty ? "nothing" : ""))
    for x in l { print("  \(x.app): \(x.mics.isEmpty ? "unknown mic" : x.mics.joined(separator: ", "))\(x.bluetooth ? "  <- headphone mic" : "")") }
}
