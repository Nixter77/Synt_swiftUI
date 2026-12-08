//
//  OscilloscopeView.swift
//  Synt_swiftUI
//

import SwiftUI
import SynthCore
import Accelerate

public enum OutputVisualizerMode: String, CaseIterable, Sendable {
    case scope = "SCOPE"
    case spectrum = "SPEC"
}

public final class OutputSpectrumCalculator: @unchecked Sendable {
    public static let shared = OutputSpectrumCalculator()
    private let n = 512
    private let log2n: vDSP_Length
    private let fftSetup: FFTSetup?
    private let window: [Float]
    private let lock = NSLock()
    private var windowed: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var magsSq: [Float]
    private var result: [Float]

    public init() {
        let size = 512
        log2n = vDSP_Length(log2(Double(size)))
        fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
        window = (0..<size).map {
            Float(0.5 * (1.0 - cos(2.0 * Double.pi * Double($0) / Double(size - 1))))
        }
        windowed = [Float](repeating: 0, count: size)
        real = [Float](repeating: 0, count: size)
        imag = [Float](repeating: 0, count: size)
        magsSq = [Float](repeating: 0, count: size / 2)
        result = [Float](repeating: 0, count: size / 2)
    }

    deinit {
        if let fftSetup {
            vDSP_destroy_fftsetup(fftSetup)
        }
    }

    public func computeMagnitudes(from buffer: [Float]) -> [Float] {
        guard let fftSetup, buffer.count >= n else { return [] }
        lock.lock()
        defer { lock.unlock() }

        let count = vDSP_Length(n)
        let halfN = n / 2
        let halfLen = vDSP_Length(halfN)
        buffer.withUnsafeBufferPointer { bBuf in
            window.withUnsafeBufferPointer { wBuf in
                windowed.withUnsafeMutableBufferPointer { winBuf in
                    guard let bPtr = bBuf.baseAddress,
                          let wPtr = wBuf.baseAddress,
                          let winPtr = winBuf.baseAddress else { return }
                    vDSP_vmul(bPtr, 1, wPtr, 1, winPtr, 1, count)
                }
            }
        }
        windowed.withUnsafeBufferPointer { winBuf in
            real.withUnsafeMutableBufferPointer { rBuf in
                guard let winPtr = winBuf.baseAddress,
                      let rPtr = rBuf.baseAddress else { return }
                rPtr.update(from: winPtr, count: n)
            }
        }

        real.withUnsafeMutableBufferPointer { rBuf in
            imag.withUnsafeMutableBufferPointer { iBuf in
                magsSq.withUnsafeMutableBufferPointer { sqBuf in
                    result.withUnsafeMutableBufferPointer { resBuf in
                        guard let rPtr = rBuf.baseAddress,
                              let iPtr = iBuf.baseAddress,
                              let sqPtr = sqBuf.baseAddress,
                              let resPtr = resBuf.baseAddress else { return }
                        vDSP_vclr(iPtr, 1, count)
                        var split = DSPSplitComplex(realp: rPtr, imagp: iPtr)
                        vDSP_fft_zip(fftSetup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))

                        // Vectorized magnitude^2 -> dB (0...1 over -60...0 dBFS).
                        vDSP_zvmags(&split, 1, sqPtr, 1, halfLen)
                        var normDiv = Float(halfN * halfN)
                        vDSP_vsdiv(sqPtr, 1, &normDiv, sqPtr, 1, halfLen)
                        var floorVal: Float = 1.0e-6
                        vDSP_vthr(sqPtr, 1, &floorVal, sqPtr, 1, halfLen)
                        var ref: Float = 1.0
                        // flag 0 = power (10 * log10(mag^2) == 20 * log10(mag))
                        vDSP_vdbcon(sqPtr, 1, &ref, resPtr, 1, halfLen, 0)
                        var add60: Float = 60.0
                        vDSP_vsadd(resPtr, 1, &add60, resPtr, 1, halfLen)
                        var inv60: Float = 1.0 / 60.0
                        vDSP_vsmul(resPtr, 1, &inv60, resPtr, 1, halfLen)
                        var lo: Float = 0.0
                        var hi: Float = 1.0
                        vDSP_vclip(resPtr, 1, &lo, &hi, resPtr, 1, halfLen)
                        for k in 0..<halfN where !resPtr[k].isFinite {
                            resPtr[k] = 0
                        }
                    }
                }
            }
        }
        return result
    }
}

