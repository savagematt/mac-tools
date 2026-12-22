// Keeps Bluetooth headsets out of call mode: if a Bluetooth mic becomes the
// default input, switch the default input back to the built-in mic.
import CoreAudio
import Foundation
setvbuf(stdout, nil, _IOLBF, 0)
let sys = AudioObjectID(kAudioObjectSystemObject)
func addr(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
  AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}
func u32(_ o: AudioObjectID, _ s: AudioObjectPropertySelector) -> UInt32 {
  var a = addr(s), v: UInt32 = 0, n = UInt32(4)
  return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr ? v : 0
}
func hasInput(_ d: AudioObjectID) -> Bool {
  var a = addr(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput), n: UInt32 = 0
  return AudioObjectGetPropertyDataSize(d, &a, 0, nil, &n) == noErr && n > 0
}
func builtInMic() -> AudioObjectID? {
  var a = addr(kAudioHardwarePropertyDevices), n: UInt32 = 0
  guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &n) == noErr, n > 0 else { return nil }
  var ids = [AudioObjectID](repeating: 0, count: Int(n) / 4)
  guard AudioObjectGetPropertyData(sys, &a, 0, nil, &n, &ids) == noErr else { return nil }
  return ids.first { u32($0, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeBuiltIn && hasInput($0) }
}
func check() {
  let t = u32(u32(sys, kAudioHardwarePropertyDefaultInputDevice), kAudioDevicePropertyTransportType)
  guard t == kAudioDeviceTransportTypeBluetooth || t == kAudioDeviceTransportTypeBluetoothLE else { return }
  guard var mic = builtInMic() else { print("\(Date()) no built-in mic available"); return }
  var a = addr(kAudioHardwarePropertyDefaultInputDevice)
  let r = AudioObjectSetPropertyData(sys, &a, 0, nil, 4, &mic)
  print("\(Date()) Bluetooth mic was default input; switched to built-in (status \(r))")
}
// Check at once, and again shortly after in case macOS is still settling.
func changed() { check(); DispatchQueue.main.asyncAfter(deadline: .now() + 2) { check() } }
for s in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyServiceRestarted] {
  var a = addr(s)
  let r = AudioObjectAddPropertyListenerBlock(sys, &a, DispatchQueue.main) { _, _ in changed() }
  if r != noErr { print("listener failed: \(r)"); exit(1) }
}
changed()
dispatchMain()
