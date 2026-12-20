// SPDX-License-Identifier: MIT

import Foundation
import CoreGraphics

/// Accessed exclusively on DisplayControl's serial worker. No input callback
/// waits for DDC, audio device discovery, or a display returning from sleep.
final class MonitorHardware {
    private let native = NativeBrightness()
    private let external = ExternalMonitor()
    let audio = OutputAudio()
    var audioRetryAfter: TimeInterval? { external.retryAfter }
    var brightnessRetryAfter: TimeInterval? { external.brightnessRetryAfter ?? (discovered ? nil : 2) }
    private var discovered = false
    private(set) var levels: [DisplayLevel] = []
    private var lastWrite: [DisplayLevel.Target: TimeInterval] = [:]

    func readDisplays(_ screens: [MonitorScreen]) {
        external.beginBrightnessRead()
        if !discovered && screens.contains(where: { !$0.builtIn }) {
            external.refresh()
        }
        let brightness = screens.compactMap { screen -> DisplayLevel? in
            let apple = native?.read(screen.id)
            guard let value = apple ?? external.read(.brightness, on: screen.id) else { return nil }
            return DisplayLevel(target: .brightness(screen.id, native: apple != nil),
                                label: screen.label(among: screens), percent: value)
        }
        discovered = brightness.count == screens.count
        levels = brightness + levels.filter { $0.target.screen == nil }
    }

    func readAudio() {
        external.beginAudioRead()
        levels.removeAll { $0.target.screen == nil }
        guard let state = audio.read() else { return }
        if let volume = state.volume {
            levels.append(DisplayLevel(target: .audio(state.id, monitor: nil), label: state.name,
                                       percent: volume, muted: state.muted))
        } else if let id = state.displayID, let volume = external.read(.volume, on: id) {
            levels.append(DisplayLevel(target: .audio(state.id, monitor: id), label: state.name,
                                       percent: volume, muted: external.readMute(on: id)))
        }
    }

    private func write(_ value: DisplayLevel, replacing old: DisplayLevel) -> Bool {
        switch value.target {
        case let .brightness(id, native: useNative):
            return useNative ? native?.write(value.percent, on: id) == true :
                external.write(value.percent, to: .brightness, on: id)
        case let .audio(device, monitor: monitor):
            if let id = monitor {
                // An audio switch can race an already queued slider event.
                guard let state = audio.read(), state.id == device, state.displayID == id, state.volume == nil
                else { return false }
                if value.percent != old.percent && !external.write(value.percent, to: .volume, on: id) { return false }
                if let muted = value.muted, muted != old.muted { return external.writeMute(muted, on: id) }
            } else {
                if value.percent != old.percent && !audio.setVolume(value.percent, for: device) { return false }
                if let muted = value.muted, muted != old.muted { return audio.setMute(muted, for: device) }
            }
            return true
        }
    }

    /// Read the starting level once after idle (physical monitor controls,
    /// system brightness changes). Avoid re-reading a lagging panel on key repeat.
    func apply(_ edits: [LevelEdit], cancelled: () -> Bool) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let relative = Set(edits.compactMap(\.relativeTarget))
        for i in levels.indices {
            let target = levels[i].target
            guard relative.contains(target), now - (lastWrite[target] ?? -.infinity) > 1 else { continue }
            guard !cancelled() else { return false }
            switch target {
            case let .brightness(id, native: useNative):
                guard let level = useNative ? native?.read(id) : external.read(.brightness, on: id) else { return false }
                levels[i].percent = level
            case let .audio(_, monitor: .some(id)):
                // Only query the control being changed. A monitor can reply
                // with an empty packet to a second query on the same port.
                if edits.contains(where: { if case .mute(target) = $0 { return true }; return false }) {
                    guard let muted = external.readMute(on: id) else { return false }
                    levels[i].muted = muted
                } else {
                    guard let volume = external.read(.volume, on: id) else { return false }
                    levels[i].percent = volume
                }
            case .audio(_, monitor: nil): break // Kept current by CoreAudio listeners.
            }
        }
        var desired = levels
        for edit in edits { edit.apply(to: &desired) }
        var success = edits.allSatisfy { edit in levels.contains { $0.target == edit.primary } }
        for i in desired.indices where desired[i] != levels[i] {
            guard !cancelled() else { return false }
            if write(desired[i], replacing: levels[i]) {
                lastWrite[desired[i].target] = now
                levels[i] = desired[i]
            } else {
                success = false
            }
        }
        return success
    }
}
