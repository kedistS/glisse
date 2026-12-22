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
    public var topPlayback = EdgeTint(182, 142, 255)
    public var playback = EdgeTint(255, 57, 150)
    public var intensity = 0.75

    public init() {}

    // Keep the old playback key for the bottom edge so custom colors survive updates.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        style = try values.decodeIfPresent(EdgeEffectStyle.self, forKey: .style) ?? style
        brightness = try values.decodeIfPresent(EdgeTint.self, forKey: .brightness) ?? brightness
        volume = try values.decodeIfPresent(EdgeTint.self, forKey: .volume) ?? volume
        topPlayback = try values.decodeIfPresent(EdgeTint.self, forKey: .topPlayback) ?? topPlayback
        playback = try values.decodeIfPresent(EdgeTint.self, forKey: .playback) ?? playback
        intensity = try values.decodeIfPresent(Double.self, forKey: .intensity) ?? intensity
    }

    func tint(for assignment: EdgeAssignment) -> EdgeTint? {
        switch assignment {
        case .brightness: return brightness
        case .volume: return volume
        case .none: return nil
        }
    }

    package func playbackTint(for action: PlaybackAction) -> EdgeTint {
        action.isTop ? topPlayback : playback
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
