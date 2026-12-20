// SPDX-License-Identifier: MIT

import Defaults
import Foundation

@main
struct DisplayLevelTests {
    static func main() {
        precondition(Defaults.Keys.monitorControls.defaultValue)
        precondition(!Defaults.Keys.linkDisplayBrightness.defaultValue)
        // Override values for this test process only, without writing any preferences.
        UserDefaults.standard.setVolatileDomain(
            ["monitorControls": false, "linkDisplayBrightness": true], forName: UserDefaults.argumentDomain
        )
        precondition(!Defaults[.monitorControls] && Defaults[.linkDisplayBrightness])

        let builtIn = MonitorScreen(id: 5, name: "Laptop", portrait: false, builtIn: true)
        let first = MonitorScreen(id: 41, name: "Screen", portrait: false, builtIn: false)
        let second = MonitorScreen(id: 33, name: "Screen", portrait: true, builtIn: false)
        let screens = [builtIn, first, second]
        precondition(first.label(among: screens) != second.label(among: screens))
        let third = MonitorScreen(id: 14, name: "Screen", portrait: true, builtIn: false)
        precondition(Set((screens + [third]).map { $0.label(among: screens + [third]) }).count == 4)

        var rows = screens.map {
            DisplayLevel(target: .brightness($0.id, native: $0.builtIn), label: $0.name, percent: 50)
        }
        let audio = DisplayLevel(target: .audio(42, monitor: nil), label: "Speakers", percent: 36, muted: false)
        rows.append(audio)
        precondition(LevelRouting.displayAudio(rows) == nil)
        precondition(LevelRouting.brightness(rows, under: 0, linked: true, builtIn: false).isEmpty)
        precondition(LevelRouting.brightness(rows, under: 5, linked: false, builtIn: true).isEmpty)
        let active = LevelRouting.brightness(rows, under: second.id, linked: false, builtIn: false)
        precondition(active.count == 1 && active[0].target.screen == second.id)
        LevelEdit.step(active.map(\.target), up: true).apply(to: &rows)
        precondition(rows.map(\.percent) == [50, 50, 56, 36])
        let all = LevelRouting.brightness(rows, under: second.id, linked: true, builtIn: false)
        LevelEdit.step(all.map(\.target), up: true).apply(to: &rows)
        precondition(rows.map(\.percent) == [62, 62, 62, 36])
        LevelEdit.drag(rows[1].target, 101).apply(to: &rows)
        precondition(rows.map(\.percent) == [62, 100, 62, 36])
        LevelEdit.mute(audio.target).apply(to: &rows)
        precondition(rows[3].muted == true && rows[3].percent == 36)
        LevelEdit.drag(audio.target, 20).apply(to: &rows)
        precondition(rows[3].muted == false && rows[3].percent == 20)
        rows[3] = DisplayLevel(target: .audio(72, monitor: first.id), label: "Monitor", percent: 65)
        precondition(LevelRouting.displayAudio(rows) == rows[3])
        let before = rows
        LevelEdit.drag(audio.target, 80).apply(to: &rows)
        LevelEdit.mute(rows[3].target).apply(to: &rows)
        precondition(rows == before)
        for _ in 0..<30 { LevelEdit.step([rows[3].target], up: false).apply(to: &rows) }
        precondition(rows[3].percent == 0)
        LevelEdit.step([rows[3].target], up: true).apply(to: &rows)
        precondition(rows[3].percent == 6)
        print("PASS per-screen routing, duplicate names, linked keys, independent sliders, mute, limits and output changes")
    }
}
