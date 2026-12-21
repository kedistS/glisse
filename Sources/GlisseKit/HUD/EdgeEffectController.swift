import AppKit

/// A transparent strip at the physical screen edge. It never receives clicks
/// or takes focus. The light uses the same normalized level as the device.
@MainActor
final class EdgeEffectController {
    private var panel: NSPanel?
    private let canvas = EdgeEffectView()
    private var timer: Timer?
    private var settings = EdgeEffectSettings()
    private var displayID: CGDirectDisplayID?
    private var target = 0.0
    private var started = 0.0
    private var lastUpdate = 0.0
    private var previewing = false
    private var reduceMotion = false

    func preview(_ assignment: EdgeAssignment, settings: AppSettings) {
        let edge = TrackpadEdge.allCases.first { settings.assignment(for: $0) == assignment }
            ?? (assignment == .brightness ? .left : .right)
        show(edge: edge, assignment: assignment, level: 0.5, display: nil,
             effects: settings.effects, preview: true)
    }

    func show(edge: TrackpadEdge, assignment: EdgeAssignment, level: Double,
              display: CGDirectDisplayID?, effects: EdgeEffectSettings, preview: Bool = false) {
        guard effects.style != .off, let tint = effects.tint(for: assignment) else {
            hide()
            return
        }
        let now = MonotonicClock.now()
        let reset = timer == nil || edge != canvas.edge || display != displayID
            || preview || previewing || settings != effects || tint != canvas.tint
        settings = effects
        target = clamp01(level)
        lastUpdate = now
        guard reset else { return }

        guard let screen = display.flatMap({ id in
            NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                as? NSNumber)?.uint32Value == id }
        }) ?? NSScreen.main ?? NSScreen.screens.first else { return }

        let frame = screen.frame
        let width = EdgeEffectRenderer.width
        let bounds = NSRect(x: edge == .left ? frame.minX : frame.maxX - width,
                            y: frame.minY, width: width, height: frame.height)
        if panel == nil {
            let window = EffectPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.hidesOnDeactivate = false
            // The first and last pixels also belong to the scale when the
            // menu bar or Dock is visible. Keep both fully interactive.
            window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
            window.animationBehavior = .none
            window.contentView = canvas
            panel = window
        }
        panel?.setFrame(bounds, display: false)
        displayID = display
        started = now
        previewing = preview
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        canvas.style = settings.resolvedStyle(reduceMotion: reduceMotion)
        canvas.tint = tint
        canvas.edge = edge
        canvas.opacity = 0
        render()
        panel?.orderFrontRegardless()

        if timer == nil {
            let tick = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self else { timer.invalidate(); return }
                    self.render()
                }
            }
            timer = tick
            RunLoop.main.add(tick, forMode: .common)
        }
    }

    private func render() {
        let now = MonotonicClock.now()
        let elapsed = now - started
        let age = now - lastUpdate - (previewing ? 0.85 : 0)
        let opacity = settings.opacity(after: age)
        guard opacity > 0 else { hide(); return }

        // Only the sample animates between levels. During a real slide the
        // marker follows the exact percentage, even with Reduce Motion on.
        let level = previewing && !reduceMotion
            ? 0.5 - 0.5 * cos(.pi * min(1, elapsed / 0.85))
            : target
        if canvas.level == level && canvas.opacity == opacity && canvas.style == .glow { return }
        canvas.level = level
        canvas.elapsed = elapsed
        canvas.opacity = opacity
        canvas.needsDisplay = true
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
    }
}

private final class EffectPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

private final class EdgeEffectView: NSView {
    var style = EdgeEffectStyle.off
    var tint = EdgeTint(0, 0, 0)
    var edge = TrackpadEdge.left
    var opacity = 0.0
    var level = 0.0
    var elapsed = 0.0

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(dirtyRect)
        let y = EdgeEffectRenderer.position(for: level, height: bounds.height)
        context.translateBy(x: edge == .left ? 0 : bounds.width, y: y)
        if edge == .right { context.scaleBy(x: -1, y: 1) }
        EdgeEffectRenderer.draw(in: context, style: style, tint: tint, time: elapsed, opacity: opacity)
    }
}
