//
//  AppCoordinator.swift
//  GlisseKit
//
//  Owns every service and defines startup, shutdown and recovery order.
//
//  Startup (spec §60) is deliberately cheap: nothing here blocks on hardware.
//  Display capability probing (which can take ~100 ms per external monitor
//  because of DDC) is kicked onto a utility queue, so the status item appears
//  immediately.
//

import AppKit
import Foundation

@MainActor
public final class AppCoordinator: MenuActionHandling {

    // MARK: Services

    private let settingsStore: SettingsStore
    private let loginItems = LoginItemManager()

    private let trackpadManager = TrackpadManager()
    private let engine = EdgeGestureEngine()
    private let tapRecognizer = ThreeFingerTapRecognizer()
    private let typingSuppression = TypingSuppressionService()
    private let modifierMonitor = ModifierMonitor()
    private let keyboardMonitor = KeyboardMonitor()

    private let volumeController = CoreAudioVolumeController()
    private let audioObserver = AudioDeviceObserver()

    private let builtInBrightness = DisplayServicesBrightnessBackend()
    private let ddcBrightness = DDCBrightnessBackend()
    private let displayManager: DisplayManager
    private let brightnessController: BrightnessController

    private let edgeEffects = EdgeEffectController()
    private let playback: PlaybackController
    private let haptics: HapticFeedbackService
    private let cursor = CursorController()
    private let middleClick = MiddleClickSynthesizer()

    private let gestureCoordinator: GestureCoordinator
    private let lifecycle = AppLifecycleObserver()

    private var terminationGuard: TerminationGuard?
    private var statusItem: StatusItemController?
    private var aboutWindowController: AboutWindowController?
    private var settingsWindowController: SettingsWindowController?
    private var permissionSetup: PermissionSetupController?
    private var diagnosticsWindowController: DiagnosticsWindowController?

    private var trackpadProblem: String?

    public init(settingsStore: SettingsStore = SettingsStore()) {
        self.settingsStore = settingsStore
        self.displayManager = DisplayManager(builtInBackend: builtInBrightness,
                                            ddcBackend: ddcBrightness)
        self.brightnessController = BrightnessController(builtInBackend: builtInBrightness,
                                                         ddcBackend: ddcBrightness)
        self.haptics = HapticFeedbackService(strength: settingsStore.snapshot.hapticStrength)
        self.playback = PlaybackController(settings: settingsStore) { [weak haptics] in
            haptics?.playbackTick()
        }
        self.gestureCoordinator = GestureCoordinator(
            settings: settingsStore,
            engine: engine,
            tapRecognizer: tapRecognizer,
            volumeController: volumeController,
            brightnessController: brightnessController,
            displayManager: displayManager,
            typingSuppression: typingSuppression,
            modifierMonitor: modifierMonitor,
            haptics: haptics,
            cursor: cursor,
            middleClick: middleClick,
            onPlayback: { [weak playback] action, count in
                playback?.perform(action, jumpCount: count)
            },
            onAdjustment: { [weak edgeEffects, settingsStore] edge, assignment, level, display in
                let current = settingsStore.snapshot
                guard current.isEnabled else { return }
                edgeEffects?.show(edge: edge, assignment: assignment, level: level,
                                  display: display, effects: current.effects)
            })
    }

    // MARK: - Startup

