//
//  SettingsView.swift
//  GlisseKit
//
//  SwiftUI is used here and only here: a form of labelled controls is genuinely
//  less code in SwiftUI, and nothing on this screen is performance sensitive.
//  The gesture path never touches SwiftUI.
//
//  Kept small on purpose. Advanced tunables are behind a disclosure so the
//  default impression is "six switches", not "a control panel".
//

import AppKit
import SwiftUI

@MainActor
final class SettingsViewModel: ObservableObject {

    @Published var settings: AppSettings
    @Published private(set) var inputAccess = OptionalInputAccess.current
    @Published private(set) var pipAccess = PictureInPicture.accessScope
    @Published private(set) var loginState: LoginItemManager.State
    @Published private(set) var displays: [DisplayTarget]
    @Published private(set) var audioDeviceName: String
    @Published private(set) var volumeAvailable: Bool

    let edgeEffects: EdgeEffectController
    let playback: PlaybackController
    let haptics: HapticFeedbackService
    private let store: SettingsStore
    private let loginItems: LoginItemManager
    private let displayManager: DisplayManager
    private let volumeController: CoreAudioVolumeController
    private let onChange: () -> Void
    /// Guards against the write-back loop: applying a store change republishes.
    private var isApplyingExternalUpdate = false

    init(store: SettingsStore,
         edgeEffects: EdgeEffectController,
         playback: PlaybackController,
         haptics: HapticFeedbackService,
         loginItems: LoginItemManager,
         displayManager: DisplayManager,
         volumeController: CoreAudioVolumeController,
         onChange: @escaping () -> Void) {
        self.edgeEffects = edgeEffects
        self.playback = playback
        self.haptics = haptics
        self.store = store
        self.loginItems = loginItems
        self.displayManager = displayManager
        self.volumeController = volumeController
        self.onChange = onChange
        self.settings = store.snapshot
        self.loginState = loginItems.state
        self.displays = displayManager.allDisplays
        self.audioDeviceName = volumeController.currentDeviceName
        self.volumeAvailable = volumeController.isVolumeControlAvailable
    }

    func reload() {
        isApplyingExternalUpdate = true
        settings = store.snapshot
        inputAccess = .current
        pipAccess = PictureInPicture.accessScope
        loginState = loginItems.state
        displays = displayManager.allDisplays
        audioDeviceName = volumeController.currentDeviceName
        volumeAvailable = volumeController.isVolumeControlAvailable
        isApplyingExternalUpdate = false
    }

    /// Called by the view on every edit.
    func commit() {
        guard !isApplyingExternalUpdate else { return }
        let updated = store.update { $0 = settings }
        if updated != settings { settings = updated }
        onChange()
    }

    func resetToDefaults() {
        store.resetToDefaults()
        reload()
        onChange()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        _ = loginItems.setEnabled(enabled)
        loginState = loginItems.state
        settings.launchAtLogin = loginState.isEnabled
        commit()
        if loginState == .requiresApproval {
            loginItems.openLoginItemsSettings()
        }
    }

    func refreshDisplays() {
        displayManager.invalidateTransports()
        displayManager.scheduleRefresh(after: 0.1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.displays = self?.displayManager.allDisplays ?? []
        }
    }
}

struct SettingsView: View {

