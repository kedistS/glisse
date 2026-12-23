// Synthetic input only. Never posts keys or clicks, moves the pointer,
// changes hardware settings, or asks for Accessibility.
import CoreGraphics
import Foundation
import GlisseKit
import GlissePrivate

GLRequireLocalExecution()
var count = 0
func expect(_ condition: Bool, _ message: String) {
    guard condition else {
        print("FAIL  " + message)
        exit(1)
    }
    count += 1
    print("PASS  " + message)
}

func slide(_ x: Double, _ settings: AppSettings = .default,
           modifier: Bool = true, typing: Bool = false) -> (volume: Double, brightness: Double) {
    let engine = EdgeGestureEngine(configuration: .from(settings: settings,
        modifierSatisfied: modifier, typingSuppressed: typing))
    var v = 0.0, b = 0.0
    for i in 0...12 {
        let t = 5 + Double(i) * 0.01
        let touch = TrackpadTouch(id: 1, x: x, y: 0.4 + Double(i) * 0.01,
                                 phase: i == 0 ? .began : .moved, timestamp: t)
        let out = engine.process(TrackpadFrame(deviceID: "test", timestamp: t, touches: [touch]))
        v += out.totalVolumeDelta
        b += out.totalBrightnessDelta
    }
    return (v, b)
}

let left = slide(0.02)
let right = slide(0.98)
expect(left.brightness > 0 && left.volume == 0, "Left edge adjusts brightness")
expect(right.volume > 0 && right.brightness == 0, "Right edge adjusts volume")
expect(slide(0.5) == (0, 0), "Middle is inactive")
expect(slide(0.98, modifier: false) == (0, 0), "Required modifier gate")
expect(slide(0.98, typing: true) == (0, 0), "Pause while typing gate")

// Side taps share the slider candidate. Only a clean lift may toggle.
func checkSideTaps() {
    let engine = EdgeGestureEngine()
    var time = 1.0
    @discardableResult
    func feed(_ phase: TouchPhase?, x: Double = 0.98, y: Double = 0.5,
              after: Double = 0.06, id: Int32 = 1, second: Bool = false) -> EngineOutput {
        time += after
        var touches = [TrackpadTouch]()
        if let phase {
            touches.append(TrackpadTouch(id: id, x: x, y: y, phase: phase, timestamp: time))
        }
        if second {
            touches.append(TrackpadTouch(id: 2, x: 0.4, y: 0.4, phase: .began, timestamp: time))
        }
        return engine.process(TrackpadFrame(deviceID: "pad", timestamp: time, touches: touches))
    }
    func tap(x: Double = 0.98, y: Double = 0.5, duration: Double = 0.09) -> [GestureLifecycle] {
        feed(.began, x: x, y: y)
        return feed(.ended, x: x, y: y, after: duration).lifecycle
    }
    let mute = GestureLifecycle.tapped(deviceID: "pad", edge: .right, assignment: .volume, touchID: 1)
    let dim = GestureLifecycle.tapped(deviceID: "pad", edge: .left, assignment: .brightness, touchID: 1)
    expect(feed(.began).isEmpty && feed(.stationary, y: 0.504).isEmpty, "Side tap waits for lift")
    expect(feed(.ended, x: 0, y: 0).lifecycle == [mute] && feed(nil).isEmpty,
           "Synthetic lift toggles volume exactly once")
    feed(.began, x: 0.02)
    expect(feed(nil).lifecycle == [dim] && !engine.tracksEdge(on: "pad"),
           "Left tap toggles brightness and releases pointer on disappearance")
    expect(tap(x: 0.02, y: 0.40) == [dim] && tap(y: 0.60) == [mute], "Middle third accepts both sides")
    expect(tap(x: 0.5).isEmpty && tap(y: 0.2).isEmpty && tap(y: 0.82).isEmpty,
           "Center of pad and outer thirds of side edges are quiet")
    expect(tap(duration: 0.01).isEmpty && tap(duration: 0.4).isEmpty, "Noise and long holds do not toggle")
    feed(.began)
    expect(feed(.cancelled).isEmpty, "Cancelled contact is not a tap")
    feed(.began)
    feed(.moved, x: 0.945)
    feed(.moved)
    expect(feed(.ended).isEmpty, "Returning from a sideways movement does not rearm a tap")
    feed(.began)
    feed(.moved, y: 0.54)
    let move = feed(.moved, y: 0.59)
    expect(move.totalVolumeDelta > 0 && feed(.ended).endedCount == 1, "Sliding from center keeps normal volume control")
    feed(.began, x: 0.02)
    let slideStart = feed(.moved, x: 0.02, y: 0.46)
    let lift = feed(.ended, x: 0.02, y: 0.46)
    expect(slideStart.beganCount == 1 && lift.lifecycle.count == 1 && lift.endedCount == 1,
           "Even a short brightness slide cannot trigger the shortcut")
    feed(.began)
    feed(.moved, second: true)
    expect(feed(.ended).isEmpty, "An extra finger cancels side taps")
    feed(.began)
    expect(feed(.ended, id: 2).isEmpty, "Unrelated lift cannot complete a tap")
    feed(.moved)
    expect(feed(.ended).isEmpty, "A contact with no observed start cannot tap")
    feed(.began)
    engine.configuration.modifierSatisfied = false
    expect(feed(.ended).isEmpty && tap().isEmpty, "Side taps respect modifier release")
    engine.configuration = GestureConfiguration(typingSuppressed: true)
    expect(tap().isEmpty, "Typing gate applies to side taps")
    engine.configuration = GestureConfiguration(bottomQuarterOnly: true)
    expect(tap().isEmpty, "Bottom-quarter restriction keeps the middle inactive")
    engine.configuration = GestureConfiguration(rightAssignment: .none)
    expect(tap().isEmpty, "Unassigned side stays off")
    var settings = AppSettings.default
    settings.swapSides = true
    engine.configuration = .from(settings: settings, modifierSatisfied: true, typingSuppressed: false)
    expect(tap() == [.tapped(deviceID: "pad", edge: .right, assignment: .brightness, touchID: 1)],
           "Swapping sides moves the tap with the slider")
    let low = SideTap.brightness(from: 1)
    expect(low == 0.0625 && SideTap.brightness(from: 0.999) == low, "Full brightness drops to one step above black")
    expect(SideTap.brightness(from: low) == 1 && SideTap.brightness(from: 0.42) == 1 &&
           SideTap.brightness(from: 0) == 1, "Tapping from low, partial or black goes to full")
    final class Audio: VolumeControlling {
        var muted = false
        var writes = 0
        var isVolumeControlAvailable = true
        let currentDeviceName = "test"
        func isMuted() throws -> Bool { muted }
        func setMuted(_ value: Bool) throws { muted = value }
        func currentVolume() throws -> Double {
            guard isVolumeControlAvailable else { throw AudioControlError.propertyUnsupported("volume") }
            return 0.37
        }
        func setVolume(_ value: Double) throws { writes += 1 }
    }
    let audio = Audio()
    expect((try? SideTap.toggleMute(on: audio)) == 0 && audio.muted, "Volume tap mutes by setting the mute flag")
    expect((try? SideTap.toggleMute(on: audio)) == 0.37 && !audio.muted && audio.writes == 0,
           "Unmute preserves the exact volume without a volume write")
    audio.isVolumeControlAvailable = false
    audio.muted = true
    _ = try? SideTap.toggleMute(on: audio)
    expect(!audio.muted && audio.writes == 0, "Mute-only devices can still unmute without a level reading")
}
checkSideTaps()

