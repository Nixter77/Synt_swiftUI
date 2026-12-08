//
//  PingPongDelay.swift
//  Synt_swiftUI
//
//  Real-time stereo ping-pong delay with cross-feedback and damping filter.
//

import Foundation

public final class PingPongDelay {
    public var enabled: Bool = false
    public var delayTime: Float = 0.3 // seconds (0.001...2.0)
    public var feedback: Float = 0.4  // 0...0.95
    public var mix: Float = 0.0       // 0...1.0
    /// true = ping-pong (L/R cross feedback). false = plain stereo delay.
    public var crossFeed: Bool = true
    /// 0...1 tape wow/flutter delay modulation + subtle 110 Hz feedback low-cut. 0 = clean digital path.
    public var modulation: Float = 0.0

    private var bufferL: [Float]
    private var bufferR: [Float]
    private var writeIndex: Int = 0
    private var bufferSize: Int
    private var bufferMask: Int
    private var sampleRate: Double
    private let maxDelaySeconds: Double

    // Damping one-pole lowpass filter to prevent harsh high-frequency buildup (sample-rate scaled)
    private var dampL: Float = 0
    private var dampR: Float = 0
    private var dampAlpha: Float = 0.6
    // Gentle ~110 Hz tape feedback highpass (active when modulation > 0) & 10 Hz DC blocker
    private var hpL: Float = 0
    private var hpR: Float = 0
    private var hpPrevL: Float = 0
    private var hpPrevR: Float = 0
    private var hpPole: Float = 0.984
    private var dcL: Float = 0
    private var dcR: Float = 0
    private var dcPrevL: Float = 0
    private var dcPrevR: Float = 0
    private var dcPole: Float = 0.998576
    // Quadrature tape LFO state (linearly interpolated across 8-sample control block)
    private var modPhase: Float = 0
    private var modTick: Int = 0
    private var cachedModOffsetL: Double = 0
    private var cachedModOffsetR: Double = 0
    private var modStepL: Double = 0
    private var modStepR: Double = 0
    // Delay-time smoother (~25 ms, snapped on first call after reset)
    private var smoothedDelaySamples: Double = -1
    private var delaySmoothCoeff: Double = 0.001

    private static func nextPowerOfTwo(_ needed: Int) -> Int {
        var p = 256
        while p < needed { p <<= 1 }
        return p
    }

    private func updateRateCoefficients(_ rate: Double) {
        self.hpPole = Float(exp(-2.0 * Double.pi * 110.0 / rate))
        self.dcPole = Float(exp(-2.0 * Double.pi * 10.0 / rate))
        if abs(rate - 44_100.0) < 0.5 {
            self.dampAlpha = 0.6
        } else {
            self.dampAlpha = Float(1.0 - pow(0.4, 44_100.0 / rate))
        }
        self.delaySmoothCoeff = 1.0 - exp(-1.0 / (0.025 * rate))
    }

    public init(sampleRate: Double = 44100.0, maxDelaySeconds: Double = 2.0) {
        let rate = max(8000.0, sampleRate)
        self.sampleRate = rate
        self.maxDelaySeconds = max(0.05, min(10.0, maxDelaySeconds))
        let pow2 = Self.nextPowerOfTwo(Int(rate * self.maxDelaySeconds) + 256)
        self.bufferSize = pow2
        self.bufferMask = pow2 - 1
        self.bufferL = [Float](repeating: 0, count: pow2)
        self.bufferR = [Float](repeating: 0, count: pow2)
        updateRateCoefficients(rate)
    }

    public func setSampleRate(_ newRate: Double) {
        let rate = max(8000.0, newRate)
        guard abs(rate - sampleRate) > 0.5 else { return }
        sampleRate = rate
        let pow2 = Self.nextPowerOfTwo(Int(sampleRate * maxDelaySeconds) + 256)
        bufferSize = pow2
        bufferMask = pow2 - 1
        bufferL = [Float](repeating: 0, count: pow2)
        bufferR = [Float](repeating: 0, count: pow2)
        writeIndex = 0
        dampL = 0
        dampR = 0
        hpL = 0; hpR = 0; hpPrevL = 0; hpPrevR = 0
        dcL = 0; dcR = 0; dcPrevL = 0; dcPrevR = 0
        modPhase = 0; modTick = 0
        cachedModOffsetL = 0; cachedModOffsetR = 0
        modStepL = 0; modStepR = 0
        smoothedDelaySamples = -1
        updateRateCoefficients(rate)
    }

