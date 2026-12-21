import CoreGraphics
import Foundation

/// One drawing routine for the small samples in Settings and the live effect.
/// Coordinates are relative to the edge, with positive x pointing inward.
package enum EdgeEffectRenderer {
    static let width: CGFloat = 128

    /// AppKit's non-flipped coordinates run from the bottom up.
    package static func position(for level: Double, height: CGFloat) -> CGFloat {
        clamp01(level) * height
    }

    package static func draw(in context: CGContext, style: EdgeEffectStyle, tint: EdgeTint,
                             time: Double, opacity: Double) {
        guard style != .off, opacity > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }

        let color = CGColor(srgbRed: Double(tint.red) / 255, green: Double(tint.green) / 255,
                            blue: Double(tint.blue) / 255, alpha: 1)
        let white = CGColor(gray: 1, alpha: 1)
        func bloom(_ shade: CGColor, _ width: CGFloat, _ height: CGFloat, alpha: Double) {
            let stops = [1.0, 0.42, 0.1, 0].map { shade.copy(alpha: $0 * alpha * opacity)! }
            guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                            colors: stops as CFArray, locations: [0, 0.25, 0.6, 1]) else { return }
            context.saveGState()
            context.scaleBy(x: width, y: height)
            context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0,
                                       endCenter: .zero, endRadius: 1, options: [])
            context.restoreGState()
        }

        let glow = style == .glow
        bloom(color, glow ? 93 : 68, glow ? 166 : 105, alpha: 0.88)
        bloom(color, 23, glow ? 119 : 80, alpha: 1)
        bloom(white, 4.5, glow ? 85 : 46, alpha: 0.98)
        bloom(white, 13, 17, alpha: 0.78)

        switch style {
        case .ripple:
            context.setShadow(offset: .zero, blur: 5, color: color)
            for wave in 0..<3 {
                let t = (time * 1.14 + Double(wave) / 3).truncatingRemainder(dividingBy: 1)
                let r = 7 + 111 * t
                let arc = CGRect(x: -r, y: -1.32 * r, width: 2 * r, height: 2.64 * r)
                context.setAlpha(opacity * pow(1 - t, 1.45))
                context.setStrokeColor(color)
                context.setLineWidth(3.8 - t * 2.5)
                context.strokeEllipse(in: arc)
                context.setStrokeColor(white)
                context.setLineWidth(1.15 - t)
                context.strokeEllipse(in: arc)
            }
        case .sparks:
            // A deterministic fan. Each spark has its own flight time and
            // direction, so successive frames never re-randomise its path.
            context.setLineCap(.round)
            context.setShadow(offset: .zero, blur: 3, color: color)
            for index in 0..<32 {
                let seed = Double(index + 1)
                let angle = 1.15 * sin(seed * 8.71)
                let t = (time * (1.5 + 0.55 * cos(seed)) + seed * 0.618)
                    .truncatingRemainder(dividingBy: 1)
                let distance = (82 + 32 * cos(7.93 * seed)) * (2 * t - t * t)
                let x = cos(angle) * distance
                let y = sin(angle) * distance * 1.27 - 18 * t * t
                let size = (1.8 + cos(seed * 5)) * (1 - 0.65 * t)
                context.setAlpha(opacity * (1 - t * t))
                context.setStrokeColor(color)
                context.setLineWidth(size * 1.7)
                context.move(to: CGPoint(x: x * 0.87, y: y * 0.87))
                context.addLine(to: CGPoint(x: x, y: y))
                context.strokePath()
                context.setFillColor(white)
                context.fillEllipse(in: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size))
            }
        case .glow, .off: break
        }
    }
}
