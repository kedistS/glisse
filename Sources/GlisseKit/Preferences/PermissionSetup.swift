import AppKit
import SwiftUI

/// Read the actual capabilities when the guide opens and when the user
/// returns from System Settings. A status is never treated as authorization.
struct PermissionStatus {
    let pip: PictureInPicture.Access
    let input: OptionalInputAccess
    let login: LoginItemManager.State

    @MainActor
    static func current(_ loginItems: LoginItemManager) -> Self {
        Self(pip: PictureInPicture.accessScope, input: .current, login: loginItems.state)
    }

    var pipLabel: String? {
        switch pip {
        case .none: return nil
        case .selectedApps: return "Selected apps"
        case .allApps: return "All apps"
        }
    }

    static var controlPane: String {
        if #available(macOS 27.3, *) { return "System & App Protection Override" }
        return "Accessibility"
    }

    var pipHelp: String {
        if #available(macOS 27.3, *) {
            switch pip {
            case .none:
                return "Open \(Self.controlPane). Click + to add Glissé Local. Click Choose Apps and select At Any Time for each video app you trust."
            case .selectedApps:
                return "In \(Self.controlPane), click ⓘ next to Glissé Local. For each trusted video app, choose At Any Time to avoid repeat requests."
            case .allApps:
                return "Glissé can control all apps. To limit access to video apps, remove Glissé Local in \(Self.controlPane), add it again and select Choose Apps."
            }
        }
        return pip == .none
            ? "Open Accessibility, click + and allow Glissé Local to control apps. This gives broad control of your Mac."
            : "Accessibility is enabled. Tap the top center to use the front app’s Picture in Picture control."
    }
}

@MainActor
final class PermissionSetupModel: ObservableObject {
    @Published private(set) var status: PermissionStatus
    private let loginItems: LoginItemManager
    private let enableLogin: () -> Void

    init(loginItems: LoginItemManager, enableLogin: @escaping () -> Void) {
        self.loginItems = loginItems
        self.enableLogin = enableLogin
        status = .current(loginItems)
    }

    func refresh() {
        status = .current(loginItems)
    }

    func manageLogin() {
        if status.login == .disabled && loginItems.state == .disabled { enableLogin() }
        else { loginItems.openLoginItemsSettings() }
        refresh()
    }
}

@MainActor
final class PermissionSetupController {
    private var window: NSWindow?
    private let model: PermissionSetupModel

    init(loginItems: LoginItemManager, enableLogin: @escaping () -> Void) {
        model = PermissionSetupModel(loginItems: loginItems, enableLogin: enableLogin)
    }

    func refreshIfVisible() {
        if window?.isVisible == true { model.refresh() }
    }

    func show() {
        if window == nil {
            let content = PermissionSetupView(model: model) { [weak self] in self?.window?.close() }
            let created = NSWindow(contentViewController: NSHostingController(rootView: content))
            created.styleMask = [.titled, .closable, .miniaturizable]
            created.title = "\(Branding.displayName) Permissions"
            created.isReleasedWhenClosed = false
            created.center()
            window = created
        } else {
            model.refresh()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct PermissionSetupView: View {
    @ObservedObject var model: PermissionSetupModel
    let close: () -> Void
    private var status: PermissionStatus { model.status }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Choose what Glissé can do").font(.title2.bold())
                    Text("Volume, brightness, haptics and playback work without setup.")
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                row("Picture in Picture", icon: "pip.enter", color: .purple,
                    granted: status.pipLabel, detail: status.pipHelp,
                    button: status.pip == .none ? "Set Up…" : "Review…") {
                    openPrivacy()
                }
                Divider()
                row("Typing pause and modifier keys", icon: "keyboard", color: .blue,
                    granted: status.input.keyboard ? "Allowed" : nil,
                    detail: status.input.keyboard
                        ? "Enable these in Settings → Gestures. Glissé uses key timing and modifier state without saving typed text."
                        : "In Input Monitoring, click + and enable Glissé Local. This allows keyboard monitoring. Glissé uses timing and modifier keys without saving typed text.",
                    button: status.input.keyboard ? "Review…" : "Set Up…") {
                    openPrivacy(input: true)
                }
                Divider()
                row("Three-finger middle click", icon: "hand.tap", color: .orange,
                    granted: status.input.clicks ? "Allowed" : nil,
                    detail: status.input.clicks
                        ? "Glissé can send a mouse click. Enable this gesture in Settings → Gestures."
                        : "Add Glissé Local in \(PermissionStatus.controlPane) to allow mouse clicks. This can give control of your entire Mac. Skip it for PiP alone.",
                    button: status.input.clicks ? "Review…" : "Set Up…") {
                    openPrivacy()
                }
                Divider()
                row("Launch at login", icon: "power", color: .pink,
                    granted: status.login.isEnabled ? "Enabled" : nil,
                    detail: status.login == .requiresApproval
                        ? "Approve Glissé Local in General → Login Items."
                        : "Start Glissé automatically when you sign in to your Mac.",
                    button: status.login == .disabled ? "Enable" : "Login Items…") {
                    model.manageLogin()
                }
            }
            .padding(.horizontal, 15)
            .background(.background, in: RoundedRectangle(cornerRadius: 14))

            Text("All access is optional. Glissé never asks for your password. macOS may ask you to confirm changes. Reopen this guide from the Glissé menu → Permissions.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Show App in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
                .help("Locate this copy of Glissé Local to add it in System Settings")
                Button("Refresh", action: model.refresh)
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 592)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ title: String, icon: String, color: Color, granted: String?,
                     detail: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 32, height: 32)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title).fontWeight(.semibold)
                    if let granted {
                        Label(granted, systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(.green)
                    }
                }
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(button, action: action)
                .accessibilityLabel("\(button) \(title)")
        }
        .padding(.vertical, 12)
    }

    // Navigate only on a button press. The user adds the app and selects
    // individual targets in macOS. No AppleScript or automatic requests.
    static func privacyURL(input: Bool) -> URL? {
        let panel = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        let destination: String
        if input { destination = panel + "?Privacy_ListenEvent" }
        else if #available(macOS 27.3, *) { destination = panel }
        else { destination = panel + "?Privacy_Accessibility" }
        return URL(string: destination)
    }

    private func openPrivacy(input: Bool = false) {
        if let url = Self.privacyURL(input: input), NSWorkspace.shared.open(url) { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }
}
