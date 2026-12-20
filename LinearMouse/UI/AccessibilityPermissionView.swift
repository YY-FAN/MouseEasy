// MIT License
// Copyright (c) 2021-2026 LinearMouse

import SwiftUI

struct AccessibilityPermissionView: View {
    var eventTapFailed = false
    var permissionNaming = AccessibilityPermission.Naming.current

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 72, height: 72)
                .accessibility(hidden: true)
                .padding(.bottom, 14)

            Text(verbatim: LinearMouse.appName)
                .font(.system(size: 26, weight: .bold))
                .padding(.bottom, 16)

            explanation
                .font(.system(size: 14))
                .lineSpacing(4)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if permissionNaming.usesAppPicker, !eventTapFailed {
                pickerInstructions
                    .padding(.top, 16)
            } else if permissionNaming.formerNameKey != nil, !eventTapFailed {
                permissionFootnote
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }

            primaryButton
                .padding(.top, permissionNaming.usesAppPicker ? 16 : 24)
            if !eventTapFailed {
                VStack(spacing: 6) {
                    if permissionNaming.usesAppPicker {
                        Text("Already listed? Click ⓘ next to MouseEasy to review its access.")
                    } else {
                        Text("Find MouseEasy in System Settings and turn on its switch.")
                        Text(verbatim: AccessibilityPermission.upgradeHint)
                    }
                }
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            }
            helpLink
                .font(.system(size: 15))
                .padding(.top, 16)
        }
        .padding(.horizontal, 32)
        .padding(.top, 40)
        .padding(.bottom, 28)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var pickerInstructions: some View {
        VStack(alignment: .leading, spacing: 10) {
            pickerStep(
                "1", title: "Click + below the list and select MouseEasy.",
                detail: "If MouseEasy isn’t under Recently Requested, click Choose App… and select it in Applications."
            )
            pickerStep(
                "2", title: "Choose what MouseEasy can control.",
                detail: "Choose Apps limits access to specific apps. Some global controls may not work. Override System Protections allows control of your entire Mac."
            )
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsTheme.sectionHeader)
        .cornerRadius(10)
    }

    private func pickerStep(_ number: String, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: number)
                .foregroundColor(SettingsControlColor.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundColor(SettingsTheme.detailText)
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var explanation: Text {
        if eventTapFailed {
            return Text(verbatim: brandedLocalization(
                "LinearMouse could not start mouse input processing. Restart LinearMouse. If the problem persists, get more help."
            ))
        }
        // Keep the sentence in one localization so each language controls its word order.
        let parts = brandedLocalization(
            "LinearMouse needs %@ permission to customize scrolling, pointer movement, and mouse buttons."
        ).components(separatedBy: "%@")
        let permission = Text(NSLocalizedString(permissionNaming.settingsPaneKey, comment: "")).bold()
        var marker = Text(verbatim: "")
        if permissionNaming.formerNameKey != nil {
            marker = Text(verbatim: "1").font(.system(size: 10)).baselineOffset(5)
        }
        return Text(parts[0]) + permission + marker + Text(parts.dropFirst().joined(separator: "%@"))
    }

    private var permissionFootnote: Text {
        let parts = NSLocalizedString(
            "Called %@ in earlier versions of macOS.",
            comment: "Footnote explaining the system permission name in earlier macOS versions."
        ).components(separatedBy: "%@")
        let formerName = NSLocalizedString(permissionNaming.formerNameKey ?? "Accessibility", comment: "")
        return Text("¹ " + parts[0]) + Text(formerName).bold()
            + Text(parts.dropFirst().joined(separator: "%@"))
    }

    private var actionButton: some View {
        Button(action: {
            if eventTapFailed {
                Application.restart()
            } else {
                AccessibilityPermissionWindow.shared.beginAuthorization()
            }
        }) {
            Label(eventTapFailed ? NSLocalizedString("Restart MouseEasy", comment: "") : NSLocalizedString("Open System Settings", comment: ""), systemImage: "lock.shield")
                .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var primaryButton: some View {
        actionButton
            .buttonStyle(SettingsPrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
    }

    private var helpLink: some View {
        let url = permissionNaming.usesAppPicker
            ? "https://support.apple.com/en-us/149699"
            : "https://go.linearmouse.app/accessibility-permission"
        return HyperLink(URL(string: url)!) {
            Text("Get more help")
        }
    }

    /// Reuse upstream translations while showing this app's product name.
    private func brandedLocalization(_ key: String) -> String {
        LinearMouse.brandedLocalization(key)
    }
}

struct AccessibilityPermissionView_Previews: PreviewProvider {
    static var previews: some View {
        AccessibilityPermissionView()
    }
}
