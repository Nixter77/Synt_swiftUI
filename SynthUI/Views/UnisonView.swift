//
//  UnisonView.swift
//  Synt_swiftUI
//

import SwiftUI
import SynthCore

struct UnisonView: View {
    @Environment(\.theme) private var theme
    @Binding var preset: SynthPreset
    @State private var macroBank: Int = 0
    /// SYNT_17 R14-8: controller's master (ch1/ch16) bend range, runtime only. nil = none received.
    var controllerMasterBendRange: Float? = nil
    /// SYNT_18 R15-8: controller override summary + reset (standalone; the AU view has no engine).
    var controllerOverrideSummary: String? = nil
    var onResetControllerOverrides: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                AppleSectionHeader(title: "UNISON", accent: theme.aFilter, icon: "person.3.fill")
                Spacer(minLength: 4)

                Menu {
                    Picker("Voice Mode", selection: $preset.voiceMode) {
                        ForEach(VoiceMode.allCases, id: \.self) { v in
                            Text(v.rawValue).tag(v)
                        }
                    }
                } label: {
                    Text(preset.voiceMode.rawValue.uppercased())
                        .font(theme.monoFont(size: 9, weight: .bold))
                        .foregroundColor(preset.voiceMode == .poly ? theme.textFaint : theme.accent)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(preset.voiceMode == .poly ? theme.tile : theme.accent.opacity(0.18)))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(preset.voiceMode == .poly ? theme.border : theme.accent, lineWidth: 0.5))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Voice Mode: Poly, Mono, Legato")

                Menu {
                    Picker("Chord Mode", selection: $preset.chordMode) {
                        ForEach(ChordMode.allCases, id: \.self) { c in
                            Text(c.rawValue).tag(c)
                        }
                    }
                } label: {
                    Text(preset.chordMode == .off ? "CHORD" : preset.chordMode.rawValue.uppercased())
                        .font(theme.monoFont(size: 9, weight: .bold))
                        .foregroundColor(preset.chordMode == .off ? theme.textFaint : theme.accent)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(preset.chordMode == .off ? theme.tile : theme.accent.opacity(0.18)))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(preset.chordMode == .off ? theme.border : theme.accent, lineWidth: 0.5))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Chord Memory Mode: Octave, Fifth, Minor, Major, Sus4")

                Menu {
                    Picker("Arp Mode", selection: $preset.arpMode) {
                        ForEach(ArpeggiatorMode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    Picker("Arp Rate", selection: $preset.arpRate) {
                        ForEach(TimeDivision.allCases, id: \.self) { d in
                            Text(d.rawValue).tag(d)
                        }
                    }
                    Picker("Octaves", selection: $preset.arpOctaves) {
                        ForEach(1...3, id: \.self) { o in
                            Text("\(o) Oct").tag(o)
                        }
                    }
                    Toggle("Latch (Hold)", isOn: $preset.arpLatch)
                    Divider()
                    Menu("Gate (\(Int((preset.arpGateLength * 100).rounded()))%)") {
                        Button("25% (Staccato)") { preset.arpGateLength = 0.25 }
                        Button("50% (Short)") { preset.arpGateLength = 0.50 }
                        Button("75% (Medium)") { preset.arpGateLength = 0.75 }
                        Button("80% (Default)") { preset.arpGateLength = 0.80 }
                        Button("90% (Long)") { preset.arpGateLength = 0.90 }
                        Button("100% (Legato)") { preset.arpGateLength = 1.00 }
                    }
                    Menu("Swing (\(Int((preset.arpSwing * 100).rounded()))%)") {
                        Button("0% (Straight)") { preset.arpSwing = 0.0 }
                        Button("15% (Light)") { preset.arpSwing = 0.15 }
                        Button("30% (Medium)") { preset.arpSwing = 0.30 }
                        Button("50% (Groove)") { preset.arpSwing = 0.50 }
                        Button("66% (Triplet)") { preset.arpSwing = 0.66 }
                        Button("75% (Hard)") { preset.arpSwing = 0.75 }
                    }
                } label: {
                    let swingTag = preset.arpSwing > 0.01 ? " S:\(Int((preset.arpSwing * 100).rounded()))%" : ""
                    let gateTag = abs(preset.arpGateLength - 0.8) > 0.01 ? " G:\(Int((preset.arpGateLength * 100).rounded()))%" : ""
                    Text(preset.arpMode == .off ? "ARP OFF" : "ARP \(preset.arpMode.rawValue.uppercased()) \(preset.arpRate.rawValue) \(preset.arpOctaves)x\(gateTag)\(swingTag)")
                        .font(theme.monoFont(size: 9, weight: .bold))
                        .foregroundColor(preset.arpMode == .off ? theme.textFaint : theme.accent)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(preset.arpMode == .off ? theme.tile : theme.accent.opacity(0.18)))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(preset.arpMode == .off ? theme.border : theme.accent, lineWidth: 0.5))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Arpeggiator Mode, Rate, Octaves, Gate Length & Swing Groove")

                Menu {
                    Toggle("MPE Enabled", isOn: $preset.mpeEnabled)
                    Divider()
                    Picker("MPE Zone", selection: $preset.mpeZone) {
                        Text("Lower Zone (Ch 1)").tag(MPEZone.lower)
                        Text("Upper Zone (Ch 16)").tag(MPEZone.upper)
                    }
                    Menu("Bend Range: \(Int(preset.mpePitchBendRange)) st") {
                        Button("12 st") { preset.mpePitchBendRange = 12 }
                        Button("24 st") { preset.mpePitchBendRange = 24 }
                        Button("48 st (Default)") { preset.mpePitchBendRange = 48 }
                        Button("96 st") { preset.mpePitchBendRange = 96 }
                    }
                    Menu("Member Channels: \(preset.mpeMemberChannelCount)") {
                        ForEach(1...15, id: \.self) { c in
                            Button("\(c) channels") { preset.mpeMemberChannelCount = c }
                        }
                    }
                    if let label = MPEControllerOverride.masterBendLabel(controllerMasterBendRange) {
                        Text(label)
                    }
                    if let summary = controllerOverrideSummary {
                        Text(summary)
                        if let reset = onResetControllerOverrides {
                            Button("Reset to My Settings") { reset() }
                        }
                    }
                    Divider()
                    Menu("MPE Presets") {
                        ForEach(SynthPreset.mpeFactoryPresets) { mpeP in
                            Button(mpeP.name) {
                                preset = mpeP
                            }
                        }
                    }
                } label: {
                    Text(preset.mpeEnabled ? "MPE ON (\(Int(preset.mpePitchBendRange))st)" : "MPE")
                        .font(theme.monoFont(size: 9, weight: .bold))
                        .foregroundColor(preset.mpeEnabled ? theme.accent : theme.textFaint)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(preset.mpeEnabled ? theme.accent.opacity(0.18) : theme.tile))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(preset.mpeEnabled ? theme.accent : theme.border, lineWidth: 0.5))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityIdentifier("mpeSettingsMenu")
                .help("MPE Configuration: On/Off, Pitch Bend Range, Zone, Member Channels")
            }
            .padding(.horizontal, 4)

            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    VStack(spacing: 4) {
                        Text("Voices")
                            .themeCaption(theme, size: 9)
                            .foregroundColor(theme.textDim)
                            .lineLimit(1)

                        StepperField(value: $preset.unisonVoices, range: 1...7)
                    }

                    KnobView(value: $preset.unisonDetune, range: 0...50, label: "Detune", format: "%.1f", target: .unisonDetune, defaultValue: 0)
                    KnobView(value: $preset.unisonSpread, range: 0...1, label: "Spread", target: .unisonSpread, defaultValue: 0)
                    KnobView(value: $preset.analogDrift, range: 0...1, label: "Drift", format: "%.0f%%", target: .analogDrift, defaultValue: 0)
                    KnobView(value: $preset.portamento, range: 0...1.0, label: "Glide", format: "%.2fs", target: .portamento, defaultValue: 0)
                }

                UnisonSpreadVisualizer(
                    voices: preset.unisonVoices,
                    detune: preset.unisonDetune,
                    spread: preset.unisonSpread
                )
                .frame(height: 10)

                HStack(spacing: 6) {
                    Text("Poly")
                        .themeCaption(theme, size: 9)
                        .foregroundColor(theme.textDim)
                        .lineLimit(1)
                    StepperField(value: $preset.polyphonyLimit, range: 1...AudioEngine.maxVoices)
                        .accessibilityIdentifier("polyphonyLimit")
                    Spacer(minLength: 4)
                    ThemeSegmented(
                        options: [
                            (value: 0, title: "1-2"),
                            (value: 1, title: "3-4"),
                            (value: 2, title: "5-6"),
                            (value: 3, title: "7-8")
                        ],
                        selection: $macroBank,
                        accent: theme.aFilter
                    )
                    .frame(width: 136)
                    .accessibilityIdentifier("macroBankPicker")
                }
                switch macroBank {
                case 1:
                    macroPad(x: $preset.macro3, y: $preset.macro4, labelX: "M3", labelY: "M4")
                case 2:
                    macroPad(x: $preset.macro5, y: $preset.macro6, labelX: "M5", labelY: "M6")
                case 3:
                    macroPad(x: $preset.macro7, y: $preset.macro8, labelX: "M7", labelY: "M8")
                default:
                    macroPad(x: $preset.macro1, y: $preset.macro2, labelX: "M1", labelY: "M2")
                }
            }
            .padding(4)
            .appleInset(cornerRadius: 10)
        }
        .padding(6)
        .appleCard(cornerRadius: theme.rCard, accent: theme.aFilter)
    }

    private func macroPad(x: Binding<Float>, y: Binding<Float>, labelX: String, labelY: String) -> some View {
        MacroXYPad(macro1: x, macro2: y, labelX: labelX, labelY: labelY)
            .overlay(alignment: .bottom) {
                HStack {
                    Text(String(format: "%@ %+.2f", labelX, x.wrappedValue))
                    Spacer()
                    Text(String(format: "%@ %+.2f", labelY, y.wrappedValue))
                }
                .font(theme.monoFont(size: 8, weight: .medium))
                .foregroundColor(theme.textDim)
                .padding(.horizontal, 5)
                .padding(.bottom, 3)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}

struct UnisonSpreadVisualizer: View {
    @Environment(\.theme) private var theme
    let voices: Int
    let detune: Float
    let spread: Float

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 4, h > 2 else { return }

            let midX = w * 0.5
            var centerTick = Path()
            centerTick.move(to: CGPoint(x: midX, y: 1))
            centerTick.addLine(to: CGPoint(x: midX, y: h - 1))
            context.stroke(centerTick, with: .color(theme.border.opacity(0.45)), lineWidth: 0.75)

            let count = max(1, min(7, voices))
            let clampedSpread = CGFloat(max(0, min(1, spread)))
            let clampedDetune = CGFloat(max(0, min(50, detune)) / 50.0)

            if count == 1 {
                var line = Path()
                line.move(to: CGPoint(x: midX, y: h - 1.5))
                line.addLine(to: CGPoint(x: midX, y: 2.0))
                context.stroke(line, with: .color(theme.aFilter), lineWidth: 1.5)
                context.fill(
                    Path(ellipseIn: CGRect(x: midX - 1.5, y: 1.0, width: 3, height: 3)),
                    with: .color(theme.accent)
                )
                return
            }

            let maxBaseHalf = w * 0.38
            let maxFanOffset = w * 0.08 + 3.0
            for i in 0..<count {
                let u = CGFloat(Float(i) / Float(count - 1) * 2.0 - 1.0)
                let baseX = max(3, min(w - 3, midX + u * clampedSpread * maxBaseHalf))
                let topX = max(3, min(w - 3, baseX + u * clampedDetune * maxFanOffset))

                var voicePath = Path()
                voicePath.move(to: CGPoint(x: baseX, y: h - 1.5))
                voicePath.addLine(to: CGPoint(x: topX, y: 2.0))
                context.stroke(
                    voicePath,
                    with: .color(theme.aFilter.opacity(0.85)),
                    style: StrokeStyle(lineWidth: 1.25, lineCap: .round)
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: topX - 1.25, y: 1.0, width: 2.5, height: 2.5)),
                    with: .color(theme.accent)
                )
            }
        }
        .background(RoundedRectangle(cornerRadius: 3).fill(theme.scopeBg))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(theme.border.opacity(0.6), lineWidth: 0.5))
    }
}