// Simulate an edge contact, including the frames before activation and
// after clamping. No calls here interact with the real cursor.
func checkPointerHold() {
    let engine = EdgeGestureEngine()
    var pointer = CGPoint(x: 121, y: 276)
    let original = pointer
    var connections: [Bool] = []
    let hold = CursorController(timeout: 0.10, location: { pointer },
                                associate: { connected in connections.append(connected); return .success },
                                pin: { point in pointer = point; return .success })
    var now = 10.0
    func touch(_ x: Double, _ y: Double, _ phase: TouchPhase, second: Bool = false) {
        now += 0.01
        var touches = [TrackpadTouch(id: 1, x: x, y: y, phase: phase, timestamp: now)]
        if second {
            touches.append(TrackpadTouch(id: 2, x: 0.5, y: 0.3, phase: .began, timestamp: now))
        }
        _ = engine.process(TrackpadFrame(deviceID: "pad", timestamp: now, touches: touches))
        hold.update(tracking: engine.tracksEdge(on: "pad"), deviceID: "pad")
    }

    touch(0.5, 0.2, .began)
    touch(0.98, 0.3, .moved)
    touch(0.98, 0.3, .ended)
    expect(connections.isEmpty, "A normal pointer movement never locks onto an edge")
    touch(0.98, 0.4, .began)
    expect(hold.isFrozen && !engine.hasActiveGesture, "Pointer held before the movement threshold")
    pointer.y += 20
    touch(0.98, 0.6, .moved)
    pointer.y -= 15
    touch(0.98, 0.6, .stationary)
    hold.update(tracking: false, deviceID: "other")
    expect(pointer == original && hold.isFrozen && connections == [false],
           "Hold survives direction changes, idle frames and other devices")
    touch(0.98, 0.6, .ended)
    expect(!hold.isFrozen && connections == [false, true], "Lift restores normal pointer movement")
    touch(0.02, 0.8, .began)
    touch(0.2, 0.8, .moved)
    expect(!hold.isFrozen, "Sideways movement releases the pointer")
    touch(0.2, 0.8, .ended)
    touch(0.02, 0.8, .began)
    touch(0.02, 0.7, .moved)
    touch(0.02, 0.5, .moved, second: true)
    expect(!hold.isFrozen, "A second finger immediately releases the pointer")
    hold.update(tracking: true, deviceID: "pad")
    hold.forceRelease(reason: "sleep")
    expect(!hold.isFrozen && connections.last == true, "Cancellation restores the pointer")
    hold.update(tracking: true, deviceID: "pad")
    let deadline = Date(timeIntervalSinceNow: 1.0)
    while hold.isFrozen && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    expect(!hold.isFrozen && connections.last == true, "Missing finger-up is recovered by the watchdog")
}
checkPointerHold()

