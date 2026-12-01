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

    // Damping one-pole lowpass filter to prevent harsh high-frequency buildup
    private var dampL: Float = 0
    private var dampR: Float = 0
    // Gentle ~110 Hz tape feedback highpass (active when modulation > 0)
    private var hpL: Float = 0
    private var hpR: Float = 0
    private var hpPrevL: Float = 0
    private var hpPrevR: Float = 0
    private var hpPole: Float = 0.984
    // Quadrature tape LFO state
    private var modPhase: Float = 0
    private var modTick: Int = 0
    private var cachedModOffsetL: Double = 0
    private var cachedModOffsetR: Double = 0

    private static func nextPowerOfTwo(_ needed: Int) -> Int {
        var p = 256
        while p < needed { p <<= 1 }
        return p
    }

    public init(sampleRate: Double = 44100.0, maxDelaySeconds: Double = 2.0) {
        let rate = max(8000.0, sampleRate)
        self.sampleRate = rate
        let pow2 = Self.nextPowerOfTwo(Int(rate * maxDelaySeconds) + 256)
        self.bufferSize = pow2
        self.bufferMask = pow2 - 1
        self.bufferL = [Float](repeating: 0, count: pow2)
        self.bufferR = [Float](repeating: 0, count: pow2)
        self.hpPole = Float(exp(-2.0 * Double.pi * 110.0 / rate))
    }

    public func setSampleRate(_ newRate: Double) {
        let rate = max(8000.0, newRate)
        guard abs(rate - sampleRate) > 0.5 else { return }
        sampleRate = rate
        let pow2 = Self.nextPowerOfTwo(Int(sampleRate * 2.0) + 256)
        bufferSize = pow2
        bufferMask = pow2 - 1
        bufferL = [Float](repeating: 0, count: pow2)
        bufferR = [Float](repeating: 0, count: pow2)
        writeIndex = 0
        dampL = 0
        dampR = 0
        hpL = 0; hpR = 0; hpPrevL = 0; hpPrevR = 0
        modPhase = 0; modTick = 0
        cachedModOffsetL = 0; cachedModOffsetR = 0
        hpPole = Float(exp(-2.0 * Double.pi * 110.0 / rate))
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
        modPhase = 0; modTick = 0
        cachedModOffsetL = 0; cachedModOffsetR = 0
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
            modPhase = 0; modTick = 0
            cachedModOffsetL = 0; cachedModOffsetR = 0
        }
    }

    @inline(__always)
    public func process(inputL: Float, inputR: Float, mix mixOverride: Float? = nil) -> (Float, Float) {
        let effMix = mixOverride ?? self.mix
        guard enabled && effMix > 0.001 else { return (inputL, inputR) }

        let baseDelaySamples = Double(max(0.001, min(2.0, delayTime))) * sampleRate
        let mod = max(0, min(1, modulation))
        let delayedL: Float
        let delayedR: Float
        if mod > 0.0001 {
            if (modTick & 7) == 0 {
                // Smooth ~0.55 Hz quadrature tape wow/flutter (±1.2 ms excursion at mod=1)
                modPhase += Float(2.0 * Double.pi * 0.55 * 8.0 / sampleRate)
                if modPhase >= Float.pi * 2 { modPhase -= Float.pi * 2 }
                let depthSamples = Double(mod) * 0.0012 * sampleRate
                cachedModOffsetL = Double(sin(modPhase)) * depthSamples
                cachedModOffsetR = Double(cos(modPhase)) * depthSamples
            }
            modTick &+= 1
            let dL = max(2.0, min(Double(bufferSize - 4), baseDelaySamples + cachedModOffsetL))
            let dR = max(2.0, min(Double(bufferSize - 4), baseDelaySamples + cachedModOffsetR))
            delayedL = readHermite(buffer: bufferL, delaySamples: dL)
            delayedR = readHermite(buffer: bufferR, delaySamples: dR)
        } else {
            delayedL = readInterpolated(buffer: bufferL, delaySamples: baseDelaySamples)
            delayedR = readInterpolated(buffer: bufferR, delaySamples: baseDelaySamples)
        }

        // Damping lowpass at ~8 kHz (+ optional ~110 Hz tape feedback highpass when modulated)
        let alpha: Float = 0.6
        if mod > 0.0001 {
            var highL = hpPole * (hpL + delayedL - hpPrevL)
            var highR = hpPole * (hpR + delayedR - hpPrevR)
            if abs(highL) < 1e-15 { highL = 0 }
            if abs(highR) < 1e-15 { highR = 0 }
            hpPrevL = delayedL
            hpPrevR = delayedR
            hpL = highL
            hpR = highR
            dampL += alpha * (highL - dampL)
            dampR += alpha * (highR - dampR)
        } else {
            dampL += alpha * (delayedL - dampL)
            dampR += alpha * (delayedR - dampR)
        }

        let fb = max(0, min(0.95, feedback))

        // Ping-Pong cross feedback:
        // Left buffer receives inputL (and mono content) + Right delayed feedback
        // Right buffer receives cross-fed Left delayed feedback
        let monoInput = (inputL + inputR) * 0.5
        let stereoDiff = inputR - inputL

        let toL: Float
        let toR: Float
        if crossFeed {
            toL = monoInput + dampR * fb
            toR = stereoDiff * 0.5 + dampL * fb
        } else {
            toL = inputL + dampL * fb
            toR = inputR + dampR * fb
        }

        bufferL[writeIndex] = toL.isFinite ? toL : 0
        bufferR[writeIndex] = toR.isFinite ? toR : 0

        writeIndex = (writeIndex &+ 1) & bufferMask

        let wetL = dampL
        let wetR = dampR

        let dry = 1.0 - effMix
        let outL = inputL * dry + wetL * effMix
        let outR = inputR * dry + wetR * effMix

        return (outL.isFinite ? outL : inputL, outR.isFinite ? outR : inputR)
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