private final class ScopeScratchBuffers: ObservableObject {
    var mono = [Float](repeating: 0, count: 512)
    var left = [Float](repeating: 0, count: 512)
    var right = [Float](repeating: 0, count: 512)
}

private struct BandMappingCacheKey: Hashable {
    let fftSize: Int
    let bandCount: Int
    let sampleRateInt: Int
}

private struct BandMappingEntry {
    let isRange: Bool
    let lo: Int
    let hi: Int
    let frac: Float
}

private final class SpectrumBandCache: @unchecked Sendable {
    static let shared = SpectrumBandCache()
    private let lock = NSLock()
    private var entries: [BandMappingCacheKey: [BandMappingEntry]] = [:]

    func mapping(fftSize: Int, maxBin: Int, bandCount: Int, sampleRate: Float) -> [BandMappingEntry] {
        let sr = max(8_000, min(192_000, sampleRate.isFinite ? sampleRate : 44_100))
        let key = BandMappingCacheKey(fftSize: fftSize, bandCount: bandCount, sampleRateInt: Int(sr.rounded()))
        lock.lock()
        if let cached = entries[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let binHz = sr / Float(fftSize)
        let denom = Float(bandCount - 1)
        let built: [BandMappingEntry] = (0..<bandCount).map { b in
            let frac = Float(b) / denom
            let freq = 40.0 * powf(400.0, frac)
            let halfStep = 0.5 / denom
            let fLow = 40.0 * powf(400.0, frac - halfStep)
            let fHigh = 40.0 * powf(400.0, frac + halfStep)

            let binLow = Int(ceil(fLow / binHz))
            let binHigh = Int(floor(fHigh / binHz))
            if binHigh >= binLow {
                let lo = max(1, min(maxBin, binLow))
                let hi = max(lo, min(maxBin, binHigh))
                return BandMappingEntry(isRange: true, lo: lo, hi: hi, frac: 0)
            } else {
                let centerBin = freq / binHz
                let lo = max(1, min(maxBin, Int(floor(centerBin))))
                let hi = max(1, min(maxBin, Int(ceil(centerBin))))
                let t = max(0, min(1, centerBin - Float(Int(floor(centerBin)))))
                return BandMappingEntry(isRange: false, lo: lo, hi: hi, frac: t)
            }
        }
        lock.lock()
        if entries.count > 16 { entries.removeAll(keepingCapacity: true) }
        entries[key] = built
        lock.unlock()
        return built
    }
}

public enum ScopeDisplayMode: String, CaseIterable, Sendable {
    case wave = "WAVE"
    case fft = "FFT"
    case phase = "PHASE"

    mutating func cycle() {
        switch self {
        case .wave: self = .fft
        case .fft: self = .phase
        case .phase: self = .wave
        }
    }
}

struct OscilloscopeView: View {
    @Environment(\.theme) private var theme
    var metering: AtomicMeteringState
    var lineColor: Color? = nil
    var lineWidth: CGFloat = 2.0
    /// Engine stopped: freeze the last frame instead of redrawing at 30 Hz.
    var isRunning: Bool = true
    @State private var displayMode: ScopeDisplayMode = .wave
    @StateObject private var scratch = ScopeScratchBuffers()

    static func risingZeroCrossingIndex(in data: [Float], maxSearch: Int) -> Int {
        let limit = min(maxSearch, data.count - 1)
        guard limit > 0 else { return 0 }
        for i in 0..<limit {
            if data[i] <= 0 && data[i + 1] > 0 {
                return i
            }
        }
        return 0
    }