// Test only recognition here. Never send commands to a real player.
func checkBottomPlayback() {
    let recognizer = PlaybackGestureRecognizer()
    var time = 20.0
    var settings = AppSettings.default
    @discardableResult
    func feed(_ phase: TouchPhase, _ x: Double = 0.5, _ y: Double = 0.04, after: Double = 0.08,
              device: String = "pad", eligible: Bool = true, multi: Bool = false) -> PlaybackAction? {
        time += after
        var touches = [TrackpadTouch(id: 1, x: x, y: y, phase: phase, timestamp: time)]
        if multi { touches.append(TrackpadTouch(id: 2, x: 0.6, y: 0.05, phase: .began, timestamp: time)) }
        return recognizer.process(TrackpadFrame(deviceID: device, timestamp: time, touches: touches),
                                  settings: settings, eligible: eligible)
    }
    func swipe(_ from: Double, _ to: Double, y: Double = 0.04) -> PlaybackAction? {
        feed(.began, from, y)
        let result = feed(.moved, to)
        feed(.ended, 0, 0)
        return result
    }
    expect(settings.bottomPlaybackEnabled && PlaybackAction.skipSeconds == 10,
           "Bottom controls default to ten-second jumps")
    expect(swipe(0.35, 0.50) == .forward && swipe(0.65, 0.42) == .backward,
           "Right seeks forward and left seeks back")
    feed(.began)
    expect(recognizer.tracksPlayback(on: "pad") && feed(.moved, 0.7) == .forward
           && feed(.moved, 0.85) == nil && feed(.moved, 0.35) == nil
           && feed(.ended) == nil && !recognizer.tracksPlayback(on: "pad"),
           "One jump per quick swipe with pointer hold through lift")
    for x in [0.01, 0.25, 0.50, 0.80, 0.99] {
        feed(.began, x)
        expect(feed(.ended, 0, 0) == .toggle && recognizer.shouldTick,
               "One tap at x=\(x) toggles once with haptic feedback")
    }
    feed(.began)
    expect(feed(.ended, after: 0.45) == nil && !recognizer.shouldTick, "Resting a thumb does not toggle")
    feed(.began)
    expect(feed(.moved, 0.55) == nil && recognizer.shouldTick
           && feed(.moved, 0.55) == nil && !recognizer.shouldTick
           && feed(.moved, 0.62) == .forward && recognizer.shouldTick
           && feed(.moved, 0.71) == nil && recognizer.shouldTick
           && feed(.ended) == nil && !recognizer.shouldTick, "Travel ticks before and after one seek, idle frames do not")
    feed(.began)
    feed(.moved, 0.55)
    expect(feed(.ended) == nil, "An incomplete swipe never toggles")
    feed(.began)
    expect(feed(.cancelled) == nil && !recognizer.shouldTick, "Cancelled taps are forgotten")
    expect(swipe(0.01, 0.25) == .forward && swipe(0.99, 0.75) == .backward,
           "Both corners allow inward swipes")
    expect(swipe(0.18, 0.04) == .backward && swipe(0.82, 0.96) == .forward,
           "Both ends allow outward swipes")
    expect(PlaybackAction.backward.feedbackPosition < 0.3 && PlaybackAction.forward.feedbackPosition > 0.7
           && PlaybackAction.toggle.feedbackPosition == 0.5, "Only the feedback position depends on the action")
    for direction in [PlaybackAction.backward, .forward] {
        let start = direction == .backward ? 0.93 : 0.07
        let finish = direction == .backward ? 0.78 : 0.22
        feed(.began, start)
        expect(feed(.moved, finish) == direction && recognizer.shouldTick
               && recognizer.seekStep(on: "pad")?.number == 1, "Swipe starts with one 10-second seek")
        var jumps = 1
        var timingOK = true
        for delay in [0.60, 0.48, 0.38, 0.30, 0.24, 0.20, 0.20, 0.20] {
            // Raw devices use .moved even when resting. AppKit can send .stationary.
            let before = feed(.moved, finish + 0.002, after: delay - 0.01)
            timingOK = timingOK && before == nil && !recognizer.shouldTick
            let result = feed(.stationary, finish, after: 0.02)
            jumps += 1
            timingOK = timingOK && result == direction && recognizer.shouldTick
                       && recognizer.seekStep(on: "pad")?.number == jumps
        }
        expect(timingOK, "A held \(direction) swipe accelerates and caps at five jumps a second")
        let pending = { [weak step = recognizer.seekStep(on: "pad")] in step != nil }
        expect(feed(.ended, 0, 0, after: 0.8) == nil && !pending()
               && !recognizer.shouldTick && !recognizer.tracksPlayback(on: "pad"),
               "Lift cancels a pending \(direction) repeat even if its deadline passed")
    }
    expect(PlaybackAction.backward.label(jumpCount: 2) == "Back 20s"
           && PlaybackAction.forward.label(jumpCount: 6) == "Forward 1m"
           && PlaybackAction.backward.label(jumpCount: 8) == "Back 1m 20s",
           "The badge counts the requested interval across minute boundaries")
    feed(.began, 0.85)
    feed(.moved, 0.70)
    expect(feed(.moved, 0.55, after: 0.62) == nil
           && feed(.moved, 0.55, after: 0.50) == nil
           && feed(.moved, 0.55, after: 0.12) == .backward,
           "A long swipe starts repeating only after the finger settles")
    let previous = { [weak step = recognizer.seekStep(on: "pad")] in step != nil }
    expect(feed(.stationary, 0.55, after: 1.5) == .backward && !previous()
           && recognizer.seekStep(on: "pad")?.number == 3
           && feed(.stationary, 0.55, after: 0.01) == nil, "Delayed frames never cause catch-up bursts")
    feed(.moved, 0.68)
    expect(feed(.stationary, 0.55, after: 1) == nil && recognizer.seekStep(on: "pad") == nil,
           "Reversing the swipe disarms repeats until lift")
    feed(.ended)
    feed(.began)
    feed(.moved, 0.65)
    feed(.moved, 0.65, 0.2)
    expect(feed(.stationary, 0.65, after: 1) == nil, "Leaving the bottom strip stops repeats")
    feed(.ended)
    feed(.began)
    feed(.moved, 0.65)
    feed(.moved, 0.65, multi: true)
    expect(feed(.stationary, 0.65, after: 1) == nil, "A second finger cancels a held swipe")
    feed(.ended)
    feed(.began)
    feed(.moved, 0.65)
    expect(feed(.cancelled, 0.65, after: 1) == nil && recognizer.seekStep(on: "pad") == nil,
           "Cancellation wins over repeat timing")
    feed(.began)
    feed(.moved, 0.65)
    settings.bottomPlaybackEnabled = false
    feed(.stationary, 0.65, after: 0.65)
    settings.bottomPlaybackEnabled = true
    expect(feed(.stationary, 0.65, after: 1) == nil, "Re-enabling playback never revives a hold")
    feed(.ended)
    feed(.began)
    feed(.moved, 0.65)
    feed(.began, device: "pad2")
    feed(.moved, 0.35, device: "pad2")
    expect(feed(.stationary, 0.65, after: 0.62) == .forward
           && feed(.stationary, 0.35, device: "pad2") == .backward, "Tracks each held direction per device")
    recognizer.reset()
    expect(feed(.stationary, 0.65, after: 1) == nil && recognizer.seekStep(on: "pad2") == nil,
           "Sleep and device resets clear all holds")
    feed(.ended)
    settings.swapSides = true
    settings.edgeWidth = 0.15
    expect(swipe(0.13, 0.40) == .forward && swipe(0.87, 0.60) == .backward,
           "Custom side widths never split the playback strip")
    expect(swipe(0.42, 0.7, y: 0.31) == nil, "Entering the bottom strip mid-gesture is ignored")
    feed(.began)
    feed(.moved, 0.51, 0.2)
    expect(feed(.moved, 0.7) == nil && !recognizer.tracksPlayback(on: "pad"), "Vertical movement releases the bottom edge")
    feed(.ended)
    feed(.began)
    feed(.moved, 0.61, multi: true)
    expect(feed(.moved, 0.83) == nil && !recognizer.tracksPlayback(on: "pad"),
           "Multiple fingers disarm controls until lift")
    feed(.ended)
    feed(.began, eligible: false)
    expect(feed(.moved, 0.72) == nil, "Gated contacts stay rejected")
    feed(.ended)
    feed(.began)
    expect(feed(.moved, 0.75, after: 0.91) == nil, "Resting thumbs do not arm a later swipe")
    feed(.ended)
    settings.bottomPlaybackEnabled = false
    expect(swipe(0.38, 0.61) == nil, "Playback can be disabled independently")
    settings.bottomPlaybackEnabled = true
    settings.isEnabled = false
    expect(swipe(0.38, 0.61) == nil, "Master switch also disables playback")
}
checkBottomPlayback()

