// SPDX-License-Identifier: MIT

import AppKit
import Combine
import Defaults

/// A session belongs to one stable display topology. Each queued operation
/// checks its session before touching a device and before updating the UI.
private final class MonitorSession {
    private let lifetime = CancellationSource()
    let screens: [MonitorScreen]
    lazy var hardware = MonitorHardware() // worker queue only
    var cancelled: Bool { lifetime.token.isCancelled }

    init(screens: [MonitorScreen]) { self.screens = screens }

    func cancel() { lifetime.cancel() }
}

final class DisplayControl: ObservableObject {
    static let shared = DisplayControl()
    @Published private(set) var levels: [DisplayLevel] = []
    @Published private(set) var notice: String?
    private let queue = DispatchQueue(label: "MouseEasy.MonitorIO", qos: .userInitiated)
    private let keys = MonitorKeys()
    private let hud = LevelHUD()
    private var activation: AnyCancellable?
    private var subscriptions = Set<AnyCancellable>()
    private var session: MonitorSession?
    private var running = false
    private var restart: DispatchWorkItem?
    private var pending = [LevelEdit]()
    private var submitting = false
    private var refreshAudio = false
    private var refreshDisplays = false
    private var screenRetry: DispatchWorkItem?
    private var screenRetriesRemaining = 0
    private var audioRetry: DispatchWorkItem?
    private var audioRetriesRemaining = 0
    private var keysReady = false
    private var linked = false

    private init() {}

