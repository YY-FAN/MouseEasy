// SPDX-License-Identifier: MIT

import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation
import IOKit

/// Call on the controller's serial queue. Notifications arrive on the main queue;
/// the next read rebinds listeners if the system selected another output.
final class OutputAudio {
    struct State {
        let id: AudioDeviceID
        let name: String
        let volume: Int?
        let muted: Bool?
        let displayID: CGDirectDisplayID?
    }

    private let defaultOutput = Property(
        AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, global: true
    )
    private var observation: Observation?

    func observe(_ changed: @escaping () -> Void) {
        observation = Observation(changed)
        observation?.watch([defaultOutput])
        _ = read()
    }

    func stopObserving() {
        observation?.watch([])
        observation = nil
    }

    func read() -> State? {
        guard let id = defaultOutput.get(UInt32(0)), id != kAudioObjectUnknown else {
            observation?.watch([defaultOutput])
            return nil
        }

        let levels = volumeControls(id)
        let mute = Property(id, kAudioDevicePropertyMute)
        let muted = mute.writable ? mute.get(UInt32(0)).map { $0 != 0 } : nil
        var fields: Set<Property> = [
            defaultOutput, Property(id, kAudioObjectPropertyName, global: true),
            Property(id, kAudioDevicePropertyDeviceIsAlive, global: true),
            Property(id, kAudioObjectPropertyControlList, global: true)
        ]
        fields.formUnion(levels.map(\.property))
        if muted != nil { fields.insert(mute) }
        observation?.watch(fields)

        let name = Property(id, kAudioObjectPropertyName, global: true).string ?? ""
        let display = levels.isEmpty ? Self.displayID(for: id) : nil
        guard defaultOutput.get(UInt32(0)) == id else { return nil }
        return State(
            id: id,
            name: name.isEmpty ? NSLocalizedString("Sound & Playback", comment: "") : name,
            volume: levels.map(\.value).max().map { Int(($0 * 100).rounded()) },
            muted: muted,
            displayID: display
        )
    }

    @discardableResult
    func setVolume(_ percent: Int, for id: AudioDeviceID) -> Bool {
        guard id != kAudioObjectUnknown, defaultOutput.get(UInt32(0)) == id else { return false }
        let levels = volumeControls(id)
        guard !levels.isEmpty else { return false }
        let target = Self.rescaled(levels.map(\.value), to: percent)
        for (index, level) in levels.enumerated() {
            guard defaultOutput.get(UInt32(0)) == id else { return false }
            if !level.property.set(target[index]) {
                // If the second channel rejected the change, restore the first.
                if index > 0, defaultOutput.get(UInt32(0)) == id {
                    _ = levels[0].property.set(levels[0].value)
                }
                return false
            }
        }
        return true
    }

    @discardableResult
    func setMute(_ muted: Bool, for id: AudioDeviceID) -> Bool {
        let control = Property(id, kAudioDevicePropertyMute)
        guard id != kAudioObjectUnknown, control.writable, defaultOutput.get(UInt32(0)) == id else { return false }
        return control.set(UInt32(muted ? 1 : 0))
    }

