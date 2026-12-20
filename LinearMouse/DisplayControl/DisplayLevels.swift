// SPDX-License-Identifier: MIT

import CoreGraphics
import Foundation

/// A screen name isn't an identifier: the same monitor model can occur twice.
struct MonitorScreen: Equatable {
    let id: CGDirectDisplayID
    let name: String
    let portrait: Bool
    let builtIn: Bool

    func label(among screens: [MonitorScreen]) -> String {
        let matches = screens.filter { $0.name == name }
        guard matches.count > 1 else { return name }
        if matches.filter({ $0.portrait == portrait }).count == 1 {
            let orientation = portrait ? NSLocalizedString("Portrait", comment: "") : NSLocalizedString("Landscape", comment: "")
            return "\(name) · \(orientation)"
        }
        return "\(name) · \((matches.firstIndex(of: self) ?? 0) + 1)"
    }
}

struct DisplayLevel: Equatable {
    enum Target: Hashable {
        case brightness(CGDirectDisplayID, native: Bool)
        case audio(UInt32, monitor: CGDirectDisplayID?)

        var screen: CGDirectDisplayID? {
            if case let .brightness(id, _) = self { return id }
            return nil
        }
    }

    let target: Target
    let label: String
    var percent: Int
    /// nil means no mute control is available.
    var muted: Bool?
}

/// Routing is decided without opening a device or waiting on hardware in an event tap.
enum LevelRouting {
    static func brightness(
        _ rows: [DisplayLevel], under cursor: CGDirectDisplayID?, linked: Bool, builtIn: Bool
    ) -> [DisplayLevel] {
        guard let cursor, let current = rows.first(where: { $0.target.screen == cursor }) else { return [] }
        let others = rows.filter { $0.target.screen != nil && $0.target != current.target }
        if linked && !others.isEmpty { return [current] + others }
        // Keep macOS keyboard handling, automatic brightness and HUD for the laptop panel.
        return builtIn ? [] : [current]
    }

    static func displayAudio(_ rows: [DisplayLevel]) -> DisplayLevel? {
        rows.first {
            if case .audio(_, .some) = $0.target { return true }
            return false
        }
    }

    static func step(_ current: Int, up: Bool) -> Int {
        min(100, max(0, current + (up ? 6 : -6)))
    }
}

/// Keys adjust relative to the current hardware value. Sliders are absolute.
/// Fold a burst into one write per device, preserving ordering and end stops.
enum LevelEdit {
    typealias Target = DisplayLevel.Target
    case drag(Target, Int)
    case step([Target], up: Bool)
    case mute(Target)

    var primary: Target? {
        switch self {
        case let .drag(target, _), let .mute(target): return target
        case let .step(targets, _): return targets.first
        }
    }

    var relativeTarget: Target? {
        if case .drag = self { return nil }
        return primary
    }

    func apply(to rows: inout [DisplayLevel]) {
        guard let primary, let index = rows.firstIndex(where: { $0.target == primary }) else { return }
        switch self {
        case let .drag(_, value):
            rows[index].percent = min(100, max(0, value))
            if rows[index].muted == true && value > 0 { rows[index].muted = false }
        case let .step(targets, up):
            let value = LevelRouting.step(rows[index].percent, up: up)
            for i in rows.indices where targets.contains(rows[i].target) {
                rows[i].percent = value
                if rows[i].muted == true && value > 0 { rows[i].muted = false }
            }
        case .mute:
            rows[index].muted?.toggle()
        }
    }
}