// Drive player responses without opening a browser or sending a media command.
func checkPlaybackRequests() {
    var state = PlaybackRequests()
    let first = state.begin(.backward, jumpCount: 1)!
    expect(state.resolve(first, error: 0, statuses: [2]) == .retry
           && state.begin(.backward, jumpCount: 2) == nil,
           "One rejected skip can recover without overlapping a held repeat")
    expect(state.resolve(first, error: 0, statuses: [0]) == .accepted(1),
           "Recovery counts only one jump")
    let next = state.begin(.backward, jumpCount: 3)!
    expect(state.resolve(next, error: 0, statuses: [0]) == .accepted(2),
           "A dropped step never inflates the pink counter")
    let rejected = state.begin(.backward, jumpCount: 4)!
    expect(state.resolve(rejected, error: 187, statuses: []) == .failed
           && state.begin(.backward, jumpCount: 5) == nil, "One failed repeat ends the hold")
    let fresh = state.begin(.forward, jumpCount: 1)!
    expect(state.resolve(fresh, error: 187, statuses: []) == .retry
           && state.resolve(fresh, error: 187, statuses: []) == .failed
           && state.begin(.forward, jumpCount: 2) == nil, "A persistent player failure has a one-retry limit")
    let tap = state.begin(.toggle, jumpCount: 1)!
    expect(state.resolve(tap, error: 0, statuses: [2]) == .failed, "A rejected toggle never retries")
    let prior = state.begin(.backward, jumpCount: 1)!
    _ = state.resolve(prior, error: 0, statuses: [2])
    let newer = state.begin(.forward, jumpCount: 1)!
    expect(state.pending == newer && state.resolve(prior, error: 0, statuses: [0]) == .stale
           && state.resolve(newer, error: 0, statuses: [0, 2]) == .accepted(1),
           "A new swipe supersedes an old retry and mixed success is never sent twice")
    let ambiguous = state.begin(.forward, jumpCount: 1)!
    expect(state.resolve(ambiguous, error: 9, statuses: []) == .failed, "Unknown delivery is never retried")
    let unavailable = state.begin(.forward, jumpCount: 1)!
    expect(state.resolve(unavailable, error: 0, statuses: [10]) == .failed, "No media item never triggers a retry")
    let cancelled = state.begin(.backward, jumpCount: 1)!
    state.cancel()
    expect(state.pending == nil && state.resolve(cancelled, error: 0, statuses: [2]) == .stale
           && state.begin(.backward, jumpCount: 2) == nil, "Disabling cancels delayed playback")
}
checkPlaybackRequests()

