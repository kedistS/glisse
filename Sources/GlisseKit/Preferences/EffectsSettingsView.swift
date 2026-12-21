import SwiftUI

struct EffectsSettingsView: View {
    @Binding var effects: EdgeEffectSettings
    let preview: (EdgeAssignment) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 10) {
                ForEach(EdgeEffectStyle.allCases, id: \.self) { style in
                    styleButton(style)
                }
            }

            VStack(spacing: 12) {
                colorRow(.brightness, icon: "sun.max.fill", tint: $effects.brightness)
                Divider()
                colorRow(.volume, icon: "speaker.wave.2.fill", tint: $effects.volume)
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
            .padding(15)
            .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 13))
            .disabled(effects.style == .off)

            HStack {
                Text(reduceMotion
                     ? "Reduce Motion is on. A simple glow marks the level."
                     : "Previews leave volume and brightness unchanged.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Reset Effects") { effects = EdgeEffectSettings() }
                    .disabled(effects == EdgeEffectSettings())
            }
        }
        .padding(20)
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

    private func colorRow(_ assignment: EdgeAssignment, icon: String,
                          tint: Binding<EdgeTint>) -> some View {
        HStack {
            Image(systemName: icon)
                .foregroundStyle(tint.wrappedValue.color)
                .frame(width: 22)
            Text(assignment.displayName)
            Spacer()
            ColorPicker("\(assignment.displayName) color", selection: tint.colorBinding, supportsOpacity: false)
                .labelsHidden()
            Button { preview(assignment) } label: {
                Label("Preview", systemImage: "play.fill")
            }
            .accessibilityLabel("Preview \(assignment.displayName.lowercased()) effect")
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
