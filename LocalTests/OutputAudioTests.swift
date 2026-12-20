// SPDX-License-Identifier: MIT
// Compile with LinearMouse/DisplayControl/{ExternalMonitor,OutputAudio}.swift.
// Pass --probe to also check local HAL capabilities without changing any device.
import CoreAudio
import CoreGraphics
import Foundation

@main
struct OutputAudioTests {
    static func main() {
        let levels = OutputAudio.rescaled
        precondition(levels([0.2, 0.4], 80) == [0.4, 0.8])
        precondition(levels([0, 0.4], 40) == [0, 0.4])
        precondition(levels([0], 150) == [1])
        precondition(levels([0, 0], 30) == [0.3, 0.3])
        precondition(levels([1, 0.5], -1) == [0, 0])
        let edid = "00000000-0000-0000-0000-000000000001"
        let screens: [(CGDirectDisplayID, String, String?)] = [(80, "dispext0", edid), (82, "dispext1", edid)]
        let match = OutputAudio.matchingDisplay
        precondition(match(edid, "dispext1", screens) == 82)
        precondition(match(edid + "_12345678", "dispext0", screens.reversed()) == 80)
        precondition(match(edid, "dispext2", screens) == nil)
        precondition(match(edid, "dispext1", screens + [(83, "dispext1", edid)]) == nil)
        precondition(match("00000000-0000-0000-0000-000000000002", "dispext0", screens) == nil)
        let audio = OutputAudio()
        precondition(!audio.setMute(true, for: kAudioObjectUnknown))
        precondition(!audio.setVolume(55, for: kAudioObjectUnknown))
        print("PASS audio scaling, channel balance, port routing, stale/ambiguous devices")
        if CommandLine.arguments.contains("--probe") { probe(audio) }
    }

    static func probe(_ audio: OutputAudio) {
        audio.observe {}
        defer { audio.stopObserving() }
        guard let state = audio.read() else { print("No default output"); return }
        if let level = state.volume { precondition((0 ... 100).contains(level)) }
        print("Default output named:", !state.name.isEmpty, "volume:", state.volume != nil, "mute:", state.muted != nil)

        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0
        )
        var size: UInt32 = 0
        precondition(AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr && size > 0)
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        precondition(AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr)
        let matches = devices.compactMap(OutputAudio.displayID(for:))
        print("Audio/display matches:", matches.count, "distinct screens:", Set(matches).count)
    }
}