    @ObservedObject var model: SettingsViewModel

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }
            gesturesTab
                .tabItem { Label("Gestures", systemImage: "hand.draw") }
            feedbackTab
                .tabItem { Label("Feedback", systemImage: "waveform") }
            EffectsSettingsView(effects: binding(\.effects), previewTop: model.playback.previewTop,
                                previewPlayback: model.playback.preview) { assignment in
                model.edgeEffects.preview(assignment, settings: model.settings)
            }
            .tabItem { Label("Effects", systemImage: "sparkles") }
            displaysTab
                .tabItem { Label("Displays", systemImage: "display") }
            advancedTab
                .tabItem { Label("Advanced", systemImage: "slider.horizontal.3") }
        }
        .padding(.top, 8)
        .frame(width: 536, height: 446)
    }

    // MARK: General

    private var generalTab: some View {
        Form {
            Section {
                Toggle("Enable Glissé Local", isOn: binding(\.isEnabled))
                Toggle("Launch at login", isOn: Binding(
                    get: { model.loginState.isEnabled },
                    set: { model.setLaunchAtLogin($0) }))
                LabeledContent("Login item", value: model.loginState.displayName)
            }

            Section {
                HStack {
                    ForEach(TrackpadEdge.allCases, id: \.self) { edge in
                        if edge == .right { Spacer() }
                        Label(edge == .left ? "Left" : "Right", systemImage: "arrow.up.and.down")
                        Text(model.settings.assignment(for: edge).displayName).foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                playbackRow("Top edge", isOn: binding(\.topPlaybackEnabled),
                            hint: "Swipe left for previous or right for next. Tap center for PiP.",
                            preview: model.playback.previewTop)
                playbackRow("Bottom edge", isOn: binding(\.bottomPlaybackEnabled),
                            hint: "Swipe to jump 10s. Hold to speed up. Tap to play or pause.",
                            preview: model.playback.preview)
            } footer: {
                if model.settings.topPlaybackEnabled {
                    switch model.pipAccess {
                    case .none:
                        if #available(macOS 27.3, *) {
                            Text("For PiP, add this copy of Glissé Local under Privacy & Security → System & App Protection Override. Choose your video apps.")
                        } else {
                            Text("For PiP, allow this copy of Glissé Local under Privacy & Security → Accessibility.")
                        }
                    case .selectedApps:
                        Text("PiP works in apps you’ve allowed. Hover over the video to reveal hidden controls.")
                    case .allApps:
                        Text("PiP uses the front app’s video controls. Hover over the video to reveal hidden controls.")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func playbackRow(_ title: String, isOn: Binding<Bool>, hint: String,
                             preview: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle(title, isOn: isOn)
                Spacer()
                Button("Preview", action: preview)
                    .accessibilityLabel("Preview \(title.lowercased())")
                    .disabled(!isOn.wrappedValue || model.settings.effects.style == .off)
            }
            Text(hint).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    // MARK: Gestures

    private var gesturesTab: some View {
        Form {
            Section("Edges") {
                Picker("Left edge", selection: binding(\.leftEdgeAction)) {
                    ForEach(EdgeAssignment.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                Picker("Right edge", selection: binding(\.rightEdgeAction)) {
                    ForEach(EdgeAssignment.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                Toggle("Swap sides", isOn: binding(\.swapSides))
                if !model.settings.bottomQuarterOnly {
                    Text("Tap the middle of the volume edge to mute or unmute. Tap the middle of the brightness edge to switch between full and one step above black.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            Section("Behaviour") {
                Toggle("Fine control", isOn: binding(\.fineControl))
                Toggle("Only start in the bottom quarter", isOn: binding(\.bottomQuarterOnly))
                if model.inputAccess.keyboard {
                    Toggle("Pause while typing", isOn: binding(\.smartTypingDetection))
                }
                if model.inputAccess.clicks {
                    Toggle("Three-finger tap = middle click", isOn: binding(\.threeFingerMiddleClick))
                }
            }

            Section("Activation") {
                Picker("Modifier", selection: modifierBinding) {
                    Text("None").tag(ModifierSelection.none)
                    ForEach(ModifierKeyChoice.allCases, id: \.self) { key in
                        Text("Hold \(key.displayName)").tag(ModifierSelection.hold(key))
                    }
                    if model.inputAccess.keyboard {
                        ForEach(ModifierKeyChoice.allCases, id: \.self) { key in
                            Text("Toggle with \(key.displayName)").tag(ModifierSelection.toggle(key))
                        }
                    }
                }
            }

            Section("Sensitivity") {
                slider("Normal", binding(\.sensitivity), range: 0.2...4.0, step: 0.1)
                slider("Fine", binding(\.fineSensitivity), range: 0.05...2.0, step: 0.05)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Feedback

    private var feedbackTab: some View {
        Form {
            Section {
                Picker("Menu bar icon", selection: binding(\.menuBarIcon)) {
                    ForEach(MenuBarIconStyle.allCases, id: \.self) {
                        Text($0.displayName).tag($0)
                    }
                }
                Toggle("Haptic feedback", isOn: binding(\.hapticsEnabled))
                Picker("Strength", selection: binding(\.hapticStrength)) {
                    ForEach(HapticStrength.allCases, id: \.self) {
                        Text($0.displayName).tag($0)
                    }
                }
                .disabled(!model.settings.hapticsEnabled)
                Button("Test Haptics") { model.haptics.demoTick() }
                    .disabled(!model.settings.hapticsEnabled)
            } footer: {
                Text("""
                    macOS has no haptic intensity control, so Strength picks one of the \
                    trackpad's actuation patterns. Firmer taps are spaced further apart \
                    so they stay distinct instead of blurring into a buzz.
                    """)
                .font(.callout)
            }

            Section("Audio output") {
                LabeledContent("Device") {
                    Text(model.audioDeviceName).foregroundStyle(.secondary)
                }
                LabeledContent("Volume control") {
                    Text(model.volumeAvailable ? "Supported" : "Not supported by this device")
                        .foregroundStyle(model.volumeAvailable ? Color.secondary : Color.orange)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Displays

    private var displaysTab: some View {
        Form {
            Section("Brightness target") {
                Picker("Adjust", selection: brightnessTargetBinding) {
                    ForEach(BrightnessTarget.allCases, id: \.self) { Text($0.displayName).tag(TargetSelection.preference($0)) }
                    ForEach(model.displays.filter { $0.capabilities.canControlBrightness }, id: \.id) { display in
                        Text(display.name).tag(TargetSelection.pinned(display.id))
                    }
                }
                Toggle("Control external monitors over DDC/CI", isOn: binding(\.externalDDCEnabled))
            }

            Section("Detected displays") {
                if model.displays.isEmpty {
                    Text("No displays detected yet.").foregroundStyle(.secondary)
                }
                ForEach(model.displays, id: \.id) { display in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(display.name)
                            if display.isBuiltIn { pill("built-in") }
                            if display.isMain { pill("main") }
                        }
                        Text(displaySubtitle(display))
                            .font(.callout)
                            .foregroundStyle(display.capabilities.canControlBrightness ? Color.secondary : Color.orange)
                    }
                }
                Button("Re-scan displays") { model.refreshDisplays() }
            }
        }
        .formStyle(.grouped)
    }

    private func displaySubtitle(_ display: DisplayTarget) -> String {
        guard display.capabilities.canControlBrightness else {
            return "Brightness not controllable"
        }
        var text = display.capabilities.backend.displayName
        if let maximum = display.capabilities.ddcMaximum {
            text += " · native max \(maximum)"
        }
        if let strategy = display.capabilities.ddcMatchStrategy {
            text += " · matched by \(strategy)"
        }
        return text
    }

    /// Named `pill`, not `tag`: `tag` collides with SwiftUI's View.tag(_:)
    /// modifier and silently breaks Picker selection.
    private func pill(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Color.secondary.opacity(0.15), in: Capsule())
    }

    // MARK: Advanced

    private var advancedTab: some View {
        Form {
            Section("Edge detection") {
                slider("Edge width", binding(\.edgeWidth), range: 0.04...0.15, step: 0.005,
                       format: { String(format: "%.1f%%", $0 * 100) })
                slider("Vertical intent", binding(\.verticalActivationThreshold),
                       range: 0.002...0.08, step: 0.001,
                       format: { String(format: "%.3f", $0) })
                slider("Sideways tolerance", binding(\.horizontalRejectThreshold),
                       range: 0.01...0.5, step: 0.005,
                       format: { String(format: "%.3f", $0) })
            }

            if model.inputAccess.keyboard {
                Section("Timing") {
                    slider("Typing pause", binding(\.typingSuppression), range: 0...2, step: 0.05,
                           format: { String(format: "%.0f ms", $0 * 1000) })
                }
            }

            Section("Troubleshooting") {
                Picker("Touch source", selection: binding(\.touchSource)) {
                    ForEach(TouchSourcePreference.allCases.filter { $0 != .appKitTouches || model.inputAccess.keyboard }, id: \.self) {
                        Text($0.displayName).tag($0)
                    }
                }
                Toggle("Invert vertical direction", isOn: binding(\.invertVerticalAxis))
                Toggle("Diagnostic logging", isOn: binding(\.diagnosticLogging))
                Button("Reset all settings…", role: .destructive) {
                    model.resetToDefaults()
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Helpers

    private func binding<Value: Equatable>(
        _ keyPath: WritableKeyPath<AppSettings, Value>
    ) -> Binding<Value> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { newValue in
                guard model.settings[keyPath: keyPath] != newValue else { return }
                model.settings[keyPath: keyPath] = newValue
                model.commit()
            })
    }

    private func slider(_ title: String,
                        _ value: Binding<Double>,
                        range: ClosedRange<Double>,
                        step: Double,
                        format: ((Double) -> String)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(format?(value.wrappedValue) ?? String(format: "%.2f", value.wrappedValue))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
        }
    }

    // Pickers cannot bind to an enum with payloads directly, so these small
    // adapters exist purely for SwiftUI's benefit.
    private enum ModifierSelection: Hashable {
        case none
        case hold(ModifierKeyChoice)
        case toggle(ModifierKeyChoice)
    }

    private var modifierBinding: Binding<ModifierSelection> {
        Binding(
            get: {
                switch model.settings.modifierMode {
                case .none: return .none
                case .hold(let key): return .hold(key)
                case .toggle(let key): return model.inputAccess.keyboard ? .toggle(key) : .none
                }
            },
            set: { selection in
                let mode: ModifierMode
                switch selection {
                case .none: mode = .none
                case .hold(let key): mode = .hold(key)
                case .toggle(let key): mode = .toggle(key)
                }
                guard model.settings.modifierMode != mode else { return }
                model.settings.modifierMode = mode
                model.commit()
            })
    }

    private enum TargetSelection: Hashable {
        case preference(BrightnessTarget)
        case pinned(CGDirectDisplayID)
    }

    private var brightnessTargetBinding: Binding<TargetSelection> {
        Binding(
            get: {
                if let pinned = model.settings.pinnedDisplayID {
                    return .pinned(CGDirectDisplayID(pinned))
                }
                return .preference(model.settings.brightnessTarget)
            },
            set: { selection in
                switch selection {
                case .preference(let target):
                    model.settings.pinnedDisplayID = nil
                    model.settings.brightnessTarget = target
                case .pinned(let id):
                    model.settings.pinnedDisplayID = UInt32(id)
                }
                model.commit()
            })
    }
}

// MARK: - Window

@MainActor
final class SettingsWindowController {

    private var window: NSWindow?
    private let model: SettingsViewModel

    init(settingsStore: SettingsStore,
         edgeEffects: EdgeEffectController,
         playback: PlaybackController,
         haptics: HapticFeedbackService,
         loginItems: LoginItemManager,
         displayManager: DisplayManager,
         volumeController: CoreAudioVolumeController,
         onChange: @escaping () -> Void) {
        self.model = SettingsViewModel(store: settingsStore,
                                       edgeEffects: edgeEffects,
                                       playback: playback,
                                       haptics: haptics,
                                       loginItems: loginItems,
                                       displayManager: displayManager,
                                       volumeController: volumeController,
                                       onChange: onChange)
    }

    func show() {
        model.reload()

        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(model: model))
            let created = NSWindow(contentViewController: hosting)
            created.title = "\(Branding.displayName) Settings"
            created.styleMask = [.titled, .closable, .miniaturizable]
            created.isReleasedWhenClosed = false
            created.center()
            window = created
        }

        // An accessory app has to activate explicitly or the window opens behind.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func reload() {
        model.reload()
    }
}
