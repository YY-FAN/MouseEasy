// MIT License
// Copyright (c) 2021-2026 LinearMouse

import AppKit
import IOKit.hidsystem
import os.log

/// AX access is also needed for window focus actions, independently of event posting.
enum AccessibilityPermission {
    private static let queue = DispatchQueue(label: "app.linearmouse.permissions", qos: .utility)
    private static let log = OSLog(subsystem: Bundle.main.bundleIdentifier!, category: "AccessibilityPermission")

    struct Snapshot {
        let accessibility: Bool
        let postEvent: Bool
        let hidPostEvent: IOHIDAccessType

        var enabled: Bool {
            // AX and CG preflight can retain stale grants after a permission is revoked.
            // IOHIDCheckAccess also detects removal of the entry (unknown).
            accessibility && hidPostEvent == kIOHIDAccessTypeGranted
        }
    }

    /// A newly granted AX permission can precede event access in the current process.
    /// Permit one restart for that transition; startup still validates all permissions.
    struct AuthorizationProgress {
        private var observedUntrustedAccessibility: Bool
        private var completed = false

        init(accessibilityInitiallyTrusted: Bool) {
            observedUntrustedAccessibility = !accessibilityInitiallyTrusted
        }

        mutating func shouldRestart(after snapshot: Snapshot, isDragging: Bool) -> Bool {
            if !snapshot.accessibility {
                observedUntrustedAccessibility = true
            }
            let newlyGranted = observedUntrustedAccessibility && snapshot.accessibility
            guard !completed, !isDragging, snapshot.enabled || newlyGranted else {
                return false
            }
            completed = true
            return true
        }
    }

    static var enabled: Bool {
        AXIsProcessTrusted()
    }

    static var upgradeHint: String {
        NSLocalizedString(
            "If an update asks for permission again and MouseEasy is already listed, select the old entry and click the minus (−) button. Then drag in the updated app and turn on its switch.",
            comment: "Help shown before and during drag-to-authorize after an update."
        )
    }

    static func check(completion: @escaping (Snapshot) -> Void) {
        // IOHIDCheckAccess performs blocking IPC to tccd. Never call it on the event thread.
        queue.async {
            let snapshot = Snapshot(
                accessibility: enabled,
                postEvent: CGPreflightPostEventAccess(),
                hidPostEvent: IOHIDCheckAccess(kIOHIDRequestTypePostEvent)
            )
            os_log(
                "Permission check: AX=%{public}d, PostEvent=%{public}d, HIDPostEvent=%{public}d",
                log: log,
                type: .info,
                snapshot.accessibility,
                snapshot.postEvent,
                snapshot.hidPostEvent.rawValue
            )
            DispatchQueue.main.async { completion(snapshot) }
        }
    }

    /// Used only to finish setting up the menu bar, not to restart the app or validate event access.
    static func pollingUntilEnabled(completion: @escaping () -> Void) {
        guard enabled else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                pollingUntilEnabled(completion: completion)
            }
            return
        }
        completion()
    }

    /// This URL opens the appropriate pane even after the macOS 27.3 split.
    /// Let the user choose the scope in Settings without a second consent prompt.
    static func openSettings() {
        NSWorkspace.shared
            .open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    enum Naming {
        case accessibility
        case deviceControl
        case protectionOverride

        init(macOSMajorVersion major: Int, macOSMinorVersion minor: Int) {
            if major > 27 || (major == 27 && minor >= 3) {
                self = .protectionOverride
            } else if major == 27 {
                self = .deviceControl
            } else {
                self = .accessibility
            }
        }

        static var current: Self {
            let version = ProcessInfo.processInfo.operatingSystemVersion
            return Self(macOSMajorVersion: version.majorVersion, macOSMinorVersion: version.minorVersion)
        }

        var usesAppPicker: Bool { self == .protectionOverride }

        var settingsPaneKey: String {
            switch self {
            case .accessibility: return "Accessibility"
            case .deviceControl: return "Device Control and Data Access"
            case .protectionOverride: return "System & App Protection Override"
            }
        }

        var formerNameKey: String? {
            // On 27.3+ Accessibility is a different, separately listed permission.
            self == .deviceControl ? "Accessibility" : nil
        }
    }
}
