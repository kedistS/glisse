import AppKit
import ApplicationServices

/// The subset of a player control used for discovery. Tests supply an
/// in-memory tree so that they never require access to another app.
package protocol PlayerControl {
    var role: String { get }
    var labels: [String] { get }
    var children: [Self] { get }
    var enabled: Bool { get }
    var selected: Bool { get }
    var hidden: Bool { get }
    var actions: [String] { get }
}

package enum PictureInPicture {
    package enum Result: Sendable {
        case opened, toolbarPressed, unavailable, needsAccess, needsTargetAccess, alreadyOpen

        var accepted: Bool { self == .opened || self == .toolbarPressed }

        var notice: String? {
            switch self {
            case .opened, .toolbarPressed: return nil
            case .unavailable: return "No PiP control found"
            case .needsAccess: return "Check Glissé access in Settings"
            case .needsTargetAccess: return "Allow Glissé for this app"
            case .alreadyOpen: return "PiP already active"
            }
        }
    }

    // Exact names after normalizing capitalization, separators and common
    // keyboard hints. Avoid matching settings, close buttons or pop-out chats.
    private static func key(_ raw: String) -> String {
        var label = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = label.lastIndex(of: "("), label.last == ")" {
            let hint = label[label.index(after: i)..<label.index(before: label.endIndex)]
            if hint.count == 1 || hint.contains(where: { "⌃⌘⌥⇧".contains($0) }) {
                label = String(label[..<i])
            }
        }
        return label.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static let enter: Set<String> = [
        "pictureinpicture", "pictureinpicturemode", "enterpictureinpicture", "enterpictureinpicturemode",
        "openpictureinpicture", "openinpictureinpicture", "playinpictureinpicture", "movetopictureinpicture",
        "startpictureinpicture", "togglepictureinpicture", "showpictureinpicture", "pictureinpicturebutton",
        "pip", "enterpip", "startpip", "togglepip", "pipbutton",
        "videopopout", "popoutvideo", "popoutthisvideo", "popoutthevideo", "videopopoutbutton",
        "openvideopopout", "popoutplayer", "floatvideo", "floatingvideo", "openfloatingplayer",
        "playpictureinpicture", "openvideoinpictureinpicture", "watchinpictureinpicture",
        "launchpictureinpicture", "switchtopictureinpicture", "enterpictureinpicturepip",
        "togglepictureinpicturemode", "pictureinpicturepip", "popvideoout"
    ]
    private static let exit: Set<String> = [
        "exitpictureinpicture", "exitpictureinpicturemode", "closepictureinpicture", "stoppictureinpicture",
        "exitpip", "closepip", "closevideopopout", "playinginvideopopout", "stopfloatingvideo"
    ]
    private static let menus: Set<String> = [
        "pagemenu", "mediacontrols", "globalmediacontrols", "showmediacontrols", "playbackcontrols",
        "videomenu", "morevideocontrols", "moreplaybackoptions", "controlyourmusicvideosandmore"
    ]

    private static func isSetting(_ names: [String]) -> Bool {
        names.contains { $0.contains("settings") || $0.contains("preferences") ||
            $0.contains("automatic") || $0.hasPrefix("enable") || $0.hasPrefix("disable") }
    }

    package static func isEnterControl(_ raw: String) -> Bool { enter.contains(key(raw)) }

    package struct Target<Node: PlayerControl> {
        package let node: Node
        package let action: String
    }

    /// Search only native containers and player controls. Do not walk a
    /// document, tab list or web page to look for things to press.
    package struct Search<Node: PlayerControl> {
        package private(set) var target: Target<Node>?
        package private(set) var menu: Target<Node>?
        package private(set) var active = false
        private(set) var popover: Node?
        private var remaining = 280
        private let deadline: TimeInterval

        package init(deadline: TimeInterval = .infinity) {
            self.deadline = deadline
        }

        private var finished: Bool {
            remaining <= 0 || Task.isCancelled || active || target != nil || MonotonicClock.now() >= deadline
        }

        /// A toolbar button can enter PiP differently from a video action or
        /// a page menu. Look only in native toolbars, even when the window
        /// exposes the toolbar through an unnamed group instead of AXToolbar.
        package mutating func inspectToolbar(_ node: Node, depth: Int = 0, inToolbar: Bool = false) {
            guard depth < 6, !finished else { return }
            remaining -= 1
            let role = node.role
            switch role {
            case "AXWindow", "AXGroup", "AXSplitGroup", "AXToolbar":
                guard !node.hidden else { return }
                for child in node.children {
                    if finished { break }
                    inspectToolbar(child, depth: depth + 1, inToolbar: inToolbar || role == "AXToolbar")
                }
            case "AXButton", "AXToggleButton":
                guard inToolbar, !node.hidden else { return }
                let names = node.labels.map(key)
                guard !isSetting(names) else { return }
                if names.contains(where: exit.contains) { active = true; return }
                // Exact names only. A similarly named bookmark, page menu,
                // preference or generic video pop-out is not the PiP button.
                guard names.contains("pictureinpicture") || names.contains("pip") else { return }
                if node.selected { active = true; return }
                if node.enabled { target = Target(node: node, action: kAXPressAction) }
            default:
                return
            }
        }

        package mutating func inspect(_ node: Node, depth: Int = 0, inPlayer: Bool = false) {
            guard depth < 14, !finished else { return }
            remaining -= 1
            let role = node.role
            let video = ["AXVideo", "AXMedia", "AXMediaPlayer"].contains(role) ||
                (depth == 0 && inPlayer && role == "AXGroup")
            let media = inPlayer || video
            if video {
                let actions = node.actions
                let names = actions.map { key($0.hasPrefix("AX") ? String($0.dropFirst(2)) : $0) }
                if names.contains(where: exit.contains) { active = true; return }
                if let i = names.firstIndex(where: enter.contains), node.enabled {
                    target = Target(node: node, action: actions[i])
                    return
                }
                if menu == nil && actions.contains(kAXShowMenuAction) {
                    menu = Target(node: node, action: kAXShowMenuAction)
                }
            }
            switch role {
            case "AXMenuBarItem":
                let allowed = ["view", "video", "playback", "control", "controls", "player", "window", "page", "media"]
                guard node.labels.contains(where: { allowed.contains(key($0)) }) else { return }
            case "AXPopover", "AXMenu":
                if depth == 0 || role == "AXPopover" { popover = node }
            case "AXMenuItem", "AXButton", "AXMenuButton", "AXPopUpButton", "AXToggleButton":
                guard !node.hidden else { return }
                let labels = node.labels
                let names = labels.map(key)
                if names.contains(where: exit.contains) { active = true; return }
                // A settings entry can reuse the player's icon/identifier.
                if isSetting(names) { return }
                if names.contains(where: enter.contains) || (media && names.contains("popout")) {
                    if node.selected { active = true }
                    else if node.enabled { target = Target(node: node, action: kAXPressAction) }
                    return
                }
                let pageMenu = names.contains("pagemenu") ||
                    labels.contains(where: { $0.lowercased().hasPrefix("page menu,") })
                if role != "AXMenuItem", pageMenu || (menu == nil && names.contains(where: menus.contains)) {
                    if node.enabled { menu = Target(node: node, action: kAXPressAction) }
                }
            case "AXVideo", "AXMedia", "AXMediaPlayer": break
            case "AXToolbar":
                guard !node.hidden else { return }
            case "AXWindow", "AXMenuBar", "AXGroup", "AXSplitGroup", "AXScrollArea",
                 "AXLayoutArea", "AXDrawer", "AXPanel": break
            default: return
            }
            for child in node.children {
                if finished { break }
                inspect(child, depth: depth + 1, inPlayer: media)
            }
        }
    }

    /// AX calls run off the main thread. Never request or expand a grant.
    private struct Control: PlayerControl {
        let element: AXUIElement

        func value(_ key: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
            return result
        }

        func related(_ key: String) -> Control? {
            guard let item = value(key), CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
            return Control(element: item as! AXUIElement)
        }

        func elements(_ key: String) -> [Control] {
            (value(key) as? [AXUIElement] ?? []).map(Control.init)
        }

        var role: String { value(kAXRoleAttribute) as? String ?? "" }
        var children: [Control] { elements(kAXChildrenAttribute) }
        var labels: [String] {
            let keys = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXIdentifierAttribute]
            var attributes: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &attributes) == .success,
                  let values = attributes as? [Any] else {
                // Some controls only implement individual attribute reads.
                return keys.compactMap { value($0) as? String }.filter { !$0.isEmpty && $0.count < 120 }
            }
            return values.compactMap { $0 as? String }.filter { !$0.isEmpty && $0.count < 120 }
        }
        var hidden: Bool { value(kAXHiddenAttribute) as? Bool == true }
        var enabled: Bool { value(kAXEnabledAttribute) as? Bool == true }
        var selected: Bool {
            value(kAXSelectedAttribute) as? Bool == true ||
                !(value(kAXMenuItemMarkCharAttribute) as? String ?? "").isEmpty
        }
        var actions: [String] {
            var names: CFArray?
            guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
            return names as? [String] ?? []
        }

        // Look up only the nearest video parent of the focused/hovered
        // control. This avoids searching an entire web area or reading text.
        func videoParent() -> Control? {
            var current: Control? = self
            for _ in 0..<8 {
                guard let node = current else { break }
                switch node.role {
                case "AXVideo", "AXMedia", "AXMediaPlayer": return node
                case "AXWebArea", "AXWindow", "AXApplication", "AXDocument": return nil
                case "AXGroup":
                    if let role = node.value(kAXRoleDescriptionAttribute) as? String,
                       ["video", "video player", "video controls"].contains(role.lowercased()) { return node }
                default: break
                }
                current = node.related(kAXParentAttribute)
            }
            return nil
        }
    }

    private static func front(_ pid: pid_t) async -> Bool {
        guard !Task.isCancelled else { return false }
        return await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
    }

    private static func perform(_ target: Target<Control>, pid: pid_t) async -> Bool {
        let control = target.node
        var owner: pid_t = 0
        guard AXUIElementGetPid(control.element, &owner) == .success, owner == pid,
              control.enabled, await front(pid), !Task.isCancelled else { return false }
        return AXUIElementPerformAction(control.element, target.action as CFString) == .success
    }

    package enum Access: String {
        case none, selectedApps, allApps
    }

    // AXIsProcessTrusted alone can mean permission for just one app.
    // Never request a prompt or reuse an earlier gesture's authorization.
    static var accessScope: Access {
        #if compiler(>=6.4)
        if #available(macOS 27.3, *) {
            if trusted(for: kAXTrustedCheckTargetAllApplications) { return .allApps }
            return AXIsProcessTrusted() ? .selectedApps : .none
        }
        #endif
        return AXIsProcessTrusted() ? .allApps : .none
    }

    #if compiler(>=6.4)
    @available(macOS 27.3, *)
    private static func trusted(for target: CFString) -> Bool {
        let options = [kAXTrustedCheckOptionTargetBundleIdentifier as String: target]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
    #endif

    package static func accessIssue(for bundleID: String?, scope: @autoclosure () -> Access,
                                    allows: (String) -> Bool) -> Result? {
        if let id = bundleID, !id.isEmpty, allows(id) { return nil }
        switch scope() {
        case .allApps: return nil
        case .selectedApps: return .needsTargetAccess
        case .none: return .needsAccess
        }
    }

    static func open(pid: pid_t?, bundleID: String?) async -> Result {
        guard let pid, pid > 0, pid != getpid(), await front(pid) else { return .unavailable }
        let issue = accessIssue(for: bundleID, scope: accessScope) { id in
            #if compiler(>=6.4)
            if #available(macOS 27.3, *) { return trusted(for: id as CFString) }
            #endif
            return false
        }
        if let issue { return issue }
        let app = Control(element: AXUIElementCreateApplication(pid))
        AXUIElementSetMessagingTimeout(app.element, 0.16)
        let window = app.related(kAXFocusedWindowAttribute) ?? app.related(kAXMainWindowAttribute)
        let toolbar = window?.related("AXToolbar")
        if let root = toolbar ?? window {
            var preferred = Search<Control>(deadline: MonotonicClock.now() + 0.32)
            preferred.inspectToolbar(root, inToolbar: toolbar != nil)
            if preferred.active { return .alreadyOpen }
            if let target = preferred.target {
                // Once pressed, never try a second route on this gesture,
                // even if the extension responds asynchronously.
                return await perform(target, pid: pid) ? .toolbarPressed : .unavailable
            }
        }
        guard await front(pid) else { return .unavailable }
        let now = MonotonicClock.now()
        var controls = Search<Control>(deadline: now + 0.55)
        if let point = CGEvent(source: nil)?.location {
            var item: AXUIElement?
            if AXUIElementCopyElementAtPosition(app.element, Float(point.x), Float(point.y), &item) == .success,
               let item, let media = Control(element: item).videoParent() {
                controls.inspect(media, inPlayer: true)
            }
        }
        if let media = app.related(kAXFocusedUIElementAttribute)?.videoParent() {
            controls.inspect(media, inPlayer: true)
        }
        // Floating player buttons can be siblings of the main window.
        for panel in app.elements(kAXWindowsAttribute).prefix(10) {
            guard !Task.isCancelled, MonotonicClock.now() < now + 0.24 else { break }
            if panel.value(kAXSubroleAttribute) as? String == "AXFloatingWindow",
               panel.value(kAXMinimizedAttribute) as? Bool != true { controls.inspect(panel) }
        }
        if let window {
            if let toolbar { controls.inspect(toolbar) }
            controls.inspect(window)
        }
        if controls.active { return .alreadyOpen }
        if let target = controls.target {
            return await perform(target, pid: pid) ? .opened : .unavailable
        }

        // Give the menu bar its own budget so large toolbars don't starve it.
        var bar = Search<Control>(deadline: now + 0.95)
        if let root = app.related(kAXMenuBarAttribute) { bar.inspect(root) }
        if bar.active { return .alreadyOpen }
        if let target = bar.target {
            return await perform(target, pid: pid) ? .opened : .unavailable
        }

        guard let button = controls.menu, controls.popover == nil,
              MonotonicClock.now() < now + 1.1, await perform(button, pid: pid) else { return .unavailable }
        var opened: Control?
        var alreadyActive = false
        let deadline = MonotonicClock.now() + 0.65
        for _ in 0..<4 {
            try? await Task.sleep(nanoseconds: 65_000_000)
            guard await front(pid), MonotonicClock.now() < deadline else { break }
            var menu = Search<Control>(deadline: deadline)
            menu.inspect(button.node)
            for child in app.children where ["AXPopover", "AXMenu"].contains(child.role) {
                menu.inspect(child)
            }
            if let window { menu.inspect(window) }
            if let popup = menu.popover { opened = popup }
            if let target = menu.target {
                if await perform(target, pid: pid) { return .opened }
                break
            }
            if menu.active { alreadyActive = true; break }
        }
        if let opened, await front(pid) {
            AXUIElementPerformAction(opened.element, kAXCancelAction as CFString)
        } else if button.action == kAXPressAction, button.node.value(kAXExpandedAttribute) as? Bool == true {
            _ = await perform(button, pid: pid)
        }
        return alreadyActive ? .alreadyOpen : .unavailable
    }
}