    public func start() {
        let settings = settingsStore.snapshot
        Log.diagnosticsEnabled = settings.diagnosticLogging
        Log.app.info("\(Branding.displayName, privacy: .public) starting (macOS \(ProcessInfo.processInfo.operatingSystemVersionString, privacy: .public))")

        // 0. Signal safety before anything can alter system state: a SIGTERM
        //    while the pointer is frozen must still release it.
        let guardian = TerminationGuard { [weak self] in
            self?.shutDown()
        }
        guardian.install()
        terminationGuard = guardian

        // 1. Menu bar first: the app must look alive instantly.
        let controller = StatusItemController(handler: self) { [weak self] in
            self?.currentMenuState() ?? MenuState.placeholder
        }
        controller.install()
        statusItem = controller

        // 2. Settings propagation.
        gestureCoordinator.applySettings(settings)

        // 3. Lifecycle observers before any hardware is touched, so a wake during
        //    startup is not missed.
        lifecycle.onEvent = { [weak self] event in
            self?.handleLifecycle(event)
        }
        lifecycle.start()

        // 4. Audio.
        audioObserver.onOutputDeviceChanged = { [weak self] in
            guard let self else { return }
            self.volumeController.invalidateDeviceCache()
            Task { @MainActor in self.statusItem?.refresh() }
        }
        audioObserver.start()

        // 5. Displays. The first refresh probes DDC, so keep it off the main
        //    thread; the menu just shows nothing controllable for a moment.
        displayManager.externalDDCEnabled = settings.externalDDCEnabled
        displayManager.onDisplaysChanged = { [weak self] in
            Task { @MainActor in self?.statusItem?.refresh() }
        }
        DispatchQueue.global(qos: .utility).async { [displayManager] in
            displayManager.start()
        }

        // 6. Trackpad.
        trackpadManager.frameHandler = { [gestureCoordinator] frame in
            gestureCoordinator.handle(frame: frame)
        }
        trackpadManager.onSourceChanged = { [weak self] kind in
            Task { @MainActor in
                self?.trackpadProblem = nil
                // A different source may use a different coordinate convention.
                self?.gestureCoordinator.axisVerifier.invalidate()
                self?.prepareHaptics()
                self?.gestureCoordinator.resetState(reason: "touch source changed to \(kind.rawValue)")
                self?.statusItem?.refresh()
            }
        }
        trackpadManager.onUnavailable = { [weak self] error in
            Task { @MainActor in
                self?.trackpadProblem = error.localizedDescription
                self?.statusItem?.refresh()
                Log.trackpad.error("no touch source: \(error.localizedDescription, privacy: .public)")
            }
        }
        trackpadManager.setPreference(settings.touchSource)

        if settings.isEnabled {
            trackpadManager.start()
        }

        // 6b. Haptics: MTActuator is addressed by multitouch device id, so it can
        //     only be opened once devices are enumerated.
        prepareHaptics()

        // 7. Keyboard: only when it can do something useful.
        startKeyboardMonitorIfNeeded()

        modifierMonitor.onToggleStateChanged = { [weak self] _ in
            Task { @MainActor in self?.statusItem?.refresh() }
        }
        modifierMonitor.setMode(settings.modifierMode)

        statusItem?.refresh()
        let scope = PictureInPicture.accessScope
        if settings.topPlaybackEnabled {
            Log.app.info("PiP access at launch: \(scope.rawValue, privacy: .public)")
        }
        if settingsStore.claimPermissionSetup(isBundled: Bundle.main.bundleURL.pathExtension == "app",
                                              alreadyAuthorized: scope != .none || OptionalInputAccess.current != .init()) {
            openPermissions()
        }
        Log.app.info("\(Branding.displayName, privacy: .public) ready")
    }

    // MARK: - Shutdown

    private var hasShutDown = false

    public func shutDown() {
        guard !hasShutDown else { return }
        hasShutDown = true
        terminationGuard?.markCleanupComplete()
        Log.app.info("\(Branding.displayName, privacy: .public) shutting down")

        // Order matters: stop producing input, then release anything that alters
        // system state, then tear down observers.
        trackpadManager.stop()
        keyboardMonitor.stop()
        audioObserver.stop()

        edgeEffects.hide()
        playback.cancel()
        gestureCoordinator.cancelActiveGesture(reason: "app quitting")
        // Cursor release is idempotent and must not depend on the async above.
        cursor.forceRelease(reason: "app quitting")

        brightnessController.flushPendingWrites()
        ddcBrightness.invalidate()
        haptics.invalidateBackend()

        statusItem?.remove()
        statusItem = nil
    }

