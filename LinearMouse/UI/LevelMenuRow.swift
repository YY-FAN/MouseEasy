// SPDX-License-Identifier: MIT

import AppKit

/// Keep the same AppKit slider throughout tracking, even while a new level
/// arrives from the hardware. Replacing an NSMenuItem would break the drag.
final class LevelMenuRow: NSView {
    private let button = NSButton()
    private let title = NSTextField(labelWithString: "")
    private let slider = NSSlider(value: 0, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let value = NSTextField(labelWithString: "")
    private var row: DisplayLevel

    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)

    static func labelWidth(for levels: [DisplayLevel]) -> CGFloat {
        let widths = levels.map { ($0.label as NSString).size(withAttributes: [.font: font]).width }
        return min(180, max(108, ceil(widths.max() ?? 0) + 4))
    }

    init(_ row: DisplayLevel, labelWidth: CGFloat) {
        self.row = row
        super.init(frame: NSRect(x: 0, y: 0, width: labelWidth + 231, height: 32))
        button.frame = NSRect(x: 10, y: 3, width: 26, height: 26)
        button.title = ""
        (button.cell as? NSButtonCell)?.imageDimsWhenDisabled = false
        button.contentTintColor = row.target.screen == nil ? .controlAccentColor : .systemOrange
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.target = self
        button.action = #selector(toggleMute)
        title.frame = NSRect(x: 40, y: 7, width: labelWidth, height: 18)
        title.lineBreakMode = .byTruncatingMiddle
        title.font = Self.font
        slider.frame = NSRect(x: labelWidth + 46, y: 5, width: 119, height: 22)
        slider.controlSize = .small
        slider.trackFillColor = .controlAccentColor
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(slide)
        value.frame = NSRect(x: labelWidth + 167, y: 7, width: 51, height: 18)
        value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        value.alignment = .right
        value.textColor = .secondaryLabelColor
        [button, title, slider, value].forEach { addSubview($0) }
        update(row)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func update(_ newRow: DisplayLevel) {
        row = newRow
        title.stringValue = row.label
        title.toolTip = row.label
        slider.setAccessibilityLabel(row.label)
        if !slider.isHighlighted { slider.integerValue = row.percent }
        button.isEnabled = row.muted != nil
        let label = row.muted == true ? NSLocalizedString("Unmute", comment: "") : NSLocalizedString("Mute", comment: "")
        button.toolTip = button.isEnabled ? label : nil
        button.setAccessibilityLabel(button.toolTip)
        button.setAccessibilityElement(button.isEnabled)
        button.image = row.image
        if !slider.isHighlighted { value.stringValue = row.valueText }
    }

    @objc private func slide() {
        let percent = Int(slider.doubleValue.rounded())
        value.stringValue = "\(percent)%"
        DisplayControl.shared.submit(.drag(row.target, percent))
    }

    @objc private func toggleMute() {
        guard row.muted != nil else { return }
        DisplayControl.shared.submit(.mute(row.target))
    }
}
