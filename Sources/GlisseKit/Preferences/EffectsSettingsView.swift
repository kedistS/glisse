import SwiftUI

struct EffectsSettingsView: View {
    @Binding var effects: EdgeEffectSettings
    let previewTop: () -> Void
    let previewPlayback: () -> Void
    let preview: (EdgeAssignment) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ForEach(EdgeEffectStyle.allCases, id: \.self) { style in
                    styleButton(style)
                }
            }

            VStack(spacing: 6) {
                colorRow("Brightness", icon: "sun.max.fill", tint: $effects.brightness) { preview(.brightness) }
                Divider()
                colorRow("Volume", icon: "speaker.wave.2.fill", tint: $effects.volume) { preview(.volume) }
                Divider()
                colorRow("Top edge", icon: "pip.enter", tint: $effects.topPlayback, action: previewTop)
                Divider()
                colorRow("Bottom edge", icon: "playpause.fill", tint: $effects.playback, action: previewPlayback)
                Divider()
                HStack {
                    Text("Intensity")
                    Slider(value: $effects.intensity, in: 0.1...1, step: 0.05)
                        .accessibilityLabel("Effect intensity")
                    Text(effects.intensity, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 11)
            .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 13))
            .disabled(effects.style == .off)

            HStack {
                Text(reduceMotion
                     ? "Reduce Motion is on. A simple glow marks the level."
                     : "Previews only show the lights.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Reset Effects") { effects = EdgeEffectSettings() }
                    .disabled(effects == EdgeEffectSettings())
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func styleButton(_ style: EdgeEffectStyle) -> some View {
        let selected = effects.style == style
        return Button {
            effects.style = style
        } label: {
            VStack(spacing: 7) {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.11, green: 0.13, blue: 0.20),
                                            Color(red: 0.035, green: 0.04, blue: 0.075)],
                                   startPoint: .top, endPoint: .bottom)
                    if style == .off {
                        Image(systemName: "circle.slash").font(.title2).foregroundStyle(.white.opacity(0.62))
                    } else {
                        Canvas { context, size in
                            context.withCGContext { cg in
                                for right in [false, true] {
                                    cg.saveGState()
                                    cg.translateBy(x: right ? size.width : 0, y: size.height / 2)
                                    cg.scaleBy(x: right ? -0.45 : 0.45, y: -0.32)
                                    EdgeEffectRenderer.draw(in: cg, style: style,
                                        tint: right ? effects.volume : effects.brightness,
                                        time: 0.12, opacity: effects.intensity)
                                    cg.restoreGState()
                                }
                                for top in [true, false] {
                                    cg.saveGState()
                                    cg.translateBy(x: size.width / 2, y: top ? 0 : size.height)
                                    cg.rotate(by: top ? .pi / 2 : -.pi / 2)
                                    cg.scaleBy(x: 0.33, y: 0.30)
                                    EdgeEffectRenderer.draw(in: cg, style: style,
                                        tint: top ? effects.topPlayback : effects.playback,
                                        time: 0.12, opacity: effects.intensity)
                                    cg.restoreGState()
                                }
                            }
                        }
                    }
                }
                .frame(height: 74)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .inset(by: -2)
                        .stroke(selected ? Color.accentColor : .clear, lineWidth: 2.5)
                }
                Text(style.title).fontWeight(selected ? .semibold : .regular)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func colorRow(_ title: String, icon: String,
                          tint: Binding<EdgeTint>, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: icon)
                .foregroundStyle(tint.wrappedValue.color)
                .frame(width: 22)
            Text(title)
            Spacer()
            ColorPicker("\(title) color", selection: tint.colorBinding, supportsOpacity: false)
                .labelsHidden()
            Button(action: action) {
                Label("Preview", systemImage: "play.fill")
            }
            .accessibilityLabel("Preview \(title.lowercased()) effect")
        }
    }
}

private extension EdgeTint {
    var color: Color {
        Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
    }
}

private extension Binding where Value == EdgeTint {
    var colorBinding: Binding<Color> {
        Binding<Color>(get: { wrappedValue.color }, set: { value in
            guard let rgb = NSColor(value).usingColorSpace(.sRGB) else { return }
            func byte(_ channel: CGFloat) -> UInt8 {
                UInt8(clamping: Int((channel * 255).rounded()))
            }
            wrappedValue = EdgeTint(byte(rgb.redComponent), byte(rgb.greenComponent), byte(rgb.blueComponent))
        })
    }
}
