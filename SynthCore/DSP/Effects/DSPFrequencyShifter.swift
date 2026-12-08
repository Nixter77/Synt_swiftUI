//
//  DSPFrequencyShifter.swift
//  SynthCore
//
//  Single-sideband (SSB) frequency shifter using an all-pass Hilbert transform
//  network (Niemitalo / HIIR 4-stage allpass pair with 1-sample delay) and
//  quadrature carrier oscillator. Real-time safe: zero allocations, zero locks.
//

import Foundation

private struct AllpassChain4 {
    var f0: Float = 0
    var f1: Float = 0
    var f2: Float = 0
    var f3: Float = 0

    @inline(__always)
    mutating func reset() {
        f0 = 0
        f1 = 0
        f2 = 0
        f3 = 0
    }

    @inline(__always)
    var isFinite: Bool {
        f0.isFinite && f1.isFinite && f2.isFinite && f3.isFinite
    }
}

public final class DSPFrequencyShifter: @unchecked Sendable {
    // 4-stage allpass Hilbert network coefficients (Niemitalo c = a^2)
    // Branch 1 (H1, with 1-sample delay):
    // a = [0.6923878, 0.9360654322959, 0.9882295226860, 0.9987488452737]
    // c1 = a^2
    private static let c1 = AllpassChain4(
        f0: 0.47940087,
        f1: 0.87621850,
        f2: 0.97659760,
        f3: 0.99749926
    )

    // Branch 2 (H2, no delay, +90 deg relative to H1):
    // a = [0.4021921162426, 0.8561710882420, 0.9722909545651, 0.9952884791278]
    // c2 = a^2
    private static let c2 = AllpassChain4(
        f0: 0.16175850,
        f1: 0.73302893,
        f2: 0.94534970,
        f3: 0.99059916
    )

    // Direct Form I state (x1, x2, y1, y2 per section): bounded <= 1x input with full Float32 precision.
    private var x1L_1 = AllpassChain4(), x2L_1 = AllpassChain4()
    private var y1L_1 = AllpassChain4(), y2L_1 = AllpassChain4()
    private var delayL_1: Float = 0.0

    private var x1L_2 = AllpassChain4(), x2L_2 = AllpassChain4()
    private var y1L_2 = AllpassChain4(), y2L_2 = AllpassChain4()

    private var feedbackL: Float = 0.0

    // State for Right channel
    private var x1R_1 = AllpassChain4(), x2R_1 = AllpassChain4()
    private var y1R_1 = AllpassChain4(), y2R_1 = AllpassChain4()
    private var delayR_1: Float = 0.0

    private var x1R_2 = AllpassChain4(), x2R_2 = AllpassChain4()
    private var y1R_2 = AllpassChain4(), y2R_2 = AllpassChain4()

    private var feedbackR: Float = 0.0

    // Coupled-form quadrature carrier phasor (0 per-sample trig; renormalized every 64 samples)
    private var oscCos: Double = 1.0
    private var oscSin: Double = 0.0
    private var rotCos: Double = 1.0
    private var rotSin: Double = 0.0
    private var cachedShiftHz: Float = 0.0
    private var cachedRate: Float = -1.0
    private var renormCounter: Int = 0

    public init() {}

    public func reset() {
        x1L_1.reset(); x2L_1.reset(); y1L_1.reset(); y2L_1.reset()
        x1L_2.reset(); x2L_2.reset(); y1L_2.reset(); y2L_2.reset()
        x1R_1.reset(); x2R_1.reset(); y1R_1.reset(); y2R_1.reset()
        x1R_2.reset(); x2R_2.reset(); y1R_2.reset(); y2R_2.reset()
        delayL_1 = 0
        delayR_1 = 0
        feedbackL = 0
        feedbackR = 0
        oscCos = 1.0
        oscSin = 0.0
        renormCounter = 0
    }

    @inline(__always)
    private var hasFiniteState: Bool {
        x1L_1.isFinite && x2L_1.isFinite && y1L_1.isFinite && y2L_1.isFinite && delayL_1.isFinite
            && x1L_2.isFinite && x2L_2.isFinite && y1L_2.isFinite && y2L_2.isFinite && feedbackL.isFinite
            && x1R_1.isFinite && x2R_1.isFinite && y1R_1.isFinite && y2R_1.isFinite && delayR_1.isFinite
            && x1R_2.isFinite && x2R_2.isFinite && y1R_2.isFinite && y2R_2.isFinite && feedbackR.isFinite
            && oscCos.isFinite && oscSin.isFinite
    }

    @inline(__always)
    private static func flushDenormal(_ x: Float) -> Float {
        abs(x) < 1.0e-18 ? 0.0 : x
    }