func checkTopPlayback() {
    let playback = PlaybackGestureRecognizer()
    var settings = AppSettings.default
    var time = 1.0
    @discardableResult
    func feed(_ phase: TouchPhase, _ x: Double = 0.5, y: Double = 0.96,
              delay: Double = 0.06, allowed: Bool = true, multi: Bool = false) -> PlaybackAction? {
        time += delay
        var touches = [TrackpadTouch(id: 1, x: x, y: y, phase: phase, timestamp: time)]
        if multi {
            touches.append(TrackpadTouch(id: 2, x: 0.4, y: y, phase: .began, timestamp: time))
        }
        return playback.process(.init(deviceID: "pad", timestamp: time, touches: touches),
                                settings: settings, eligible: allowed)
    }
    func swipe(_ start: Double, _ end: Double, y: Double = 0.96) -> PlaybackAction? {
        feed(.began, start, y: y)
        let result = feed(.moved, end, y: y)
        feed(.ended)
        return result
    }
    expect(settings.topPlaybackEnabled && swipe(0.1, 0.3) == .next && swipe(0.9, 0.7) == .previous,
           "Top swipes change items by direction anywhere on the strip")
    expect(swipe(0.5, 0.65) == .next && swipe(0.5, 0.32) == .previous, "Top middle swipes still change items")
    feed(.began)
    expect(playback.tracksPlayback(on: "pad") && feed(.moved, 0.68) == .next
           && playback.seekStep(on: "pad") == nil && feed(.stationary, 0.68, delay: 3) == nil
           && feed(.moved, 0.22) == nil && feed(.ended) == nil && !playback.tracksPlayback(on: "pad"),
           "Hold or reversal never advances twice or triggers PiP on lift")
    for x in [0.05, 0.32, 0.34, 0.5, 0.66, 0.68, 0.95] {
        feed(.began, x)
        let result = feed(.ended, 0, y: 0)
        expect(result == ((0.34...0.66).contains(x) ? .pictureInPicture : nil),
               "Only a middle-third tap opens PiP (x=\(x))")
    }
    feed(.began)
    feed(.moved, 0.55)
    expect(feed(.ended) == nil, "Partial swipes never open PiP")
    feed(.began)
    expect(feed(.ended, delay: 0.8) == nil, "Resting on the top center never opens PiP")
    feed(.began)
    feed(.moved, 0.7, multi: true)
    expect(feed(.ended) == nil, "Two-finger motion cancels top playback")
    feed(.began, allowed: false)
    expect(feed(.moved, 0.75) == nil && feed(.ended) == nil, "Top gestures respect the existing gates")
    expect(swipe(0.5, 0.8, y: 0.83) == nil, "Top playback ignores the trackpad interior")
    settings.bottomPlaybackEnabled = false
    expect(swipe(0.5, 0.7) == .next && swipe(0.5, 0.7, y: 0.03) == nil,
           "Disabling bottom playback leaves top navigation enabled")
    feed(.began)
    settings.topPlaybackEnabled = false
    settings.bottomPlaybackEnabled = true
    expect(playback.cancelDisabled(in: settings) == ["pad"] && feed(.ended) == nil
           && swipe(0.5, 0.7) == nil && swipe(0.5, 0.7, y: 0.03) == .forward,
           "Disabling the top edge disarms it and leaves the bottom active")
    expect(PlaybackAction.previous.feedbackPosition < 0.3 && PlaybackAction.next.feedbackPosition > 0.7
           && PlaybackAction.pictureInPicture.feedbackPosition == 0.5, "Top feedback positions follow the action")
    var requests = PlaybackRequests()
    for action in [PlaybackAction.next, .previous] {
        let request = requests.begin(action, jumpCount: 1)!
        expect(requests.resolve(request, error: 187, statuses: []) == .failed
               && requests.begin(action, jumpCount: 2) == nil, "Rejected \(action) never retries")
    }
    let playerID = "local.test.player"
    expect(PictureInPicture.accessIssue(for: playerID, scope: .none, allows: { $0 == playerID }) == nil,
           "Target-specific PiP access works independently of the general check")
    expect(PictureInPicture.accessIssue(for: playerID, scope: .allApps, allows: { _ in false }) == nil,
           "An explicit all-apps grant covers the current player")
    expect(PictureInPicture.accessIssue(for: playerID, scope: .selectedApps, allows: { _ in false }) == .needsTargetAccess,
           "Another app’s permission never grants control of this player")
    expect(PictureInPicture.accessIssue(for: nil, scope: .selectedApps, allows: { _ in true }) == .needsTargetAccess,
           "A missing app identifier cannot use a scoped grant")
    expect(PictureInPicture.accessIssue(for: playerID, scope: .none, allows: { _ in false }) == .needsAccess,
           "An unapproved build needs setup, not a missing-control warning")
    expect(PictureInPicture.isEnterControl("Enter Picture in Picture")
           && PictureInPicture.isEnterControl("Picture-in-Picture")
           && !PictureInPicture.isEnterControl("Exit Picture in Picture")
           && !PictureInPicture.isEnterControl("Close Picture in Picture")
           && !PictureInPicture.isEnterControl("Picture in Picture Settings"),
           "PiP matches only an entry action")
}
checkTopPlayback()

// Model the accessibility roles and labels only. No real UI access.
private final class TestControl: PlayerControl {
    let role: String
    var labels: [String]
    var children: [TestControl]
    var enabled = true
    var selected = false
    var hidden = false
    var actions: [String] = []

    init(_ role: String, _ label: String = "", _ children: [TestControl] = []) {
        self.role = role
        labels = [label]
        self.children = children
    }
}

