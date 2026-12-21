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
let previous = PreviousSettings()
var legacy = try JSONSerialization.jsonObject(with: data) as! [String: Any]
legacy["hudEnabled"] = true
legacy["freezeCursor"] = false
previous.stored = try JSONSerialization.data(withJSONObject: legacy)
expect(SettingsStore(defaults: previous).snapshot == options,
       "Obsolete preferences cannot restore system bars or disable pointer hold")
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