    // MARK: - Settings plumbing

    private func mutate(_ change: (inout AppSettings) -> Void) {
        settingsStore.update(change)
        settingsDidChange()
    }

    private func settingsDidChange() {
        let settings = settingsStore.snapshot
        if !settings.isEnabled || settings.effects.style == .off { edgeEffects.hide() }
        playback.settingsDidChange(settings)
        gestureCoordinator.applySettings(settings)
        trackpadManager.setPreference(settings.touchSource)

        if settings.isEnabled {
            if !trackpadManager.isRunning { trackpadManager.start() }
        } else {
            trackpadManager.stop()
            gestureCoordinator.cancelActiveGesture(reason: "disabled")
        }

        startKeyboardMonitorIfNeeded()
        displayManager.externalDDCEnabled = settings.externalDDCEnabled
        statusItem?.refresh()
        settingsWindowController?.reload()
    }

    private func startKeyboardMonitorIfNeeded() {
        let settings = settingsStore.snapshot
        let needsTap = settings.smartTypingDetection || modifierMonitor.requiresKeyboardTap

        guard settings.isEnabled, needsTap, OptionalInputAccess.current.keyboard else {
            if keyboardMonitor.isRunning { keyboardMonitor.stop() }
            return
        }
        guard !keyboardMonitor.isRunning else { return }

        keyboardMonitor.onKeyDown = { [typingSuppression] timestamp in
            typingSuppression.noteKeyDown(at: timestamp)
        }
        keyboardMonitor.onFlagsChanged = { [modifierMonitor] flags in
            modifierMonitor.handleFlagsChanged(flags)
        }
        keyboardMonitor.onTapInvalidated = { [weak self] in
            Task { @MainActor in
                self?.statusItem?.refresh()
                self?.settingsWindowController?.reload()
            }
        }

        do {
            try keyboardMonitor.start()
        } catch {
            Log.input.warning("keyboard monitor unavailable: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func prepareHaptics() {
        let deviceID = trackpadManager.actuatorDeviceID
        guard deviceID != 0 else {
            haptics.invalidateBackend()
            return
        }
        haptics.prepare(deviceID: deviceID)
    }

    // MARK: - Lifecycle recovery

    private func handleLifecycle(_ event: AppLifecycleObserver.Event) {
        switch event {
        case .willSleep, .screensDidSleep, .screenLocked, .sessionResignedActive:
            // Never leave the cursor detached across a sleep or a lock.
            edgeEffects.hide()
            playback.cancel()
            gestureCoordinator.cancelActiveGesture(reason: "system going inactive")
            cursor.forceRelease(reason: "system going inactive")
            haptics.invalidateBackend()

        case .didWake, .screensDidWake, .screenUnlocked, .sessionBecameActive:
            recoverAfterWake()

        case .displayConfigurationChanged:
            edgeEffects.hide()
            playback.cancel()
            displayManager.invalidateTransports()
            brightnessController.invalidateCaches()
            displayManager.scheduleRefresh()

        case .appDidResignActive:
            // The app losing focus must not leave a gesture running.
            gestureCoordinator.cancelActiveGesture(reason: "app resigned active")

        case .appDidBecomeActive:
            permissionSetup?.refreshIfVisible()
            startKeyboardMonitorIfNeeded()
            settingsWindowController?.reload()
        }
    }

    /// Everything that can go stale across sleep, rebuilt in dependency order.
    private func recoverAfterWake() {
        Log.lifecycle.info("recovering after wake")

        // 1. No gesture may survive a discontinuity.
        gestureCoordinator.resetState(reason: "wake")
        cursor.forceRelease(reason: "wake")

        // 2. Audio: the default device may have changed while asleep.
        volumeController.invalidateDeviceCache()

        // 2b. Reopen the haptic actuator after wake.
        haptics.invalidateBackend()

        // 3. Displays: DDC endpoints are stale even when they look valid.
        displayManager.invalidateTransports()
        brightnessController.invalidateCaches()
        displayManager.scheduleRefresh(after: 1.5)

        // 4. Trackpad: MultitouchSupport device refs are the classic casualty.
        //    Give the HID stack a moment to come back before re-registering.
        if settingsStore.snapshot.isEnabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self, self.settingsStore.snapshot.isEnabled else { return }
                self.trackpadManager.restart(reason: "wake")
                self.prepareHaptics()
                self.statusItem?.refresh()
            }
        }

        // 5. Event taps sometimes come back disabled.
        if keyboardMonitor.isRunning {
            keyboardMonitor.restart()
        } else {
            startKeyboardMonitorIfNeeded()
        }
    }