func checkPlayerControls() {
    func scan(_ root: TestControl) -> PictureInPicture.Search<TestControl> {
        var search = PictureInPicture.Search<TestControl>()
        search.inspect(root)
        return search
    }
    let popout = TestControl("AXButton", "Video pop out")
    let player = TestControl("AXVideo", "", [popout])
    let window = TestControl("AXWindow", "", [TestControl("AXGroup", "", [player])])
    expect(scan(window).target?.node === popout, "A video pop-out can be nested inside a native player")
    for name in ["Video Popout", "POP-OUT VIDEO", "Picture‑in‑Picture (P)", "Open in Picture in Picture",
                 "Toggle Picture-in-Picture (⌥⌘P)", "PiP", "Pop out this video", "Floating video"] {
        let button = TestControl("AXButton", "Icon")
        button.labels.append(name)
        expect(scan(button).target?.node === button, "Recognize a secondary player label: \(name)")
    }
    let page = TestControl("AXButton", "Page Menu, Translate Available")
    let toolbar = TestControl("AXToolbar", "", [page])
    expect(scan(toolbar).menu?.node === page, "Page Menu works without checking the app identity")
    func preferred(_ root: TestControl) -> PictureInPicture.Search<TestControl> {
        var search = PictureInPicture.Search<TestControl>()
        search.inspectToolbar(root)
        return search
    }
    let extensionButton = TestControl("AXButton")
    extensionButton.labels = ["", "Picture-In-Picture"]
    let pagePip = TestControl("AXButton", "Picture-In-Picture")
    let nativeBar = TestControl("AXToolbar", "", [page, extensionButton])
    let nativeWindow = TestControl("AXWindow", "", [
        TestControl("AXWebArea", "", [pagePip]),
        TestControl("AXVideo", "", [popout]),
        TestControl("AXGroup", "", [nativeBar])
    ])
    let first = preferred(nativeWindow)
    expect(first.target?.node === extensionButton && first.target?.action == "AXPress" && first.menu == nil,
           "The named toolbar button wins over player controls and Page Menu")
    expect(preferred(nativeBar).target?.node === extensionButton,
           "A toolbar exposed directly by the window uses the same PiP route")
    expect(preferred(TestControl("AXGroup", "", [pagePip])).target == nil &&
           preferred(TestControl("AXTabGroup", "", [nativeBar])).target == nil,
           "No search through tab lists or similarly named off-toolbar controls")
    extensionButton.enabled = false
    expect(preferred(nativeWindow).target == nil && scan(nativeWindow).target?.node === popout,
           "Disabled PiP button leaves the regular native player fallback available")
    extensionButton.enabled = true
    extensionButton.hidden = true
    expect(preferred(nativeBar).target == nil && scan(nativeBar).target == nil,
           "Hidden toolbar buttons are never pressed")
    extensionButton.hidden = false
    nativeBar.hidden = true
    expect(preferred(nativeBar).target == nil && scan(nativeBar).target == nil,
           "A hidden toolbar is skipped by both searches")
    nativeBar.hidden = false
    extensionButton.selected = true
    expect(preferred(nativeBar).active && preferred(nativeBar).target == nil,
           "A selected PiP toolbar control is never toggled off")
    extensionButton.selected = false
    extensionButton.labels.append("Exit Picture in Picture")
    expect(preferred(nativeBar).active && preferred(nativeBar).target == nil,
           "A toolbar exit action wins over a matching PiP name")
    extensionButton.labels = ["Picture-In-Picture", "Extension Preferences"]
    expect(preferred(nativeBar).target == nil && scan(nativeBar).target == nil,
           "A toolbar extension settings button is never used for PiP")
    let control = TestControl("AXMenuItem", "Enter Picture in Picture")
    let menu = TestControl("AXMenu", "", [control])
    expect(scan(TestControl("AXPopover", "", [menu])).target?.node === control,
           "An open page popover can expose Enter Picture in Picture")
    expect(scan(TestControl("AXMenuBarItem", "Playback", [menu])).target?.node === control,
           "Playback menu exposes a native PiP command")
    expect(scan(TestControl("AXMenuBarItem", "Bookmarks", [menu])).target == nil &&
           scan(TestControl("AXWebArea", "", [popout])).target == nil,
           "No search through bookmark lists or web documents")
    let media = TestControl("AXVideo")
    media.actions = ["AXShowMenu","AXEnterPictureInPicture"]
    expect(scan(media).target?.action == "AXEnterPictureInPicture", "Direct media action beats a context menu")
    media.actions = ["AXExitPictureInPicture", "AXShowMenu"]
    expect(scan(media).active && scan(media).target == nil, "An active floating video stays open")
    media.actions = ["AXShowMenu"]
    expect(scan(media).menu?.action == "AXShowMenu", "Video menus are available as a fallback")
    let ambiguous = TestControl("AXButton", "Pop out")
    expect(scan(ambiguous).target == nil && scan(TestControl("AXVideo", "", [ambiguous])).target != nil,
           "A generic pop-out is limited to video controls")
    let setting = TestControl("AXButton","Video popout settings")
    setting.labels.append("pipButton")
    expect(scan(setting).target == nil && !PictureInPicture.isEnterControl("Pop out chat") &&
           !PictureInPicture.isEnterControl("Enable video pop out"), "Never click settings or unrelated pop-outs")
    popout.enabled = false
    expect(scan(window).target == nil, "Disabled controls are skipped")
    popout.enabled = true
    popout.selected = true
    expect(scan(window).active && scan(window).target == nil, "Never toggle a selected PiP button off")
    popout.selected = false
    popout.labels.append("Exit picture-in-picture")
    expect(scan(window).active && scan(window).target == nil, "Exit takes precedence over an ambiguous identifier")
    let deep = (0..<24).reduce(control) { result, _ in TestControl("AXGroup", "", [result]) }
    expect(scan(deep).target == nil, "The accessibility search is bounded")
}
checkPlayerControls()