    /// Maps FFT magnitudes (0...1 per bin from `OutputSpectrumCalculator`) onto `bandCount` logarithmic bands (40 Hz..16 kHz).
    static func spectrumBands(from magnitudes: [Float], bandCount: Int = 32, sampleRate: Float = 44_100.0) -> [Float] {
        guard !magnitudes.isEmpty, bandCount > 1 else { return [] }
        let fftSize = magnitudes.count * 2
        let maxBin = magnitudes.count - 1
        let mapping = SpectrumBandCache.shared.mapping(
            fftSize: fftSize,
            maxBin: maxBin,
            bandCount: bandCount,
            sampleRate: sampleRate
        )

        return mapping.map { entry in
            if entry.isRange {
                var peak: Float = 0
                for k in entry.lo...entry.hi {
                    let v = magnitudes[k]
                    if v.isFinite && v > peak { peak = v }
                }
                return max(0, min(1, peak))
            } else {
                let vLo = magnitudes[entry.lo].isFinite ? magnitudes[entry.lo] : 0
                let vHi = magnitudes[entry.hi].isFinite ? magnitudes[entry.hi] : 0
                let interp = entry.lo == entry.hi ? vLo : vLo + (vHi - vLo) * entry.frac
                return max(0, min(1, interp))
            }
        }
    }

    /// Normalized 45°-rotated Mid/Side goniometer coordinate in `[-1, 1]`:
    /// `L == R` maps vertically along the Mid axis (`x = 0, y = L`);
    /// `L == -R` maps horizontally along the Side axis (`y = 0, x = -L`);
    /// pure Left maps toward top-left (`-x, +y`) and pure Right toward top-right (`+x, +y`).
    static func phaseScopeNormalized(left: Float, right: Float) -> CGPoint {
        let l = left.isFinite ? min(1.0, max(-1.0, Double(left))) : 0.0
        let r = right.isFinite ? min(1.0, max(-1.0, Double(right))) : 0.0
        return CGPoint(x: (r - l) * 0.5, y: (l + r) * 0.5)
    }

    /// Converts a stereo sample pair `(left, right)` into view-space coordinates for the rotated Mid/Side goniometer.
    static func phaseScopePoint(left: Float, right: Float, size: CGSize) -> CGPoint {
        let norm = phaseScopeNormalized(left: left, right: right)
        let midX = size.width * 0.5
        let midY = size.height * 0.5
        let scaleX = size.width * 0.44
        let scaleY = size.height * 0.44
        return CGPoint(x: midX + norm.x * scaleX, y: midY - norm.y * scaleY)
    }

    /// Computes Pearson phase correlation in `[-1, 1]` between `left` and `right` (`+1` mono/in-phase, `-1` out-of-phase).
    static func phaseCorrelation(left: [Float], right: [Float]) -> Float {
        let n = min(left.count, right.count)
        guard n > 0 else { return 0 }
        var sumLR: Double = 0
        var sumLL: Double = 0
        var sumRR: Double = 0
        for i in 0..<n {
            let l = left[i].isFinite ? Double(left[i]) : 0
            let r = right[i].isFinite ? Double(right[i]) : 0
            sumLR += l * r
            sumLL += l * l
            sumRR += r * r
        }
        let denom = sqrt(sumLL * sumRR)
        guard denom > 1.0e-12 else { return 0 }
        return Float(min(1.0, max(-1.0, sumLR / denom)))
    }