    public func reset() {
        for i in 0..<bufferL.count {
            bufferL[i] = 0
            bufferR[i] = 0
        }
        writeIndex = 0
        dampL = 0
        dampR = 0
        hpL = 0; hpR = 0; hpPrevL = 0; hpPrevR = 0
        dcL = 0; dcR = 0; dcPrevL = 0; dcPrevR = 0
        modPhase = 0; modTick = 0
        cachedModOffsetL = 0; cachedModOffsetR = 0
        modStepL = 0; modStepR = 0
        smoothedDelaySamples = -1
        isClearing = false
    }

    public private(set) var isClearing: Bool = false
    private var clearCursor: Int = 0
    public var totalCount: Int { bufferL.count }

    public func startIncrementalClear() {
        clearCursor = 0
        isClearing = !bufferL.isEmpty
    }

    public func cancelIncrementalClear() {
        isClearing = false
        clearCursor = 0
    }

    @inline(__always)
    public func clearIncremental(count: Int = 11000) {
        guard isClearing else { return }
        let total = bufferL.count
        guard total > 0, clearCursor < total else {
            isClearing = false
            return
        }
        let end = min(total, clearCursor + count)
        for i in clearCursor..<end {
            bufferL[i] = 0
            bufferR[i] = 0
        }
        clearCursor = end
        if clearCursor >= total {
            isClearing = false
            writeIndex = 0
            dampL = 0
            dampR = 0
            hpL = 0; hpR = 0; hpPrevL = 0; hpPrevR = 0
            dcL = 0; dcR = 0; dcPrevL = 0; dcPrevR = 0
            modPhase = 0; modTick = 0
            cachedModOffsetL = 0; cachedModOffsetR = 0
            modStepL = 0; modStepR = 0
            smoothedDelaySamples = -1
        }
    }

