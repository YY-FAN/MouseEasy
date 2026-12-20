// MIT License
// Copyright (c) 2021-2026 LinearMouse

import SwiftUI

class AccessibilityPermissionWindow: NSWindow {
    static let shared = AccessibilityPermissionWindow()
    private let permissionNaming = AccessibilityPermission.Naming.current
    private var guideActive = false
    private var permissionTimer: Timer?
    private var checking = false
    private var authorizationID = 0
    private var authorizationProgress = AccessibilityPermission
        .AuthorizationProgress(accessibilityInitiallyTrusted: true)
    private var dragPanel: PermissionDragPanel?
    private var follower: SettingsWindowFollower?

    private func startDragGuidance() {
        let panel = PermissionDragPanel()
        let returnToGuide: () -> Void = { [weak self] in
            self?.stopGuidance()
            self?.show()
        }
        panel.onCancel = returnToGuide
        panel.prepare(from: NSEvent.mouseLocation)
        dragPanel = panel
        let follower = SettingsWindowFollower { [weak panel] frame in panel?.follow(frame) }
        follower.onUnavailable = returnToGuide
        self.follower = follower
        orderOut(nil)
        follower.start()
    }

    init() {
        super.init(
            contentRect: .init(x: 0, y: 0, width: 440, height: 260),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        delegate = self
        isReleasedWhenClosed = false
        title = LinearMouse.appName
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        // The picker guide must stay reachable without covering System Settings.
        level = permissionNaming.usesAppPicker ? .normal : .floating
        if permissionNaming.usesAppPicker { collectionBehavior.insert(.moveToActiveSpace) }
        render(eventTapFailed: false)
        center()
    }

    func show(eventTapFailed: Bool = false, activateIfVisible: Bool = false) {
        guard !guideActive else {
            if permissionNaming.usesAppPicker && (activateIfVisible || !isVisible) {
                bringToFront()
            }
            return
        }
        render(eventTapFailed: eventTapFailed)
        if activateIfVisible || !isVisible {
            bringToFront()
        }
    }

    func beginAuthorization() {
        if !guideActive {
            authorizationProgress = .init(accessibilityInitiallyTrusted: AccessibilityPermission.enabled)
            guideActive = true
            if !permissionNaming.usesAppPicker { startDragGuidance() }
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.checkPermission() }
            RunLoop.main.add(timer, forMode: .common)
            permissionTimer = timer
        }
        AccessibilityPermission.openSettings()
        checkPermission()
    }

    func dismiss() {
        stopGuidance()
        orderOut(nil)
    }

    private func render(eventTapFailed: Bool) {
        let view = NSHostingView(rootView: AccessibilityPermissionView(
            eventTapFailed: eventTapFailed, permissionNaming: permissionNaming
        ))
        contentView = view
        setContentSize(view.fittingSize)
    }

    private func checkPermission() {
        guard guideActive, !checking else {
            return
        }
        checking = true
        let expectedAuthorizationID = authorizationID
        AccessibilityPermission.check { [weak self] snapshot in
            guard let self else {
                return
            }
            checking = false
            guard authorizationID == expectedAuthorizationID, guideActive,
                  authorizationProgress.shouldRestart(after: snapshot, isDragging: dragPanel?.isDraggingApp == true)
            else {
                return
            }
            // Restart only after an explicit authorization flow, never from the watchdog.
            stopGuidance()
            Application.restart()
        }
    }

    private func stopGuidance() {
        authorizationID += 1
        guideActive = false
        follower?.stop()
        follower = nil
        dragPanel?.orderOut(nil)
        dragPanel = nil
        permissionTimer?.invalidate()
        permissionTimer = nil
    }
}

extension AccessibilityPermissionWindow: NSWindowDelegate {
    func windowWillClose(_: Notification) {
        stopGuidance()
        NSApplication.shared.terminate(nil)
    }
}
