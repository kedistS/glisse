import AppKit

/// A single click-through light, positioned by the action rather than by
/// the contact. Only the preview visits the three positions in sequence.
@MainActor
final class PlaybackFeedback {
    private var panel: EffectPanel?
    private let canvas = PlaybackLight()
    private var animation: Timer?
    private var started: TimeInterval = 0
    private var lastUpdate: TimeInterval = 0
    private var visibleAction: PlaybackAction?
    private var samples: [PlaybackAction] = []
    private var effects = EdgeEffectSettings()
    private var unavailable = false
    private var notice: String?
    private var reduceMotion = false

    func show(_ action: PlaybackAction, effects: EdgeEffectSettings, jumpCount: Int = 1,
              unavailable: Bool = false, preview: Bool = false, notice: String? = nil) {
        // Refresh the same light during a hold. Only the counter and the
        // fade deadline change, so the entrance animation never stutters.
        if jumpCount > 1, visibleAction == action, self.effects == effects,
           !self.unavailable, !unavailable, samples.isEmpty, panel?.isVisible == true {
            lastUpdate = MonotonicClock.now()
            canvas.select(action, unavailable: false, jumpCount: jumpCount)
            canvas.update(elapsed: lastUpdate - started)
            panel?.alphaValue = 1
            return
        }
        hide()
        guard effects.style != .off, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        self.effects = effects
        self.unavailable = unavailable
        self.notice = notice
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if preview {
            samples = action.isTop ? [.pictureInPicture, .next] : [.toggle, .forward]
        }
        let frame = screen.frame
        let width = min(512, frame.width, max(280, frame.width * 0.38))
        let clearance = action.isTop
            ? max(screen.safeAreaInsets.top, frame.maxY - screen.visibleFrame.maxY)
            : max(0, screen.visibleFrame.minY - frame.minY)
        let size = CGSize(width: width, height: max(164, clearance + 92))
        if panel == nil {
            let window = EffectPanel(contentRect: NSRect(origin: .zero, size: size),
                                     styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.hidesOnDeactivate = false
            window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
            window.animationBehavior = .none
            window.contentView = canvas
            panel = window
        }
        canvas.configure(effects: effects, reduceMotion: reduceMotion, clearance: clearance)
        present(action, on: frame, size: size, jumpCount: jumpCount)
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.render(on: frame, size: size)
            }
        }
        animation = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func present(_ action: PlaybackAction, on screen: CGRect, size: CGSize, jumpCount: Int = 1) {
        let center = screen.minX + screen.width * action.feedbackPosition
        let x = clamp(center - size.width / 2, screen.minX, screen.maxX - size.width)
        let y = action.isTop ? screen.maxY - size.height : screen.minY
        panel?.setFrame(CGRect(origin: CGPoint(x: x.rounded(), y: y), size: size), display: false)
        visibleAction = action
        canvas.select(action, unavailable: unavailable, jumpCount: jumpCount, notice: notice)
        started = MonotonicClock.now()
        lastUpdate = started
        render(on: screen, size: size)
        panel?.orderFrontRegardless()
    }

    private func render(on screen: CGRect, size: CGSize) {
        let now = MonotonicClock.now()
        let elapsed = now - lastUpdate
        let duration = unavailable ? 1.35 : 0.86
        guard elapsed < duration else {
            if samples.isEmpty { hide() }
            else { present(samples.removeFirst(), on: screen, size: size) }
            return
        }
        let fade = clamp01((duration - elapsed) / 0.28)
        panel?.alphaValue = fade * fade * (3 - 2 * fade)
        canvas.update(elapsed: now - started)
    }

    func hide() {
        visibleAction = nil
        samples.removeAll()
        animation?.invalidate()
        animation = nil
        panel?.orderOut(nil)
    }
}

private final class PlaybackLight: NSView {
    private let badge = NSView()
    private let icon = NSImageView()
    private let caption = NSTextField(labelWithString: "")
    private var effects = EdgeEffectSettings()
    private var reduceMotion = false
    private var baseY: CGFloat = 0
    private var direction = 0.0
    private var top = false
    private var tint = EdgeEffectSettings().playback
    private var time = 0.0

    func configure(effects: EdgeEffectSettings, reduceMotion: Bool, clearance: CGFloat) {
        self.effects = effects
        self.reduceMotion = reduceMotion
        baseY = max(34, clearance + 14)
        if badge.superview == nil {
            badge.wantsLayer = true
            badge.layer?.cornerRadius = 22
            badge.layer?.backgroundColor = NSColor(white: 0.055, alpha: 0.93).cgColor
            badge.layer?.borderWidth = 1
            badge.layer?.shadowRadius = 12
            badge.layer?.shadowOffset = .zero
            badge.layer?.shadowOpacity = 0.42
            caption.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
            caption.textColor = .white
            icon.imageScaling = .scaleProportionallyUpOrDown
            badge.addSubview(icon)
            badge.addSubview(caption)
            addSubview(badge)
        }
    }

    func select(_ action: PlaybackAction, unavailable: Bool, jumpCount: Int, notice: String? = nil) {
        top = action.isTop
        tint = effects.playbackTint(for: action)
        let color = NSColor(srgbRed: Double(tint.red) / 255, green: Double(tint.green) / 255,
                            blue: Double(tint.blue) / 255, alpha: 1)
        badge.layer?.shadowColor = color.cgColor
        badge.layer?.borderColor = color.withAlphaComponent(0.75).cgColor
        icon.contentTintColor = color.blended(withFraction: 0.32, of: .white)
        direction = action.feedbackPosition == 0.5 ? 0 : (action.feedbackPosition < 0.5 ? -1 : 1)
        let heldSymbol = action == .backward ? "gobackward" : "goforward"
        let symbol = unavailable ? "exclamationmark.circle" : (jumpCount > 1 ? heldSymbol : action.symbol)
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        let error: String
        switch action {
        case .toggle: error = "Playback unavailable"
        case .backward, .forward: error = "Couldn’t skip"
        case .previous: error = "Previous unavailable"
        case .next: error = "Next unavailable"
        case .pictureInPicture: error = "PiP unavailable"
        }
        caption.stringValue = notice ?? (unavailable ? error : action.label(jumpCount: jumpCount))
        caption.sizeToFit()
        badge.setFrameSize(NSSize(width: ceil(caption.frame.width) + 68, height: 44))
        icon.frame = NSRect(x: 15, y: 9, width: 26, height: 26)
        caption.setFrameOrigin(NSPoint(x: 49, y: ((44 - caption.frame.height) / 2).rounded()))
    }

    func update(elapsed: Double) {
        time = elapsed
        let ease = reduceMotion ? 0 : pow(1 - min(1, elapsed / 0.23), 3)
        let inset = baseY - 12 * ease
        let y = top ? bounds.maxY - badge.frame.height - inset : inset
        badge.setFrameOrigin(NSPoint(x: (bounds.midX - badge.frame.width / 2 - direction * 20 * ease).rounded(),
                                     y: y.rounded()))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(dirtyRect)
        let pulse = reduceMotion ? 0 : sin(.pi * min(1, time / 0.48))
        context.translateBy(x: bounds.midX, y: top ? bounds.maxY : bounds.minY)
        if top { context.scaleBy(x: 1, y: -1) }
        context.rotate(by: .pi / 2)
        context.scaleBy(x: 1.03 + 0.18 * pulse, y: 1.14 + 0.31 * pulse)
        EdgeEffectRenderer.draw(in: context, style: effects.resolvedStyle(reduceMotion: reduceMotion),
                                tint: tint, time: time, opacity: effects.intensity)
    }
}
