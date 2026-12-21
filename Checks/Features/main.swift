// Synthetic input only. Never posts keys or clicks, moves the pointer,
// changes hardware settings, or asks for Accessibility.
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
var options = AppSettings.default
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
options.freezeCursor = true
options.launchAtLogin = true
options.hapticStrength = .strong
options.hudEnabled = true
options.externalDDCEnabled = true
let data = try JSONEncoder().encode(options)
let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
expect(decoded == options, "Settings round trip in memory")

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