    func start() {
        guard !running, ProcessEnvironment.isRunningApp else { return }
        running = true
        activation = Defaults.publisher(.monitorControls)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateActivation() }
    }

    private func updateActivation() {
        subscriptions.removeAll()
        guard running, Defaults[.monitorControls] else {
            if session != nil || restart != nil { invalidate() }
            return
        }
        linked = Defaults[.linkDisplayBrightness]
        Defaults.publisher(.linkDisplayBrightness, options: [])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] change in self?.linked = change.newValue }
            .store(in: &subscriptions)

        let workspace = NSWorkspace.shared.notificationCenter
        // Menu-bar-only applications don't post workspace launch/exit notifications.
        NSWorkspace.shared.publisher(for: \.runningApplications, options: [.initial, .new])
            .map { apps in apps.contains { $0.bundleIdentifier == Self.conflictID } }
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconfigure(after: 0.4) }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .merge(with: workspace.publisher(for: NSWorkspace.screensDidWakeNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconfigure(after: 0.55) }
            .store(in: &subscriptions)
        reconfigure()
    }

    func stop() {
        running = false
        activation = nil
        subscriptions.removeAll()
        invalidate()
    }

    private static let conflictID = "app.monitorcontrol.MonitorControl"

    private func invalidate() {
        screenRetry?.cancel()
        screenRetry = nil
        audioRetry?.cancel()
        audioRetry = nil
        restart?.cancel()
        restart = nil
        if let session {
            session.cancel()
            queue.async { session.hardware.audio.stopObserving() }
        }
        session = nil
        pending.removeAll()
        submitting = false
        refreshAudio = false
        refreshDisplays = false
        keys.stop()
        keysReady = false
        hud.hide()
        levels = []
        notice = nil
    }

    private func reconfigure(after delay: TimeInterval = 0) {
        invalidate()
        guard running, Defaults[.monitorControls] else { return }
        let work = DispatchWorkItem { [weak self] in self?.connect() }
        restart = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func connect() {
        guard running, Defaults[.monitorControls] else { return }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: Self.conflictID).isEmpty else {
            notice = NSLocalizedString("Paused while MonitorControl is running. Quit it to resume automatically.", comment: "")
            return
        }
        let screens: [MonitorScreen] = NSScreen.screens.compactMap { screen in
            guard let id = screen.displayID else { return nil }
            let builtIn = CGDisplayIsBuiltin(id) != 0
            let name = builtIn ? NSLocalizedString("Built-in display", comment: "") : screen.localizedName
            return MonitorScreen(id: id, name: name, portrait: screen.frame.height > screen.frame.width, builtIn: builtIn)
        }
        let current = MonitorSession(screens: screens)
        session = current
        queue.async { [weak self, current] in
            guard !current.cancelled else { return }
            current.hardware.audio.observe { [weak self, weak current] in
                guard let self, let current, self.session === current else { return }
                self.refresh(displays: false)
            }
        }
        refresh()
    }

    func refresh(displays: Bool = true) {
        guard session != nil else { return }
        if displays {
            screenRetry?.cancel()
            screenRetry = nil
            screenRetriesRemaining = 3
        }
        audioRetriesRemaining = 6
        audioRetry?.cancel()
        audioRetry = nil
        refreshAudio = true
        refreshDisplays = refreshDisplays || displays
        schedule()
    }

    // Some monitors need more time after wake and return empty DDC replies
    // when queried back-to-back. Never start a continuous polling loop.
    private func retryBrightness(after delay: TimeInterval) {
        guard screenRetriesRemaining > 0, screenRetry == nil, !refreshDisplays else { return }
        screenRetriesRemaining -= 1
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            screenRetry = nil
            refreshDisplays = true
            schedule()
        }
        screenRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1.5, delay), execute: work)
    }

    private func retryAudio(after delay: TimeInterval) {
        guard audioRetriesRemaining > 0, audioRetry == nil, !refreshAudio else { return }
        audioRetriesRemaining -= 1
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            audioRetry = nil
            refreshAudio = true
            schedule()
        }
        audioRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.15, delay), execute: work)
    }

    private func handle(_ key: MonitorKeys.Key) -> Bool {
        guard let session else { return false }
        switch key {
        case .brightnessUp, .brightnessDown:
            let point = NSEvent.mouseLocation
            guard let id = NSScreen.screens.first(where: { $0.frame.contains(point) })?.displayID,
                  let screen = session.screens.first(where: { $0.id == id }) else { return false }
            let group = LevelRouting.brightness(levels, under: id, linked: linked, builtIn: screen.builtIn)
            guard !group.isEmpty else { return false }
            submit(.step(group.map(\.target), up: key == .brightnessUp))
        case .volumeUp, .volumeDown, .mute:
            // macOS already owns the keys and HUD for normal audio outputs.
            guard let row = LevelRouting.displayAudio(levels) else { return false }
            if key == .mute {
                guard row.muted != nil else { return false }
                submit(.mute(row.target))
            } else {
                submit(.step([row.target], up: key == .volumeUp))
            }
        }
        return true
    }

    func submit(_ edit: LevelEdit) {
        guard session != nil else { return }
        // Only keep the last sample of a continuous drag.
        if case let .drag(target, _) = edit, case let .drag(previous, _)? = pending.last, target == previous {
            pending.removeLast()
        }
        pending.append(edit)
        schedule()
    }

    /// Only one batch can be in flight. While the monitor is busy we accumulate
    /// input on the main run loop rather than spawning work for every event.
    private func schedule() {
        guard !submitting, let session, refreshAudio || refreshDisplays || !pending.isEmpty else { return }
        submitting = true
        let edits = pending
        pending.removeAll(keepingCapacity: true)
        let readDisplays = refreshDisplays
        let readAudio = refreshAudio
        refreshDisplays = false
        refreshAudio = false
        queue.async { [weak self] in
            guard !session.cancelled else { return }
            let hardware = session.hardware
            if readDisplays { hardware.readDisplays(session.screens) }
            if readAudio, !session.cancelled { hardware.readAudio() }
            let success = edits.isEmpty || hardware.apply(edits) { session.cancelled }
            let snapshot = hardware.levels
            let audioDelay = readAudio || !success ? hardware.audioRetryAfter : nil
            let brightnessDelay = readDisplays || !success ? hardware.brightnessRetryAfter : nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.session === session else { return }
                submitting = false
                publish(snapshot, success: success, last: edits.last)
                if let brightnessDelay { retryBrightness(after: brightnessDelay) }
                if let audioDelay { retryAudio(after: audioDelay) }
                schedule()
            }
        }
    }

    private func publish(_ snapshot: [DisplayLevel], success: Bool, last: LevelEdit?) {
        // Re-publish failures even when the value is unchanged to roll back
        // the optimistic slider. Native-only setups never need a media key tap.
        if !success || levels != snapshot || last != nil { levels = snapshot }
        let needsKeys = LevelRouting.displayAudio(levels) != nil || levels.contains { row in
            guard let id = row.target.screen else { return false }
            return session?.screens.contains(where: { $0.id == id && !$0.builtIn }) == true
        }
        if !keysReady, needsKeys {
            keys.onFailure = { [weak self] in
                self?.keysReady = false
                self?.notice = NSLocalizedString("Keyboard control unavailable. Use the menu bar sliders.", comment: "")
            }
            keysReady = keys.start { [weak self] key in self?.handle(key) ?? false }
        } else if keysReady, !needsKeys {
            keys.stop()
            keysReady = false
        }
        if !success {
            notice = NSLocalizedString("A control did not respond. Open the menu to refresh.", comment: "")
        } else if !keysReady, needsKeys {
            notice = NSLocalizedString("Keyboard control unavailable. Use the menu bar sliders.", comment: "")
        } else if levels.allSatisfy({ $0.target.screen == nil }) {
            notice = NSLocalizedString("No adjustable display found. Check the connection and DDC/CI.", comment: "")
        } else {
            notice = nil
        }
        guard success, let last, let row = levels.first(where: { $0.target == last.primary }) else { return }
        if case .drag = last { return }
        hud.show(row)
    }
}