    // MARK: - Menu state

    private func currentMenuState() -> MenuState {
        let settings = settingsStore.snapshot
        let devices = trackpadManager.devices

        var problem: String? = trackpadProblem
        if problem == nil, settings.isEnabled, devices.isEmpty {
            problem = "No trackpad detected"
        }
        if problem == nil, !volumeController.isVolumeControlAvailable,
           settings.assignment(for: .left) == .volume || settings.assignment(for: .right) == .volume {
            problem = "\(volumeController.currentDeviceName) has no volume control"
        }
        if problem == nil, case .requiresApproval = loginItems.state {
            problem = "Approve \(Branding.displayName) in Login Items"
        }

        return MenuState(
            settings: settings,
            isActive: settings.isEnabled && !modifierMonitor.isToggledOff && !devices.isEmpty,
            isToggledOff: modifierMonitor.isToggledOff,
            touchSourceName: trackpadManager.activeSourceName,
            trackpadCount: devices.count,
            inputAccess: .current,
            launchAtLoginState: loginItems.state,
            audioDeviceName: volumeController.currentDeviceName,
            volumeControlAvailable: volumeController.isVolumeControlAvailable,
            controllableDisplays: displayManager.controllableDisplays,
            problem: problem)
    }

    // MARK: - MenuActionHandling

    public func toggleEnabled() {
        mutate { $0.isEnabled.toggle() }
    }

    public func setEdgeAssignment(_ assignment: EdgeAssignment, for edge: TrackpadEdge) {
        mutate { settings in
            // Menu positions are what the user sees, so undo the swap before
            // storing: choosing "Left Edge: Volume" must mean the physical left.
            let physical: TrackpadEdge = settings.swapSides ? (edge == .left ? .right : .left) : edge
            if physical == .left {
                settings.leftEdgeAction = assignment
            } else {
                settings.rightEdgeAction = assignment
            }
        }
    }

    public func toggleTopPlayback() { mutate { $0.topPlaybackEnabled.toggle() } }
    public func toggleBottomPlayback() { mutate { $0.bottomPlaybackEnabled.toggle() } }
    public func toggleFineControl() { mutate { $0.fineControl.toggle() } }
    public func toggleSwapSides() { mutate { $0.swapSides.toggle() } }
    public func toggleBottomQuarter() { mutate { $0.bottomQuarterOnly.toggle() } }
    public func toggleHaptics() { mutate { $0.hapticsEnabled.toggle() } }

    public func setHapticStrength(_ strength: HapticStrength) {
        mutate {
            $0.hapticStrength = strength
            // Choosing a strength implies wanting haptics on.
            $0.hapticsEnabled = true
        }
        // Fire one tick immediately so the choice can be felt without having to
        // go and make a gesture.
        haptics.demoTick()
    }
    public func setEdgeEffect(_ style: EdgeEffectStyle) {
        mutate { $0.effects.style = style }
    }

    public func toggleThreeFingerMiddleClick() {
        guard OptionalInputAccess.current.clicks else { return }
        mutate { $0.threeFingerMiddleClick.toggle() }
    }

