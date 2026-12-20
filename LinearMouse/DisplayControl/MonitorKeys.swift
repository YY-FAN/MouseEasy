// MIT License

import AppKit
import IOKit.hidsystem
import ObservationToken

/// Main-run-loop only. The handler must decide from cached state and enqueue
/// any device I/O elsewhere. Returning false preserves the original system key.
final class MonitorKeys {
    enum Key: Hashable {
        case brightnessUp, brightnessDown, volumeUp, volumeDown, mute

        fileprivate init?(code: Int32) {
            switch code {
            case NX_KEYTYPE_BRIGHTNESS_UP: self = .brightnessUp
            case NX_KEYTYPE_BRIGHTNESS_DOWN: self = .brightnessDown
            case NX_KEYTYPE_SOUND_UP: self = .volumeUp
            case NX_KEYTYPE_SOUND_DOWN: self = .volumeDown
            case NX_KEYTYPE_MUTE: self = .mute
            default: return nil
            }
        }
    }

    /// Keep the whole press with whoever received its first down. In particular,
    /// plugging in a screen mid-hold must not steal a system key's repeats.
    final class Presses {
        private var claimed = Set<Key>()

        func consume(_ event: NSEvent, handler: (Key) -> Bool) -> Bool {
            guard event.type == .systemDefined,
                  event.subtype.rawValue == NX_SUBTYPE_AUX_CONTROL_BUTTONS else {
                return false
            }
            // Mirrors the NXEventData layout in KeyKit.postSystemDefinedKey.
            let data = event.data1
            guard let key = Key(code: Int32((data >> 16) & 0xFFFF)) else { return false }
            let state = Int32((data >> 8) & 0xFF)
            if state == NX_KEYUP {
                return claimed.remove(key) != nil
            }
            guard state == NX_KEYDOWN else { return false }

            // Keep shortcuts like Option + volume, Cmd + brightness and
            // Shift + Option fine steps native. Fn can produce the media key.
            let plain = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            if data & 1 != 0 {
                guard claimed.contains(key) else { return false }
                if plain, key != .mute { _ = handler(key) }
                return true
            }

            claimed.remove(key)
            guard plain, handler(key) else { return false }
            claimed.insert(key)
            return true
        }
    }

    var onFailure: (() -> Void)?
    private var handler: ((Key) -> Bool)?
    private var token: ObservationToken?
    private var control: EventTap.Control?
    private lazy var recovery = EventTapRecovery(attempt: { [weak self] finish in
        finish(self?.install() == true ? .started : .failed)
    }, onFailure: { [weak self] _ in
        self?.stop()
        self?.onFailure?()
    })

    @discardableResult
    func start(handler: @escaping (Key) -> Bool) -> Bool {
        precondition(Thread.isMainThread)
        self.handler = handler
        if token != nil { return true }
        recovery.stop()
        guard install() else {
            self.handler = nil
            return false
        }
        return true
    }

    func stop() {
        precondition(Thread.isMainThread)
        recovery.stop()
        handler = nil
        control?.isEnabled = false
        control = nil
        token = nil
    }

    private func install() -> Bool {
        guard handler != nil,
              let type = CGEventType(rawValue: UInt32(NSEvent.EventType.systemDefined.rawValue)) else {
            return false
        }
        let control = EventTap.Control()
        let presses = Presses()
        // EventTap handles timeouts and silent disables. A permanently invalid
        // port needs a fresh subscription, with bounded retries across wake.
        token = try? EventTap.observe([type], at: .main, onInvalidated: { [weak self] in
            guard let self, self.control === control else { return }
            self.control = nil
            token = nil
            recovery.stop()
            recovery.start()
        }, control: control) { [weak self] _, event in
            guard let self, self.control === control, let handler,
                  let systemEvent = NSEvent(cgEvent: event) else {
                return event
            }
            return presses.consume(systemEvent, handler: handler) ? nil : event
        }
        self.control = token == nil ? nil : control
        return token != nil
    }
}
