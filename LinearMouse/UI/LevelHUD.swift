// SPDX-License-Identifier: MIT

import AppKit

extension DisplayLevel {
    var symbol: String {
        if target.screen != nil { return "sun.max.fill" }
        if muted == true || percent == 0 { return "speaker.slash.fill" }
        return "speaker.wave.\(percent > 65 ? 3 : percent > 32 ? 2 : 1).fill"
    }

    var valueText: String {
        muted == true ? NSLocalizedString("Muted", comment: "") : "\(percent)%"
    }

    var image: NSImage? {
        if #available(macOS 11, *) {
            return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        return nil
    }
}

/// Only shown for keys that macOS could not handle itself.
final class LevelHUD {
    private var panel: NSPanel?
    private var dismiss: DispatchWorkItem?

    func show(_ row: DisplayLevel) {
        let screen = NSScreen.screens.first { display in
            if let id = row.target.screen { return display.displayID == id }
            return display.frame.contains(NSEvent.mouseLocation)
        }
        guard let frame = screen?.visibleFrame else { return }
        let rect = NSRect(x: frame.midX - 113, y: frame.maxY - 62, width: 226, height: 40).integral
        let window = panel ?? NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: false)
        panel = window
        window.backgroundColor = .clear
        window.isOpaque = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        window.level = .statusBar
        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: rect.size))
        effect.appearance = NSAppearance(named: .darkAqua)
        effect.material = .hudWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 20
        effect.layer?.masksToBounds = true
        let icon = NSImageView(frame: NSRect(x: 13, y: 10, width: 20, height: 20))
        icon.image = row.image
        icon.contentTintColor = .labelColor
        effect.addSubview(icon)
        let track = NSView(frame: NSRect(x: 42, y: 17, width: 119, height: 6))
        track.wantsLayer = true
        track.layer?.cornerRadius = 3
        track.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.26).cgColor
        let fill = NSView(frame: NSRect(x: 0, y: 0, width: row.muted == true ? 0 : 119 * CGFloat(row.percent) / 100, height: 6))
        fill.wantsLayer = true
        fill.layer?.backgroundColor = NSColor.white.cgColor
        fill.layer?.cornerRadius = 3
        track.addSubview(fill)
        effect.addSubview(track)
        let label = NSTextField(labelWithString: row.valueText)
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        label.alignment = .right
        label.frame = NSRect(x: 164, y: 11, width: 48, height: 17)
        effect.addSubview(label)
        window.contentView = effect
        window.setFrame(rect, display: true)
        window.orderFrontRegardless()
        dismiss?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        dismiss = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: work)
    }

    func hide() {
        dismiss?.cancel()
        dismiss = nil
        panel?.orderOut(nil)
    }
}
