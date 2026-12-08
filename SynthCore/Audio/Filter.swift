//
//  Filter.swift
//  Synt_swiftUI
//

import Foundation

public class SynthFilter {
    public var type: FilterType = .lowPass {
        didSet { if type != oldValue { coeffsDirty = true } }
    }
    public var cutoff: Float = 5000.0 {
        didSet { if cutoff != oldValue { coeffsDirty = true } }
    }
    public var resonance: Float = 0.5 {
        didSet { if resonance != oldValue { coeffsDirty = true } }
    }
    public var resonanceCompensation: Float = 0.0 {
        didSet { ladder.resonanceCompensation = resonanceCompensation }
    }

    private var x1: Float = 0.0
    private var x2: Float = 0.0
    private var y1: Float = 0.0
    private var y2: Float = 0.0
    private var b0Norm: Float = 1.0
    private var b1Norm: Float = 0.0
    private var b2Norm: Float = 0.0
    private var a1Norm: Float = 0.0
    private var a2Norm: Float = 0.0
    private var cachedSampleRate: Float = -1.0
    private var coeffsDirty: Bool = true
    private var ladder = LadderFilter()

    public func reset() {
        x1 = 0.0
        x2 = 0.0
        y1 = 0.0
        y2 = 0.0
        ladder.reset()
    }

    public func process(_ input: Float, sampleRate: Float) -> Float {
        switch type {
        case .ladder:
            return ladder.process(input, cutoff: cutoff, resonance: resonance, drive: 0, sampleRate: sampleRate)
        case .formant, .comb:
            // The voice calls DSPFormantFilter. This path stays a dry pass-through.
            return input
        case .lowPass, .highPass, .bandPass, .notch:
            break
        }

        if coeffsDirty || sampleRate != cachedSampleRate {
            cachedSampleRate = sampleRate
            coeffsDirty = false
            let rate = max(8_000.0, sampleRate)
            let fc = max(20.0, min(cutoff, rate * 0.49))
            let omega = 2.0 * Float.pi * (fc / rate)
            let sinOmega = sin(omega)
            let cosOmega = cos(omega)
            let rr = resonance.isFinite ? max(0.0, min(1.0, resonance)) : 0.0
            let q = 0.55 + rr * rr * 6.0
            let alpha = sinOmega / (2.0 * max(0.25, q))

            var b0: Float = 0, b1: Float = 0, b2: Float = 0
            var a0: Float = 1, a1: Float = 0, a2: Float = 0
            switch type {
            case .lowPass:
                b0 = (1.0 - cosOmega) * 0.5
                b1 = 1.0 - cosOmega
                b2 = b0
                a0 = 1.0 + alpha
                a1 = -2.0 * cosOmega
                a2 = 1.0 - alpha
            case .highPass:
                b0 = (1.0 + cosOmega) * 0.5
                b1 = -(1.0 + cosOmega)
                b2 = b0
                a0 = 1.0 + alpha
                a1 = -2.0 * cosOmega
                a2 = 1.0 - alpha
            case .bandPass:
                b0 = alpha
                b1 = 0.0
                b2 = -alpha
                a0 = 1.0 + alpha
                a1 = -2.0 * cosOmega
                a2 = 1.0 - alpha
            case .notch:
                b0 = 1.0
                b1 = -2.0 * cosOmega
                b2 = 1.0
                a0 = 1.0 + alpha
                a1 = -2.0 * cosOmega
                a2 = 1.0 - alpha
            case .ladder, .formant, .comb:
                break
            }
            let invA0 = 1.0 / max(1e-6, a0)
            b0Norm = b0 * invA0
            b1Norm = b1 * invA0
            b2Norm = b2 * invA0
            a1Norm = a1 * invA0
            a2Norm = a2 * invA0
        }

        let safeIn = input.isFinite ? max(-3.0, min(3.0, input)) : 0.0
        var output = b0Norm * safeIn + b1Norm * x1 + b2Norm * x2 - a1Norm * y1 - a2Norm * y2
        if !output.isFinite {
            reset()
            return 0.0
        }
        if abs(output) < 1e-15 { output = 0.0 }
        let rail = BiquadMemory.outputRail
        output = max(-rail, min(rail, output))

        x2 = x1
        x1 = safeIn
        y2 = y1
        y1 = output

        return output
    }
}
