import Foundation

public enum PlaybackAction: Equatable, Sendable {
    case backward, forward, toggle
    case previous, next, pictureInPicture

    package var isTop: Bool {
        self == .previous || self == .next || self == .pictureInPicture
    }

    var isSeek: Bool { self == .backward || self == .forward }

    func enabled(in settings: AppSettings) -> Bool {
        settings.isEnabled && (isTop ? settings.topPlaybackEnabled : settings.bottomPlaybackEnabled)
    }

    package static let skipSeconds = 10

    /// Horizontal travel determines direction on both edges.
    package var feedbackPosition: Double {
        switch self {
        case .backward, .previous: return 0.19
        case .forward, .next: return 0.81
        case .toggle, .pictureInPicture: return 0.5
        }
    }

    var symbol: String {
        switch self {
        case .backward: return "gobackward.10"
        case .forward: return "goforward.10"
        case .toggle: return "playpause.fill"
        case .previous: return "backward.end.fill"
        case .next: return "forward.end.fill"
        case .pictureInPicture: return "pip.enter"
        }
    }

    package func label(jumpCount: Int) -> String {
        switch self {
        case .previous: return "Previous video"
        case .next: return "Next video"
        case .pictureInPicture: return "Picture in Picture"
        case .toggle: return "Play / Pause"
        case .backward, .forward: break
        }
        let seconds = jumpCount * Self.skipSeconds
        let minutes = seconds / 60
        let remainder = seconds % 60
        let duration = minutes == 0 ? "\(seconds)s" :
            (remainder == 0 ? "\(minutes)m" : "\(minutes)m \(remainder)s")
        return (self == .backward ? "Back " : "Forward ") + duration
    }
}

/// Two full-width strips. The initial edge stays fixed until lift, and
/// vertical motion at a corner belongs to the existing side controls.
package final class PlaybackGestureRecognizer {
    /// Only a live contact owns its latest step. A weak reference on the
    /// main queue lets a lift, cancellation or newer step discard stale repeats.
    package final class SeekStep: Sendable {
        let action: PlaybackAction
        package let number: Int
        let anchorX: Double
        let next: TimeInterval

        // A deliberate pause before repeating, then up to five seeks a second.
        private static let delays = [0.60, 0.48, 0.38, 0.30, 0.24, 0.20]

        init(_ action: PlaybackAction, x: Double, now: TimeInterval, number: Int = 1,
             settling: Bool = false) {
            self.action = action
            self.number = number
            anchorX = x
            let index = settling ? 0 : min(number - 1, Self.delays.count - 1)
            next = now + Self.delays[index]
        }
    }

    private struct Contact {
        let id: Int32
        let x: Double
        let y: Double
        let start: TimeInterval
        let top: Bool
        var lastTickX: Double
        var horizontal = false
        var canTap = true
        var sent = false
        var seek: SeekStep?
    }

    private var contacts: [String: Contact] = [:]
    private var rejected: Set<String> = []
    package private(set) var shouldTick = false

    package init() {}

    package func reset() {
        contacts.removeAll()
        rejected.removeAll()
        shouldTick = false
    }

    package func cancelDisabled(in settings: AppSettings) -> [String] {
        let ids = contacts.compactMap { id, touch in
            (touch.top ? settings.topPlaybackEnabled : settings.bottomPlaybackEnabled) ? nil : id
        }
        for id in ids {
            contacts[id] = nil
            rejected.insert(id)
        }
        return ids
    }

    package func seekStep(on deviceID: String) -> SeekStep? {
        contacts[deviceID]?.seek
    }

    package func tracksPlayback(on deviceID: String) -> Bool {
        contacts[deviceID] != nil
    }

    package func isHorizontal(on deviceID: String) -> Bool {
        contacts[deviceID]?.horizontal == true
    }

    package func process(_ frame: TrackpadFrame, settings: AppSettings,
                         eligible: Bool = true) -> PlaybackAction? {
        shouldTick = false
        let id = frame.deviceID
        let now = frame.timestamp
        let touches = frame.activeTouches
        let top = contacts[id]?.top ?? ((touches.first?.y ?? 0) >= 0.905)
        let enabled = top ? settings.topPlaybackEnabled : settings.bottomPlaybackEnabled
        guard settings.isEnabled, enabled, eligible, now.isFinite,
              !rejected.contains(id), touches.count <= 1,
              !frame.touches.contains(where: { $0.phase == .cancelled }) else {
            contacts[id] = nil
            if touches.isEmpty { rejected.remove(id) } else { rejected.insert(id) }
            return nil
        }

        // Synthetic lifts can have (0,0) coordinates. A single short contact
        // toggles on release, after we know it wasn't a swipe.
        guard let touch = touches.first else {
            guard let contact = contacts.removeValue(forKey: id),
                  contact.canTap, !contact.sent, (0.025...0.28).contains(now - contact.start)
            else { return nil }
            if contact.top && !((1.0 / 3)...(2.0 / 3)).contains(contact.x) { return nil }
            shouldTick = true
            return contact.top ? .pictureInPicture : .toggle
        }

        guard touch.x.isFinite, touch.y.isFinite else {
            contacts[id] = nil
            rejected.insert(id)
            return nil
        }
        guard var contact = contacts[id] else {
            guard touch.phase == .began, top || (0...0.095).contains(touch.y),
                  (0...1).contains(touch.x) else {
                rejected.insert(id)
                return nil
            }
            contacts[id] = Contact(id: touch.id, x: touch.x, y: touch.y, start: now, top: top, lastTickX: touch.x)
            return nil
        }

        let dx = touch.x - contact.x
        let dy = abs(touch.y - contact.y)
        guard touch.id == contact.id, touch.phase != .began, now >= contact.start,
              contact.sent || (dy <= 0.05 && now - contact.start <= 0.70) else {
            contacts[id] = nil
            rejected.insert(id)
            return nil
        }

        if abs(dx) >= 0.012 && abs(dx) > dy * 1.15 { contact.horizontal = true }
        if abs(dx) > 0.026 || dy > 0.026 { contact.canTap = false }

        var action: PlaybackAction?
        if !contact.sent, abs(dx) >= 0.09 {
            contact.sent = true
            if contact.top {
                // Changing items is always one action, even on a long hold.
                action = dx > 0 ? .next : .previous
            } else {
                let direction: PlaybackAction = dx > 0 ? .forward : .backward
                contact.seek = SeekStep(direction, x: touch.x, now: now)
                action = direction
            }
        } else if let step = contact.seek {
            let travel = step.action == .forward ? dx : -dx
            let drift = (touch.x - step.anchorX) * (step.action == .forward ? 1 : -1)
            if dy > 0.07 || touch.y > 0.135 || travel < 0.045 || drift < -0.045 {
                // Leaving the strip or reversing ends repeat eligibility. Keep
                // the cursor held and don't arm another action until lift.
                contact.seek = nil
            } else if drift > 0.025 {
                // A long swipe is still one jump until the finger settles.
                contact.seek = SeekStep(step.action, x: touch.x, now: now,
                                        number: step.number, settling: true)
            } else if now >= step.next {
                // Only live contact frames can repeat. Schedule from this frame
                // so a stalled input stream never queues catch-up commands.
                contact.seek = SeekStep(step.action, x: touch.x, now: now, number: step.number + 1)
                action = step.action
            }
        }
        if action != nil || (contact.horizontal && abs(touch.x - contact.lastTickX) >= 0.042) {
            shouldTick = true
            contact.lastTickX = touch.x
        }
        contacts[id] = contact
        return action
    }
}
