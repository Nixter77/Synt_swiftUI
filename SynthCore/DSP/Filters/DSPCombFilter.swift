//
//  DSPCombFilter.swift
//  SynthCore
//
//  Feedback comb filter / resonator with fractional delay.
//  Real-time safe: zero allocations, zero locks.
//

import Foundation

public final class DSPCombFilter: @unchecked Sendable {
    // 16384 samples allows down to 20 Hz at up to 192 kHz sample rate (192,000 / 20 = 9600 <= 16382)
    private static let bufferSize = 16384
    private static let bufferMask = 16383

    private var buffer = [Float](repeating: 0, count: bufferSize)
    private var writeIndex: Int = 0
    private var dampState: Float = 0
    private var isDirty: Bool = false

    public init() {}

    public func reset() {
        guard isDirty else { return }
        buffer.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                memset(base, 0, raw.count)
            }
        }
        writeIndex = 0
        dampState = 0
        isDirty = false
    }

    @inline(__always)
    private static func flushDenormal(_ v: Float) -> Float {
        abs(v) < 1.0e-15 ? 0.0 : v
    }

    @inline(__always)
    public func process(
        _ input: Float,
        cutoff: Float,
        resonance: Float,
        sampleRate: Float,
        damping: Float = 0
    ) -> Float {
        isDirty = true
        let safeIn = input.isFinite ? input : 0.0
        let sr = sampleRate.isFinite ? max(8_000.0, sampleRate) : 44_100.0
        let safeCutoff = cutoff.isFinite ? max(20.0, min(sr * 0.48, cutoff)) : 1_000.0
        let rawDamp = damping.isFinite ? min(0.65, max(0, damping)) : 0
        // Scale damping to sample rate (exact at 44.1 kHz) and compensate 1-pole loop group delay.
        let d: Float
        if rawDamp > 0 {
            d = abs(sr - 44_100.0) < 0.5 ? rawDamp : pow(rawDamp, 44_100.0 / sr)
        } else {
            d = 0
        }
        let groupDelay = d > 0 ? d / (1.0 - d) : 0.0
        let delaySamples = max(2.0, min(Float(Self.bufferSize - 4), (sr / safeCutoff) - groupDelay))

        let intDelay = Int(delaySamples)
        let frac = delaySamples - Float(intDelay)

        // Hermite 4-point cubic interpolation avoids linear-interp half-sample dulling across notes.
        let r0 = (writeIndex &- intDelay) & Self.bufferMask
        let rm1 = (r0 &+ 1) & Self.bufferMask
        let r1 = (r0 &- 1) & Self.bufferMask
        let r2 = (r0 &- 2) & Self.bufferMask
        let ym1 = buffer[rm1]
        let y0 = buffer[r0]
        let y1 = buffer[r1]
        let y2 = buffer[r2]
        let c0 = y0
        let c1 = 0.5 * (y1 - ym1)
        let c2 = ym1 - 2.5 * y0 + 2.0 * y1 - 0.5 * y2
        let c3 = 0.5 * (y2 - ym1) + 1.5 * (y0 - y1)
        let delayed = ((c3 * frac + c2) * frac + c1) * frac + c0

        // Resonance maps to feedback [0, 0.98]
        let g = resonance.isFinite ? max(-0.98, min(0.98, resonance * 0.98)) : 0
        let loopSig: Float
        if d > 0 {
            dampState = delayed * (1.0 - d) + dampState * d
            if !dampState.isFinite || abs(dampState) < 1.0e-15 { dampState = 0 }
            loopSig = dampState
        } else {
            loopSig = delayed
        }
        let y = safeIn + loopSig * g

        let clamped = y.isFinite ? Self.flushDenormal(AudioMath.fastTanh(y)) : 0.0
        buffer[writeIndex] = clamped
        writeIndex = (writeIndex &+ 1) & Self.bufferMask

        return clamped
    }
}