    /// Resolves stereo sample buffers and correlation for the phase scope, preferring live stereo data when available
    /// and falling back to the delayed mono scope buffer when no stereo scope frame has been published yet.
    static func resolvePhaseScopeInput(metering: AtomicMeteringState) -> (left: [Float], right: [Float], correlation: Float) {
        if metering.hasStereoScopeData {
            let stereo = metering.readStereoScopeBuffer()
            return (left: stereo.left, right: stereo.right, correlation: metering.getPhaseCorrelation())
        }
        let mono = metering.readScopeBuffer()
        let count = mono.count
        var rightFallback = [Float](repeating: 0, count: count)
        for i in 0..<count {
            rightFallback[i] = mono[(i + 64) % count]
        }
        return (left: mono, right: rightFallback, correlation: phaseCorrelation(left: mono, right: rightFallback))
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: theme.rSmall)
                .fill(theme.scopeBg)

            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isRunning)) { _ in
                Canvas { context, size in
                    let strokeColor = lineColor ?? theme.scopeLine

                    drawGraticule(context: &context, size: size)

                    switch displayMode {
                    case .wave:
                        metering.readScopeBuffer(into: &scratch.mono)
                        drawWaveform(data: scratch.mono, count: scratch.mono.count, strokeColor: strokeColor, context: &context, size: size)
                    case .fft:
                        metering.readScopeBuffer(into: &scratch.mono)
                        let sr = Float(metering.getSampleRate())
                        drawSpectrum(data: scratch.mono, count: scratch.mono.count, sampleRate: sr, strokeColor: strokeColor, context: &context, size: size)
                    case .phase:
                        if metering.hasStereoScopeData {
                            metering.readStereoScopeBuffer(left: &scratch.left, right: &scratch.right)
                            drawPhaseScope(
                                leftSamples: scratch.left,
                                rightSamples: scratch.right,
                                correlation: metering.getPhaseCorrelation(),
                                strokeColor: strokeColor,
                                context: &context,
                                size: size
                            )
                        } else {
                            let input = Self.resolvePhaseScopeInput(metering: metering)
                            drawPhaseScope(
                                leftSamples: input.left,
                                rightSamples: input.right,
                                correlation: input.correlation,
                                strokeColor: strokeColor,
                                context: &context,
                                size: size
                            )
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: theme.rSmall))
                .contentShape(Rectangle())
                .onTapGesture {
                    displayMode.cycle()
                }
            }

            VStack {
                HStack {
                    Spacer()
                    Button {
                        displayMode.cycle()
                    } label: {
                        Text(displayMode.rawValue)
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(theme.card.opacity(0.85))
                            .foregroundColor(lineColor ?? theme.scopeLine)
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(theme.border.opacity(0.65), lineWidth: 0.5))
                            .cornerRadius(3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("outputVisualizerMode")
                    .padding(4)
                }
                Spacer()
            }

            RoundedRectangle(cornerRadius: theme.rSmall)
                .stroke(theme.border, lineWidth: 1)
        }
    }

    private func drawGraticule(context: inout GraphicsContext, size: CGSize) {
        let gridColor = theme.border
        var gridPath = Path()
        for frac in [0.25, 0.75] as [CGFloat] {
            let y = size.height * frac
            gridPath.move(to: CGPoint(x: 0, y: y))
            gridPath.addLine(to: CGPoint(x: size.width, y: y))
        }
        for frac in [0.25, 0.75] as [CGFloat] {
            let x = size.width * frac
            gridPath.move(to: CGPoint(x: x, y: 0))
            gridPath.addLine(to: CGPoint(x: x, y: size.height))
        }
        context.stroke(gridPath, with: .color(gridColor.opacity(0.22)), lineWidth: 0.5)

        var axisPath = Path()
        let midY = size.height * 0.5
        let midX = size.width * 0.5
        axisPath.move(to: CGPoint(x: 0, y: midY))
        axisPath.addLine(to: CGPoint(x: size.width, y: midY))
        axisPath.move(to: CGPoint(x: midX, y: 0))
        axisPath.addLine(to: CGPoint(x: midX, y: size.height))
        context.stroke(axisPath, with: .color(gridColor.opacity(0.4)), lineWidth: 0.75)

        if displayMode == .phase {
            var diagPath = Path()
            diagPath.move(to: CGPoint(x: 0, y: size.height))
            diagPath.addLine(to: CGPoint(x: size.width, y: 0))
            diagPath.move(to: CGPoint(x: 0, y: 0))
            diagPath.addLine(to: CGPoint(x: size.width, y: size.height))
            context.stroke(
                diagPath,
                with: .color(gridColor.opacity(0.32)),
                style: StrokeStyle(lineWidth: 0.6, dash: [3, 3])
            )

            let labelColor = theme.textFaint.opacity(0.65)
            let labelFont = Font.system(size: 8, weight: .semibold, design: .monospaced)
            context.draw(Text("M").font(labelFont).foregroundColor(labelColor), at: CGPoint(x: midX + 6, y: 8))
            context.draw(Text("L").font(labelFont).foregroundColor(labelColor), at: CGPoint(x: 8, y: 9))
            context.draw(Text("R").font(labelFont).foregroundColor(labelColor), at: CGPoint(x: size.width - 8, y: 24))
        }
    }

    private func drawWaveform(
        data: [Float],
        count: Int,
        strokeColor: Color,
        context: inout GraphicsContext,
        size: CGSize
    ) {
        guard count > 1 else { return }

        let start = Self.risingZeroCrossingIndex(in: data, maxSearch: count / 2)
        let windowCount = max(2, count / 2)
        let end = min(count, start + windowCount)
        let visibleCount = end - start
        guard visibleCount > 1 else { return }

        let midY = size.height * 0.5
        let ampY = midY * 0.92
        let stepX = size.width / CGFloat(visibleCount - 1)
        var path = Path()
        var fillPath = Path()

        let firstSample = data[start].isFinite ? min(1.0, max(-1.0, CGFloat(data[start]))) : 0
        let firstPt = CGPoint(x: 0, y: midY - firstSample * ampY)
        path.move(to: firstPt)
        fillPath.move(to: CGPoint(x: 0, y: midY))
        fillPath.addLine(to: firstPt)

        for offset in 1..<visibleCount {
            let raw = data[start + offset]
            let sample = raw.isFinite ? min(1.0, max(-1.0, CGFloat(raw))) : 0
            let pt = CGPoint(x: CGFloat(offset) * stepX, y: midY - sample * ampY)
            path.addLine(to: pt)
            fillPath.addLine(to: pt)
        }
        fillPath.addLine(to: CGPoint(x: size.width, y: midY))
        fillPath.closeSubpath()

        context.fill(
            fillPath,
            with: .linearGradient(
                Gradient(colors: [
                    strokeColor.opacity(0.28),
                    strokeColor.opacity(0.03),
                    strokeColor.opacity(0.28)
                ]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: size.height)
            )
        )
        context.stroke(
            path,
            with: .color(strokeColor),
            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
        )
    }

    private func drawSpectrum(
        data: [Float],
        count: Int,
        sampleRate: Float,
        strokeColor: Color,
        context: inout GraphicsContext,
        size: CGSize
    ) {
        guard count > 1 else { return }
        let bandCount = 32
        let fftInput: [Float]
        if count >= 512 && !data.prefix(512).contains(where: { !$0.isFinite }) {
            fftInput = data
        } else {
            var buf = [Float](repeating: 0, count: 512)
            let copyCount = min(count, 512)
            for i in 0..<copyCount {
                let s = data[i]
                buf[i] = s.isFinite ? s : 0
            }
            fftInput = buf
        }

        let mags = OutputSpectrumCalculator.shared.computeMagnitudes(from: fftInput)
        let bands = Self.spectrumBands(from: mags, bandCount: bandCount, sampleRate: sampleRate)
        guard bands.count == bandCount else { return }

        let slotW = size.width / CGFloat(bandCount)
        let barW = max(1.5, slotW * 0.72)

        var barsPath = Path()
        var contourPath = Path()
        var fillPath = Path()
        fillPath.move(to: CGPoint(x: 0, y: size.height))

        for b in 0..<bandCount {
            let level = CGFloat(bands[b])
            let barH = max(1.0, level * (size.height - 4.0))
            let cx = (CGFloat(b) + 0.5) * slotW
            let topY = size.height - barH

            let barRect = CGRect(x: cx - barW * 0.5, y: topY, width: barW, height: barH)
            barsPath.addRoundedRect(in: barRect, cornerSize: CGSize(width: 1, height: 1))

            let pt = CGPoint(x: cx, y: topY)
            if b == 0 {
                contourPath.move(to: pt)
            } else {
                contourPath.addLine(to: pt)
            }
            fillPath.addLine(to: pt)
        }
        fillPath.addLine(to: CGPoint(x: size.width, y: size.height))
        fillPath.closeSubpath()

        context.fill(
            barsPath,
            with: .linearGradient(
                Gradient(colors: [strokeColor.opacity(0.6), strokeColor.opacity(0.14)]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: size.height)
            )
        )

        context.fill(
            fillPath,
            with: .linearGradient(
                Gradient(colors: [strokeColor.opacity(0.18), strokeColor.opacity(0.02)]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: size.height)
            )
        )
        context.stroke(
            contourPath,
            with: .color(strokeColor),
            style: StrokeStyle(lineWidth: max(1.25, lineWidth * 0.75), lineCap: .round, lineJoin: .round)
        )
    }

    private func drawPhaseScope(
        leftSamples: [Float],
        rightSamples: [Float],
        correlation: Float,
        strokeColor: Color,
        context: inout GraphicsContext,
        size: CGSize
    ) {
        let count = min(leftSamples.count, rightSamples.count)
        guard count > 1 else { return }
        let midX = size.width * 0.5
        let midY = size.height * 0.5
        let split = count / 2

        var trailPath = Path()
        var freshPath = Path()
        var lastPt = CGPoint(x: midX, y: midY)

        for i in 0..<count {
            let pt = Self.phaseScopePoint(left: leftSamples[i], right: rightSamples[i], size: size)

            if i < split {
                if i == 0 { trailPath.move(to: pt) } else { trailPath.addLine(to: pt) }
            } else {
                if i == split { freshPath.move(to: lastPt) }
                freshPath.addLine(to: pt)
            }
            lastPt = pt
        }

        context.stroke(
            trailPath,
            with: .color(strokeColor.opacity(0.32)),
            style: StrokeStyle(lineWidth: 1.0, lineCap: .round, lineJoin: .round)
        )
        context.stroke(
            freshPath,
            with: .color(strokeColor.opacity(0.95)),
            style: StrokeStyle(lineWidth: min(lineWidth, 1.6), lineCap: .round, lineJoin: .round)
        )

        drawCorrelationBar(
            correlation: correlation,
            strokeColor: strokeColor,
            context: &context,
            size: size
        )
    }

    private func drawCorrelationBar(
        correlation: Float,
        strokeColor: Color,
        context: inout GraphicsContext,
        size: CGSize
    ) {
        let barW = min(64.0, max(24.0, size.width * 0.42))
        let barH: CGFloat = 3.0
        let barX = (size.width - barW) * 0.5
        let barY = size.height - 6.0
        let trackRect = CGRect(x: barX, y: barY, width: barW, height: barH)
        context.fill(Path(roundedRect: trackRect, cornerRadius: 1.5), with: .color(theme.border.opacity(0.45)))

        let centerX = barX + barW * 0.5
        let clamped = CGFloat(min(1.0, max(-1.0, correlation)))
        let fillW = abs(clamped) * (barW * 0.5)
        if fillW > 0.25 {
            let fillX = clamped >= 0 ? centerX : centerX - fillW
            let fillColor = clamped >= 0 ? strokeColor.opacity(0.85) : theme.destructive.opacity(0.9)
            context.fill(
                Path(roundedRect: CGRect(x: fillX, y: barY, width: fillW, height: barH), cornerRadius: 1.5),
                with: .color(fillColor)
            )
        }
        let tickRect = CGRect(x: centerX - 0.5, y: barY - 1, width: 1, height: barH + 2)
        context.fill(Path(tickRect), with: .color(theme.textFaint.opacity(0.6)))
    }
}

#Preview {
    OscilloscopePreview()
        .frame(height: 100)
        .padding()
        .background(Theme.baseline.bg)
}

private struct OscilloscopePreview: View {
    let metering = AtomicMeteringState()

    var body: some View {
        OscilloscopeView(metering: metering)
            .onAppear {
                let samples = (0..<512).map { sin(Double($0) * 0.1).toFloat() }
                metering.writeScopeBuffer(samples)
            }
    }
}

extension Double {
    func toFloat() -> Float {
        return Float(self)
    }
}
