import AppKit
import IOKit.hidsystem

/// Synthetic events only. Does not start an event tap or post any input.
@main
struct MonitorKeysTests {
    static func main() {
        let presses = MonitorKeys.Presses()
        var received = [MonitorKeys.Key]()
        var accept = true
        var checks = 0

        func send(
            _ code: Int32,
            _ action: Int32 = NX_KEYDOWN,
            repeatKey: Bool = false,
            flags: NSEvent.ModifierFlags = [],
            subtype: Int16 = Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS)
        ) -> Bool {
            let data = Int(code) << 16 | Int(action) << 8 | (repeatKey ? 1 : 0)
            let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: -1, context: nil, subtype: subtype, data1: data, data2: -1
            )!
            let restored = NSEvent(cgEvent: event.cgEvent!)!
            checks += 1
            return presses.consume(restored) { key in
                received.append(key)
                return accept
            }
        }

        let codes: [(Int32, MonitorKeys.Key)] = [
            (NX_KEYTYPE_BRIGHTNESS_UP, .brightnessUp), (NX_KEYTYPE_BRIGHTNESS_DOWN, .brightnessDown),
            (NX_KEYTYPE_SOUND_UP, .volumeUp), (NX_KEYTYPE_SOUND_DOWN, .volumeDown), (NX_KEYTYPE_MUTE, .mute)
        ]
        for (code, key) in codes {
            received.removeAll()
            precondition(send(code, flags: [.function, .capsLock]))
            precondition(send(code, repeatKey: true))
            precondition(send(code, repeatKey: true, flags: .option))
            precondition(send(code, NX_KEYUP, flags: .option))
            precondition(!send(code, NX_KEYUP))
            precondition(received == (key == .mute ? [key] : [key, key]))
        }
        received.removeAll()
        for flags: NSEvent.ModifierFlags in [.command, .shift, .option, .control, [.shift, .option]] {
            precondition(!send(NX_KEYTYPE_BRIGHTNESS_UP, flags: flags))
            precondition(!send(NX_KEYTYPE_BRIGHTNESS_UP, repeatKey: true))
            precondition(!send(NX_KEYTYPE_BRIGHTNESS_UP, NX_KEYUP))
        }
        precondition(!send(NX_KEYTYPE_PLAY))
        precondition(!send(NX_KEYTYPE_ILLUMINATION_UP))
        precondition(!send(NX_KEYTYPE_SOUND_UP, subtype: Int16(NX_SUBTYPE_AUX_MOUSE_BUTTONS)))
        precondition(!send(NX_KEYTYPE_SOUND_UP, NX_FLAGSCHANGED))
        precondition(received.isEmpty)

        accept = false
        precondition(!send(NX_KEYTYPE_SOUND_DOWN))
        accept = true
        precondition(!send(NX_KEYTYPE_SOUND_DOWN, repeatKey: true))
        precondition(!send(NX_KEYTYPE_SOUND_DOWN, NX_KEYUP))
        precondition(received == [.volumeDown])

        precondition(send(NX_KEYTYPE_BRIGHTNESS_UP))
        precondition(send(NX_KEYTYPE_SOUND_DOWN))
        accept = false
        precondition(send(NX_KEYTYPE_BRIGHTNESS_UP, repeatKey: true))
        precondition(send(NX_KEYTYPE_SOUND_DOWN, NX_KEYUP))
        precondition(send(NX_KEYTYPE_BRIGHTNESS_UP, NX_KEYUP))
        print("PASS: \(checks) media key events, repeat, shortcuts, ownership and mute")
    }
}
