// SPDX-License-Identifier: MIT
// Stand-ins for hardware; this test executable does not link any real device backend.
import CoreGraphics
import Foundation

private var writes: [String] = []
private var fail = false

final class ExternalMonitor {
    enum Control { case brightness, volume }
    var retryAfter: TimeInterval?
    var brightnessRetryAfter: TimeInterval?
    func refresh() {}
    func beginBrightnessRead() {}
    func beginAudioRead() {}
    func read(_ control: Control, on id: UInt32) -> Int? {
        guard [12, 13].contains(id) else { return nil }
        return control == .brightness ? 55 : 20
    }
    func readMute(on _: UInt32) -> Bool? { false }
    func write(_ percent: Int, to control: Control, on id: UInt32) -> Bool {
        writes.append("\(id) \(control) \(percent)")
        return !fail
    }
    func writeMute(_ muted: Bool, on id: UInt32) -> Bool {
        writes.append("\(id) mute \(muted)")
        return !fail
    }
}

final class NativeBrightness {
    init?() {}
    func read(_ id: UInt32) -> Int? { id == 1 ? 80 : nil }
    func write(_ value: Int, on id: UInt32) -> Bool {
        writes.append("\(id) native \(value)")
        return !fail
    }
}

final class OutputAudio {
    struct State {
        let id: UInt32
        let displayID: UInt32?
        let name = "Output"
        var volume: Int? { displayID == nil ? 24 : nil }
        var muted: Bool? { displayID == nil ? false : nil }
    }
    var current = State(id: 40, displayID: 13)
    func read() -> State? { current }
    func setMute(_ muted: Bool, for id: UInt32) -> Bool {
        writes.append("\(id) mute \(muted)")
        return true
    }
    func setVolume(_ level: Int, for id: UInt32) -> Bool {
        writes.append("\(id) volume \(level)")
        return true
    }
}

@main
struct MonitorHardwareTests {
    static func main() {
        let io = MonitorHardware()
        io.readDisplays([1, 12, 13, 42].map { MonitorScreen(id: $0, name: "Screen", portrait: false, builtIn: $0 == 1) })
        io.readAudio()
        precondition(io.levels.count == 4 && writes.isEmpty)
        let targets = io.levels.map(\.target)
        precondition(io.apply([.drag(targets[1], 49), .drag(targets[1], 41)]) { false })
        precondition(writes == ["12 brightness 41"])
        writes.removeAll()
        precondition(io.apply([.step([targets[2], targets[1], targets[0]], up: true)]) { false })
        precondition(writes == ["1 native 61", "12 brightness 61", "13 brightness 61"])
        writes.removeAll()
        precondition(io.apply([.step([targets[3]], up: true)]) { false })
        precondition(io.apply([.mute(targets[3])]) { false })
        precondition(writes == ["13 volume 26", "13 mute true"])
        writes.removeAll()
        io.audio.current = .init(id: 51, displayID: nil)
        precondition(!io.apply([.drag(targets[3], 77)]) { false })
        precondition(!io.apply([.drag(targets[1], 22)]) { true })
        precondition(writes.isEmpty)
        io.readAudio()
        let output = io.levels[3].target
        precondition(io.apply([.drag(output, 27)]) { false })
        precondition(io.apply([.mute(output)]) { false })
        precondition(writes == ["51 volume 27", "51 mute true"])
        fail = true
        precondition(!io.apply([.drag(targets[2], 35)]) { false })
        precondition(io.levels[2].percent == 61)
        print("PASS mock I/O, coalescing, display linking, audio fallback, cancellation, stale and failed writes")
    }
}