func checkCorners(top: Bool) {
    for start in [0.01, 0.99] {
        for horizontal in [false, true] {
            let engine = EdgeGestureEngine(configuration: .from(settings: .default, modifierSatisfied: true, typingSuppressed: false))
            let playback = PlaybackGestureRecognizer()
            var media: [PlaybackAction] = []
            var volume = 0.0, brightness = 0.0
            for i in 0...11 {
                let time = Double(i) * 0.015
                let x = start + (horizontal ? Double(i) * (start < 0.5 ? 0.025 : -0.025) : 0)
                let distance = 0.035 + Double(i) * (horizontal ? 0.001 : 0.015)
                let y = top ? 1 - distance : distance
                let touch = TrackpadTouch(id: 1, x: x, y: y, phase: i == 0 ? .began : i == 11 ? .ended : .moved,
                                          timestamp: time)
                let frame = TrackpadFrame(deviceID: "pad", timestamp: time, touches: [touch])
                if let action = playback.process(frame, settings: .default, eligible: !engine.hasActiveGesture) {
                    media.append(action)
                }
                let output = engine.process(frame, horizontalPlayback: playback.isHorizontal(on: "pad"))
                volume += output.totalVolumeDelta
                brightness += output.totalBrightnessDelta
            }
            if horizontal {
                let expected: PlaybackAction = top ? (start < 0.5 ? .next : .previous) : (start < 0.5 ? .forward : .backward)
                expect(volume == 0 && brightness == 0 && media == [expected],
                       "Horizontal motion from corner \(start) only triggers playback")
            } else {
                expect(media.isEmpty && (start < 0.5 ? brightness != 0 && volume == 0 : volume != 0 && brightness == 0),
                       "Vertical motion from corner \(start) only adjusts the side slider")
            }
        }
    }
}
checkCorners(top: false)
checkCorners(top: true)

let exactScale = [768.0, 900, 1080, 1440].allSatisfy { height in
    (0...100).allSatisfy { percent in
        let value = Double(percent) / 100
        let y = EdgeEffectRenderer.position(for: value, height: height)
        return abs(y - (Double(percent) * height / 100)) < 0.00001
    }
}
expect(exactScale, "All 101 percentages use the full height including both endpoints")
expect(EdgeEffectRenderer.position(for: -0.1, height: 900) == 0
       && EdgeEffectRenderer.position(for: 1.1, height: 900) == 900, "Off-scale input clamps to screen edges")
var options = AppSettings.default
expect(!options.smartTypingDetection && !options.threeFingerMiddleClick && options.modifierMode == .none,
       "Optional keyboard and click features start off")
expect(!options.launchAtLogin && !options.diagnosticLogging, "Login and diagnostic logging start off")
options.fineControl = true
let fine = slide(0.98, options).volume
expect(fine > 0 && fine < right.volume, "Fine control")
options.swapSides = true
expect(slide(0.02, options).volume == fine, "Swap sides")
options.invertVerticalAxis = true
expect(slide(0.02, options).volume < 0, "Reverse direction")
options.bottomQuarterOnly = true
expect(slide(0.02, options) == (0, 0), "Bottom-quarter restriction")
options.threeFingerMiddleClick = true
options.modifierMode = .toggle(.option)
options.launchAtLogin = true
options.hapticStrength = .strong
options.externalDDCEnabled = true
options.effects.style = .sparks
options.effects.intensity = 0.55
options.effects.volume = EdgeTint(128, 255, 144)
options.effects.brightness = EdgeTint(255, 92, 200)
let data = try JSONEncoder().encode(options)
let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
expect(decoded == options, "Settings round trip in memory")

// In-memory preferences from before edge effects were introduced.
final class PreviousSettings: UserDefaults {
    var stored: Data?
    override func data(forKey key: String) -> Data? { key == "settings.v1" ? stored : nil }
}
// One first-run guide per account, independent of app version and gesture resets.
// All defaults used here stay in memory.
final class SetupDefaults: UserDefaults {
    var memory: [String: Any] = [:]
    override func bool(forKey key: String) -> Bool { memory[key] as? Bool ?? false }
    override func data(forKey key: String) -> Data? { memory[key] as? Data }
    override func set(_ value: Any?, forKey key: String) { memory[key] = value }
}
func checkPermissionSetup() {
    let fresh = SetupDefaults()
    let store = SettingsStore(defaults: fresh)
    expect(!store.claimPermissionSetup(isBundled: false, alreadyAuthorized: false) && fresh.memory.isEmpty,
           "A terminal run cannot consume the first app launch")
    expect(store.claimPermissionSetup(isBundled: true, alreadyAuthorized: false),
           "A fresh installation offers the permission guide")
    expect(!store.claimPermissionSetup(isBundled: true, alreadyAuthorized: false),
           "Closing or skipping setup never repeats the guide")
    store.update { $0.fineControl = true }
    store.resetToDefaults()
    let upgraded = SettingsStore(defaults: fresh)
    expect(!upgraded.claimPermissionSetup(isBundled: true, alreadyAuthorized: false),
           "Settings resets and updates keep the one-time choice")
    let authorized = SetupDefaults()
    expect(!SettingsStore(defaults: authorized).claimPermissionSetup(isBundled: true, alreadyAuthorized: true),
           "Already-authorized installations are left alone")
    expect(!SettingsStore(defaults: authorized).claimPermissionSetup(isBundled: true, alreadyAuthorized: false),
           "Revoking permission later does not start a prompt loop")
    let existing = SetupDefaults()
    SettingsStore(defaults: existing).update { $0.fineControl = true }
    let user = SettingsStore(defaults: existing)
    expect(!user.claimPermissionSetup(isBundled: true, alreadyAuthorized: false) && user.snapshot.fineControl,
           "Users with existing preferences keep them and are not interrupted")
}
checkPermissionSetup()
let previous = PreviousSettings()
var legacy = try JSONSerialization.jsonObject(with: data) as! [String: Any]
legacy.removeValue(forKey: "bottomPlaybackEnabled")
legacy.removeValue(forKey: "topPlaybackEnabled")
legacy["hudEnabled"] = true
legacy["freezeCursor"] = false
previous.stored = try JSONSerialization.data(withJSONObject: legacy)
expect(SettingsStore(defaults: previous).snapshot == options,
       "Obsolete preferences cannot restore system bars or disable pointer hold")