    public func toggleSmartTyping() {
        guard OptionalInputAccess.current.keyboard else { return }
        mutate { $0.smartTypingDetection.toggle() }
    }

    public func setModifierMode(_ mode: ModifierMode) {
        if case .toggle = mode, !OptionalInputAccess.current.keyboard { return }
        mutate { $0.modifierMode = mode }
    }

    public func setBrightnessTarget(_ target: BrightnessTarget) {
        mutate { $0.brightnessTarget = target }
    }

    public func pinDisplay(_ displayID: UInt32?) {
        mutate { $0.pinnedDisplayID = displayID }
    }

    public func toggleLaunchAtLogin() {
        let desired = !loginItems.state.isEnabled
        switch loginItems.setEnabled(desired) {
        case .success(let state):
            mutate { $0.launchAtLogin = state.isEnabled }
            if state == .requiresApproval {
                loginItems.openLoginItemsSettings()
            }
        case .failure(let error):
            presentAlert(title: "Launch at Login", message: error.localizedDescription)
        }
    }

    public func openSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(
                settingsStore: settingsStore,
                edgeEffects: edgeEffects,
                playback: playback,
                haptics: haptics,
                loginItems: loginItems,
                displayManager: displayManager,
                volumeController: volumeController,
                onChange: { [weak self] in self?.settingsDidChange() })
        }
        settingsWindowController?.show()
    }

    public func openPermissions() {
        if permissionSetup == nil {
            permissionSetup = PermissionSetupController(loginItems: loginItems) { [weak self] in
                self?.toggleLaunchAtLogin()
            }
        }
        permissionSetup?.show()
    }

    public func openDiagnostics() {
        if diagnosticsWindowController == nil {
            diagnosticsWindowController = DiagnosticsWindowController { [weak self] in
                self?.diagnosticsText() ?? "unavailable"
            }
        }
        diagnosticsWindowController?.show()
    }

    public func showAbout() {
        if aboutWindowController == nil {
            aboutWindowController = AboutWindowController()
        }
        aboutWindowController?.show()
    }

    public func quit() {
        NSApp.terminate(nil)
    }

    private func presentAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Diagnostics text

    public func diagnosticsText() -> String {
        var text = "Glissé Local diagnostics\n"
        text += "=====================\n\n"
        text += "Direct networking blocked by local process policy\n\n"
        text += "System\n"
        text += "  macOS            : \(ProcessInfo.processInfo.operatingSystemVersionString)\n"
        text += "  bundle           : \(Bundle.main.bundleURL.lastPathComponent)\n"
        text += "  architecture     : \(Self.architecture)\n"
        text += "  edge lighting    : \(settingsStore.snapshot.effects.style.title)\n"
        text += "  playback         : \(playback.lastResult)\n"
        text += "  pointer held     : \(cursor.isFrozen)\n"
        text += "  keyboard tap     : \(keyboardMonitor.isRunning ? "running" : "NOT running")\n\n"
        text += loginItems.diagnosticsDescription() + "\n\n"
        text += trackpadManager.diagnosticsDescription() + "\n"
        text += gestureCoordinator.diagnosticsDescription() + "\n\n"
        text += haptics.diagnosticsDescription() + "\n"
        text += volumeController.diagnosticsDescription() + "\n"
        text += builtInBrightness.diagnosticsDescription() + "\n"
        text += ddcBrightness.diagnosticsDescription() + "\n"
        text += displayManager.diagnosticsDescription() + "\n"
        return text
    }

    nonisolated static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }
}

// MARK: - Placeholder

extension MenuState {
    static let placeholder = MenuState(
        settings: .default,
        isActive: false,
        isToggledOff: false,
        touchSourceName: "starting",
        trackpadCount: 0,
        inputAccess: .init(),
        launchAtLoginState: .disabled,
        audioDeviceName: "-",
        volumeControlAvailable: false,
        controllableDisplays: [],
        problem: nil)
}