    /// Direct Form I 2nd-order allpass cascade: y[n] = c * (x[n] + y[n-2]) - x[n-2].
    @inline(__always)
    private static func processAllpass4(
        _ input: Float,
        coeffs: AllpassChain4,
        x1: inout AllpassChain4,
        x2: inout AllpassChain4,
        y1: inout AllpassChain4,
        y2: inout AllpassChain4
    ) -> Float {
        let y0 = flushDenormal(coeffs.f0 * (input + y2.f0) - x2.f0)
        x2.f0 = x1.f0; x1.f0 = input
        y2.f0 = y1.f0; y1.f0 = y0

        let y1s = flushDenormal(coeffs.f1 * (y0 + y2.f1) - x2.f1)
        x2.f1 = x1.f1; x1.f1 = y0
        y2.f1 = y1.f1; y1.f1 = y1s

        let y2s = flushDenormal(coeffs.f2 * (y1s + y2.f2) - x2.f2)
        x2.f2 = x1.f2; x1.f2 = y1s
        y2.f2 = y1.f2; y1.f2 = y2s

        let y3s = flushDenormal(coeffs.f3 * (y2s + y2.f3) - x2.f3)
        x2.f3 = x1.f3; x1.f3 = y2s
        y2.f3 = y1.f3; y1.f3 = y3s

        return y3s
    }

    @inline(__always)
    private func processBranch1(
        _ input: Float,
        x1: inout AllpassChain4,
        x2: inout AllpassChain4,
        y1: inout AllpassChain4,
        y2: inout AllpassChain4,
        delay: inout Float
    ) -> Float {
        let v = Self.processAllpass4(input, coeffs: Self.c1, x1: &x1, x2: &x2, y1: &y1, y2: &y2)
        let out = delay
        delay = Self.flushDenormal(v)
        return out
    }

    @inline(__always)
    private func processBranch2(
        _ input: Float,
        x1: inout AllpassChain4,
        x2: inout AllpassChain4,
        y1: inout AllpassChain4,
        y2: inout AllpassChain4
    ) -> Float {
        Self.processAllpass4(input, coeffs: Self.c2, x1: &x1, x2: &x2, y1: &y1, y2: &y2)
    }

    public func process(
        inputL: Float,
        inputR: Float,
        shiftHz: Float,
        mix: Float,
        feedback: Float,
        sampleRate: Float
    ) -> (left: Float, right: Float) {
        if !hasFiniteState {
            reset()
        }

        let safeInL: Float = inputL.isFinite ? inputL : 0.0
        let safeInR: Float = inputR.isFinite ? inputR : 0.0
        let safeSampleRate: Float = sampleRate.isFinite ? max(8_000.0, sampleRate) : 44100.0
        let maxShift = safeSampleRate * 0.45
        let safeShiftHz: Float = shiftHz.isFinite ? max(-maxShift, min(maxShift, shiftHz)) : 0.0
        let m: Float = mix.isFinite ? min(1.0, max(0.0, mix)) : 0.0
        let fb: Float = feedback.isFinite ? min(0.95, max(-0.95, feedback)) : 0.0

        if m <= 0.0001 && abs(fb) <= 0.0001 {
            return (safeInL, safeInR)
        }

        if safeShiftHz != cachedShiftHz || safeSampleRate != cachedRate {
            cachedShiftHz = safeShiftHz
            cachedRate = safeSampleRate
            let deltaPhase = AudioMath.twoPi * Double(safeShiftHz) / Double(safeSampleRate)
            rotCos = cos(deltaPhase)
            rotSin = sin(deltaPhase)
        }

        let inL = Self.flushDenormal(safeInL + feedbackL * fb)
        let inR = Self.flushDenormal(safeInR + feedbackR * fb)

        let iL = processBranch1(inL, x1: &x1L_1, x2: &x2L_1, y1: &y1L_1, y2: &y2L_1, delay: &delayL_1)
        let qL = processBranch2(inL, x1: &x1L_2, x2: &x2L_2, y1: &y1L_2, y2: &y2L_2)

        let iR = processBranch1(inR, x1: &x1R_1, x2: &x2R_1, y1: &y1R_1, y2: &y2R_1, delay: &delayR_1)
        let qR = processBranch2(inR, x1: &x1R_2, x2: &x2R_2, y1: &y1R_2, y2: &y2R_2)

        let cosC = Float(oscCos)
        let sinC = Float(oscSin)

        // Upper sideband (f + delta): I * cos + Q * sin
        let shiftedL = iL * cosC + qL * sinC
        let shiftedR = iR * cosC + qR * sinC

        feedbackL = shiftedL.isFinite ? Self.flushDenormal(AudioMath.cleanCeiling(shiftedL)) : 0
        feedbackR = shiftedR.isFinite ? Self.flushDenormal(AudioMath.cleanCeiling(shiftedR)) : 0

        let nextCos = oscCos * rotCos - oscSin * rotSin
        let nextSin = oscSin * rotCos + oscCos * rotSin
        oscCos = nextCos
        oscSin = nextSin
        renormCounter &+= 1
        if (renormCounter & 63) == 0 {
            let mag = sqrt(oscCos * oscCos + oscSin * oscSin)
            if mag > 1e-12 && mag.isFinite {
                let inv = 1.0 / mag
                oscCos *= inv
                oscSin *= inv
            } else {
                oscCos = 1.0
                oscSin = 0.0
            }
        }

        let outL = Self.flushDenormal(safeInL * (1.0 - m) + shiftedL * m)
        let outR = Self.flushDenormal(safeInR * (1.0 - m) + shiftedR * m)

        if !outL.isFinite || !outR.isFinite || !hasFiniteState {
            reset()
            return (safeInL, safeInR)
        }
        return (outL, outR)
    }
}
