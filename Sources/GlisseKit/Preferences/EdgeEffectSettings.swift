import Foundation

public enum EdgeEffectStyle: String, Codable, Sendable, CaseIterable {
    case off, glow, ripple, sparks

    public var title: String { rawValue.capitalized }
}

/// Store sRGB bytes so preferences can be read on the gesture queue without AppKit.
public struct EdgeTint: Codable, Equatable, Sendable {
    public let red, green, blue: UInt8

    public init(_ red: UInt8, _ green: UInt8, _ blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public struct EdgeEffectSettings: Codable, Equatable, Sendable {
    public var style: EdgeEffectStyle = .glow
    public var brightness = EdgeTint(255, 157, 40)
    public var volume = EdgeTint(37, 203, 255)
    public var intensity = 0.75

    public init() {}

    func tint(for assignment: EdgeAssignment) -> EdgeTint? {
        switch assignment {
        case .brightness: return brightness
        case .volume: return volume
        case .none: return nil
        }
    }

    package func resolvedStyle(reduceMotion: Bool) -> EdgeEffectStyle {
        reduceMotion && style != .off ? .glow : style
    }

    /// Time since the last adjustment. A missing finger-up event must not leave
    /// a window or animation running indefinitely.
    package func opacity(after age: TimeInterval) -> Double {
        guard style != .off else { return 0 }
        let t = min(1, max(0, (age - 0.16) / 0.46))
        return intensity * (1 - t * t * (3 - 2 * t))
    }
}