var oldColors = legacy["effects"] as! [String: Any]
oldColors.removeValue(forKey: "topPlayback")
oldColors["playback"] = ["red": 95, "green": 234, "blue": 121]
legacy["effects"] = oldColors
previous.stored = try JSONSerialization.data(withJSONObject: legacy)
let migratedColors = SettingsStore(defaults: previous).snapshot.effects
var expectedColors = options.effects
expectedColors.playback = EdgeTint(95, 234, 121)
expect(migratedColors == expectedColors && migratedColors.topPlayback == EdgeTint(182, 142, 255),
       "Existing playback colors stay on the bottom and the top defaults to lavender")
expectedColors.topPlayback = EdgeTint(132, 81, 196)
let separateColors = try JSONDecoder().decode(EdgeEffectSettings.self, from: JSONEncoder().encode(expectedColors))
expect(separateColors == expectedColors, "Independent edge colors persist")
expect([PlaybackAction.previous, .pictureInPicture, .next].allSatisfy {
    separateColors.playbackTint(for: $0) == expectedColors.topPlayback
}, "Every top action uses the top tint")
expect([PlaybackAction.backward, .toggle, .forward].allSatisfy {
    separateColors.playbackTint(for: $0) == expectedColors.playback
}, "Every bottom action uses the bottom tint")
oldColors.removeValue(forKey: "playback")
legacy["effects"] = oldColors
previous.stored = try JSONSerialization.data(withJSONObject: legacy)
expect(options.effects.playback == EdgeTint(255, 57, 150) && SettingsStore(defaults: previous).snapshot == options,
       "Existing color and style choices survive adding the pink playback tint")
legacy.removeValue(forKey: "effects")
previous.stored = try JSONSerialization.data(withJSONObject: legacy)
var migrated = options
migrated.effects = .init()
expect(SettingsStore(defaults: previous).snapshot == migrated, "Existing preferences survive a local update")
var invalid = options
invalid.effects.intensity = .nan
expect(invalid.validated().effects.intensity == 0.75, "Invalid effect intensity falls back safely")
invalid.effects.intensity = 12
expect(invalid.validated().effects.intensity == 1, "Effect intensity is bounded")

var effects = options.effects
expect(effects.resolvedStyle(reduceMotion: true) == .glow
       && effects.resolvedStyle(reduceMotion: false) == .sparks, "Reduce Motion uses a plain glow")
expect(effects.opacity(after: 0) == 0.55 && effects.opacity(after: 0.4) < 0.55
       && effects.opacity(after: 0.4) > 0 && effects.opacity(after: 0.63) == 0,
       "Idle effect fades out without needing a finger-up event")
effects.style = .off
expect(effects.resolvedStyle(reduceMotion: true) == .off && effects.opacity(after: 0) == 0,
       "Off stays off with Reduce Motion")

// Draw into a transparent buffer. This never opens an on-screen window.
func pixels(_ style: EdgeEffectStyle, at time: Double) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: 128 * 340 * 4)
    bytes.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: 128, height: 340,
                                bitsPerComponent: 8, bytesPerRow: 128 * 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: 0, y: 170)
        EdgeEffectRenderer.draw(in: context, style: style, tint: effects.volume,
                                time: time, opacity: effects.intensity)
    }
    return bytes
}
let glow = pixels(.glow, at: 0)
let ripple = pixels(.ripple, at: 0)
let sparks = pixels(.sparks, at: 0)
expect(pixels(.off, at: 0).allSatisfy { $0 == 0 }, "Off leaves a transparent surface")
expect(glow.contains { $0 > 0 } && glow == pixels(.glow, at: 0.2), "Glow is visible and steady")
expect(ripple != glow && ripple != pixels(.ripple, at: 0.2), "Ripple rings animate")
expect(sparks != glow && sparks != ripple && sparks != pixels(.sparks, at: 0.2), "Sparks animate independently")

func tap(_ n: Int) -> [TapRecognition] {
    let recognizer = ThreeFingerTapRecognizer()
    var results: [TapRecognition] = []
    for index in 0...2 {
        let t = 10 + 0.05 * Double(index)
        let phase: TouchPhase = [.began, .stationary, .ended][index]
        let touches = (1...n).map { i in
            TrackpadTouch(id: Int32(i), x: 0.1 + Double(i) * 0.2, y: 0.5,
                          phase: phase, timestamp: t)
        }
        results += recognizer.process(TrackpadFrame(deviceID: "test", timestamp: t,
                                                     touches: touches), sliderGestureActive: false)
    }
    return results
}
expect(tap(3) == [.middleClick], "Three-finger tap recognition without posting a click")
expect(tap(2).isEmpty, "Two-finger tap ignored")
print("\(count) checks passed.")