    @inline(__always)
    public func process(inputL: Float, inputR: Float, mix mixOverride: Float? = nil) -> (Float, Float) {
        let safeInL = inputL.isFinite ? inputL : 0
        let safeInR = inputR.isFinite ? inputR : 0
        let rawMix = mixOverride ?? self.mix
        let effMix = rawMix.isFinite ? max(0, min(1, rawMix)) : 0
        guard enabled && effMix > 0.001 else { return (safeInL, safeInR) }

        let clampedTime = delayTime.isFinite ? Double(max(0.001, min(2.0, delayTime))) : 0.3
        let targetDelaySamples = clampedTime * sampleRate
        if smoothedDelaySamples < 0 {
            smoothedDelaySamples = targetDelaySamples
        } else {
            smoothedDelaySamples += (targetDelaySamples - smoothedDelaySamples) * delaySmoothCoeff
            if abs(targetDelaySamples - smoothedDelaySamples) < 0.01 {
                smoothedDelaySamples = targetDelaySamples
            }
        }
        let baseDelaySamples = smoothedDelaySamples
        let mod = modulation.isFinite ? max(0, min(1, modulation)) : 0
        let delayedL: Float
        let delayedR: Float
        if mod > 0.0001 {
            if (modTick & 7) == 0 {
                // Smooth ~0.55 Hz quadrature tape wow/flutter (±1.2 ms excursion at mod=1)
                modPhase += Float(2.0 * Double.pi * 0.55 * 8.0 / sampleRate)
                if modPhase >= Float.pi * 2 { modPhase -= Float.pi * 2 }
                let depthSamples = Double(mod) * 0.0012 * sampleRate
                let targetL = Double(sin(modPhase)) * depthSamples
                let targetR = Double(cos(modPhase)) * depthSamples
                modStepL = (targetL - cachedModOffsetL) * 0.125
                modStepR = (targetR - cachedModOffsetR) * 0.125
            }
            cachedModOffsetL += modStepL
            cachedModOffsetR += modStepR
            modTick &+= 1
            let dL = max(2.0, min(Double(bufferSize - 4), baseDelaySamples + cachedModOffsetL))
            let dR = max(2.0, min(Double(bufferSize - 4), baseDelaySamples + cachedModOffsetR))
            delayedL = readHermite(buffer: bufferL, delaySamples: dL)
            delayedR = readHermite(buffer: bufferR, delaySamples: dR)
        } else {
            let d = max(2.0, min(Double(bufferSize - 4), baseDelaySamples))
            delayedL = readHermite(buffer: bufferL, delaySamples: d)
            delayedR = readHermite(buffer: bufferR, delaySamples: d)
        }

        // Sample-rate-scaled damping lowpass (~6.4 kHz @ all rates) + feedback DC/tape HPF
        let alpha = dampAlpha
        if mod > 0.0001 {
            var highL = hpPole * (hpL + delayedL - hpPrevL)
            var highR = hpPole * (hpR + delayedR - hpPrevR)
            if !highL.isFinite || abs(highL) < 1e-18 { highL = 0 }
            if !highR.isFinite || abs(highR) < 1e-18 { highR = 0 }
            hpPrevL = delayedL
            hpPrevR = delayedR
            hpL = highL
            hpR = highR
            dampL += alpha * (highL - dampL)
            dampR += alpha * (highR - dampR)
        } else {
            var dcl = dcPole * (dcL + delayedL - dcPrevL)
            var dcr = dcPole * (dcR + delayedR - dcPrevR)
            if !dcl.isFinite || abs(dcl) < 1e-18 { dcl = 0 }
            if !dcr.isFinite || abs(dcr) < 1e-18 { dcr = 0 }
            dcPrevL = delayedL
            dcPrevR = delayedR
            dcL = dcl
            dcR = dcr
            dampL += alpha * (dcl - dampL)
            dampR += alpha * (dcr - dampR)
        }
        if !dampL.isFinite || abs(dampL) < 1e-18 { dampL = 0 }
        if !dampR.isFinite || abs(dampR) < 1e-18 { dampR = 0 }

        let fb = feedback.isFinite ? max(0, min(0.95, feedback)) : 0

        // Classic ping-pong: mono-summed input enters Left buffer first, then bounces L -> R -> L -> R
        // without anti-phase mono cancellation on panned inputs. Soft ceiling prevents runaway feedback.
        let toL: Float
        let toR: Float
        if crossFeed {
            let monoInput = (safeInL + safeInR) * 0.5
            toL = AudioMath.cleanCeiling(monoInput + dampR * fb, knee: 0.95, ceiling: 1.4)
            toR = AudioMath.cleanCeiling(dampL * fb, knee: 0.95, ceiling: 1.4)
        } else {
            toL = AudioMath.cleanCeiling(safeInL + dampL * fb, knee: 0.95, ceiling: 1.4)
            toR = AudioMath.cleanCeiling(safeInR + dampR * fb, knee: 0.95, ceiling: 1.4)
        }

        bufferL[writeIndex] = toL.isFinite ? toL : 0
        bufferR[writeIndex] = toR.isFinite ? toR : 0

        writeIndex = (writeIndex &+ 1) & bufferMask

        let wetL = dampL
        let wetR = dampR

        let dry = 1.0 - effMix
        let outL = safeInL * dry + wetL * effMix
        let outR = safeInR * dry + wetR * effMix

        return (outL.isFinite ? outL : safeInL, outR.isFinite ? outR : safeInR)
    }

    @inline(__always)
    private func readInterpolated(buffer: [Float], delaySamples: Double) -> Float {
        let readPos = Double(writeIndex) - delaySamples
        let floored = floor(readPos)
        let frac = Float(readPos - floored)
        let i0 = Int(floored) & bufferMask
        let i1 = (i0 &+ 1) & bufferMask

        let s0 = buffer[i0]
        let s1 = buffer[i1]
        return s0 + (s1 - s0) * frac
    }

    @inline(__always)
    private func readHermite(buffer: [Float], delaySamples: Double) -> Float {
        let readPos = Double(writeIndex) - delaySamples
        let floored = floor(readPos)
        let frac = Float(readPos - floored)
        let i0 = Int(floored) & bufferMask
        let im1 = (i0 &- 1) & bufferMask
        let i1 = (i0 &+ 1) & bufferMask
        let i2 = (i0 &+ 2) & bufferMask

        let ym1 = buffer[im1]
        let y0 = buffer[i0]
        let y1 = buffer[i1]
        let y2 = buffer[i2]
        let c0 = y0
        let c1 = 0.5 * (y1 - ym1)
        let c2 = ym1 - 2.5 * y0 + 2.0 * y1 - 0.5 * y2
        let c3 = 0.5 * (y2 - ym1) + 1.5 * (y0 - y1)
        return ((c3 * frac + c2) * frac + c1) * frac + c0
    }
}
