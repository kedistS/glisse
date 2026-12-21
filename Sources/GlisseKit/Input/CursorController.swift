import CoreGraphics
import Foundation

/// Holds the pointer at its first position for the lifetime of an eligible
/// edge contact. All cursor operations and watchdog teardown share one lock.
public final class CursorController: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "local.glisse.cursor-watchdog", qos: .utility)
    private let location: () -> CGPoint?
    private let associate: (Bool) -> CGError
    private let pin: (CGPoint) -> CGError
    private let timeout: TimeInterval

    private var owner: String?
    private var anchor: CGPoint = .zero
    private var detached = false
    private var lastFrame = 0.0
    private var watchdog: DispatchSourceTimer?

    private static let exitGuard: Void = {
        atexit { CGAssociateMouseAndMouseCursorPosition(1) }
    }()

    public convenience init() {
        self.init(location: { CGEvent(source: nil)?.location },
                  associate: { connected in
                      if !connected { _ = CursorController.exitGuard }
                      return CGAssociateMouseAndMouseCursorPosition(connected ? 1 : 0)
                  },
                  pin: CGWarpMouseCursorPosition)
    }

    // Injected in the offline checks so they never alter the user's pointer.
    package init(timeout: TimeInterval = 0.65, location: @escaping () -> CGPoint?,
                 associate: @escaping (Bool) -> CGError, pin: @escaping (CGPoint) -> CGError) {
        self.timeout = timeout
        self.location = location
        self.associate = associate
        self.pin = pin
    }

    deinit { forceRelease(reason: "deinit") }

    public var isFrozen: Bool {
        lock.lock()
        defer { lock.unlock() }
        return owner != nil
    }

    package func update(tracking: Bool, deviceID: String) {
        lock.lock()
        defer { lock.unlock() }
        guard owner == nil || owner == deviceID else { return }
        guard tracking else {
            if owner != nil { releaseLocked() }
            return
        }

        lastFrame = MonotonicClock.now()
        if owner == nil {
            guard let point = location() else { return }
            anchor = point
            owner = deviceID
            detached = associate(false) == .success
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeout, repeating: timeout / 2)
            timer.setEventHandler { [weak self] in self?.expireStaleHold() }
            watchdog = timer
            timer.resume()
        }

        // Some background sessions still deliver movement. Correct drift only,
        // without posting input events or tying the pointer to the level.
        if let point = location(), point != anchor {
            if pin(anchor) != .success, !detached { releaseLocked() }
        }
    }

    private func expireStaleHold() {
        lock.lock()
        defer { lock.unlock() }
        if owner != nil, MonotonicClock.now() - lastFrame >= timeout {
            releaseLocked()
        }
    }

    public func forceRelease(reason: String) {
        lock.lock()
        defer { lock.unlock() }
        guard owner != nil else { return }
        Log.diagnostic(Log.input, "releasing cursor: \(reason)")
        releaseLocked()
    }

    private func releaseLocked() {
        watchdog?.cancel()
        watchdog = nil
        if detached { _ = associate(true) }
        detached = false
        owner = nil
    }
}