    // Virtual main applies the device's preferred channel layout and preserves balance.
    // Some third-party drivers only expose physical controls.
    private func volumeControls(_ id: AudioDeviceID) -> [(property: Property, value: Float)] {
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar] {
            let control = Property(id, selector)
            if let value = control.level { return [(control, value)] }
        }
        let channels = Property(id, kAudioDevicePropertyPreferredChannelsForStereo)
            .get((UInt32(1), UInt32(2))) ?? (1, 2)
        guard channels.0 > 0, channels.1 > 0, channels.0 != channels.1 else { return [] }
        let left = Property(id, kAudioDevicePropertyVolumeScalar, channel: channels.0)
        let right = Property(id, kAudioDevicePropertyVolumeScalar, channel: channels.1)
        guard let l = left.level, let r = right.level else { return [] }
        return [(left, l), (right, r)]
    }

    static func rescaled(_ levels: [Float], to percent: Int) -> [Float] {
        let desired = Float(min(100, max(0, percent))) / 100
        let peak = levels.max() ?? 0
        return levels.map { peak > 0 ? ($0 / peak) * desired : desired }
    }

    // A name or EDID alone can describe multiple identical monitors. Join the complete
    // HAL device UID to its DCP audio driver and use that driver's physical display port.
    static func displayID(for id: AudioDeviceID) -> CGDirectDisplayID? {
        guard let type = Property(id, kAudioDevicePropertyTransportType, global: true).get(UInt32(0)),
              type == kAudioDeviceTransportTypeHDMI || type == kAudioDeviceTransportTypeDisplayPort,
              let uid = Property(id, kAudioDevicePropertyDeviceUID, global: true).string,
              !uid.isEmpty, let port = audioPort(uid: uid) else { return nil }

        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return nil }
        let connections = ids.prefix(Int(count)).compactMap { display -> (CGDirectDisplayID, String, String?)? in
            guard CGDisplayIsBuiltin(display) == 0,
                  let connection = ExternalMonitor.connection(for: display) else { return nil }
            return (display, connection.port, connection.edidUUID)
        }
        return matchingDisplay(uid: uid, port: port, connections: connections)
    }

    static func matchingDisplay(
        uid: String, port: String, connections: [(id: CGDirectDisplayID, port: String, edid: String?)]
    ) -> CGDirectDisplayID? {
        let matches = connections.filter { $0.port == port }
        guard !port.isEmpty, matches.count == 1, let display = matches.first else { return nil }
        // Reject stale routing after hot-plug when both sides publish an EDID.
        if let prefix = uid.split(separator: "_").first, let audioEDID = UUID(uuidString: String(prefix)),
           let edid = display.edid.flatMap(UUID.init(uuidString:)), edid != audioEDID { return nil }
        return display.id
    }

    private static func audioPort(uid: String) -> String? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(0, IOServiceMatching("DCPAVAudioDriver"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        var result: String?
        while true {
            let driver = IOIteratorNext(iterator)
            guard driver != 0 else { return IOIteratorIsValid(iterator) == 0 ? nil : result }
            defer { IOObjectRelease(driver) }
            let value = IORegistryEntryCreateCFProperty(driver, "device UID" as CFString, nil, 0)
            guard value?.takeRetainedValue() as? String == uid else { continue }
            var path = [CChar](repeating: 0, count: 1024)
            guard result == nil, IORegistryEntryGetPath(driver, kIOServicePlane, &path) == KERN_SUCCESS,
                  let segment = String(cString: path).split(separator: "/").first(where: {
                      $0.contains(":dcpav-audio-interface-epic:")
                  }), let port = segment.split(separator: ":").first else { return nil }
            result = String(port)
        }
    }

    private struct Property: Hashable {
        let object: AudioObjectID
        let selector: AudioObjectPropertySelector
        let scope: AudioObjectPropertyScope
        let channel: AudioObjectPropertyElement

        init(
            _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
            global: Bool = false, channel: UInt32 = 0
        ) {
            self.object = object
            self.selector = selector
            scope = global ? kAudioObjectPropertyScopeGlobal : kAudioDevicePropertyScopeOutput
            self.channel = channel
        }

        var address: AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: channel)
        }

        var writable: Bool {
            var key = address
            var result = DarwinBoolean(false)
            return AudioObjectHasProperty(object, &key) &&
                AudioObjectIsPropertySettable(object, &key, &result) == noErr && result.boolValue
        }

        var level: Float? {
            guard writable, let level = get(Float(0)), (0 ... 1).contains(level) else { return nil }
            return level
        }

        var string: String? {
            guard let reference = get(Unmanaged<CFString>?.none), let reference else { return nil }
            return reference.takeRetainedValue() as String
        }

        func get<T>(_ initial: T) -> T? {
            var key = address
            var value = initial
            var size = UInt32(MemoryLayout<T>.size)
            let status = withUnsafeMutablePointer(to: &value) {
                AudioObjectGetPropertyData(object, &key, 0, nil, &size, $0)
            }
            return status == noErr && size == MemoryLayout<T>.size ? value : nil
        }

        func set<T>(_ value: T) -> Bool {
            var key = address
            return withUnsafePointer(to: value) {
                AudioObjectSetPropertyData(object, &key, 0, nil, UInt32(MemoryLayout<T>.size), $0)
            } == noErr
        }
    }

    private final class Observation {
        let changed: () -> Void
        private var fields: Set<Property> = []
        private lazy var listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.changed() }

        init(_ changed: @escaping () -> Void) {
            self.changed = changed
        }

        func watch(_ next: Set<Property>) {
            for field in fields.subtracting(next) {
                var address = field.address
                AudioObjectRemovePropertyListenerBlock(field.object, &address, .main, listener)
                fields.remove(field)
            }
            for field in next.subtracting(fields) {
                var address = field.address
                if AudioObjectAddPropertyListenerBlock(field.object, &address, .main, listener) == noErr {
                    fields.insert(field)
                }
            }
        }

        deinit {
            watch([])
        }
    }
}
