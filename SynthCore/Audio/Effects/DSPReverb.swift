//
//  DSPReverb.swift
//  Freeverb-style stereo reverb. Buffers are allocated in `allocate(sampleRate:)`,
//  which the Audio Unit calls from `allocateRenderResources`. `process` only
//  reads and writes that storage.
//

import Foundation

public final class DSPReverb {
    private static let combBase = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617]
    private static let allpassBase = [556, 441, 341, 225]
    private static let spread = 23

    private final class BufferBox {
        let ptr: UnsafeMutablePointer<Float>
        let count: Int
        init(count: Int) {
            self.count = count
            self.ptr = UnsafeMutablePointer<Float>.allocate(capacity: count)
            self.ptr.initialize(repeating: 0, count: count)
        }
        deinit {
            ptr.deallocate()
        }
    }

    private var memory: UnsafeMutablePointer<Float>?
    private var memoryCount = 0
    private var memoryKeepAlive: [BufferBox] = []
    private var allocatedRate: Double = 0
    private var rateScale: Float = 1.0
    private var hpfPole: Float = 0.988
    private var hpfPrevL: Float = 0
    private var hpfPrevR: Float = 0
    private var hpfStateL: Float = 0
    private var hpfStateR: Float = 0

    private var combLenL = [Int](repeating: 1, count: 8)
    private var combLenR = [Int](repeating: 1, count: 8)
    private var combOffL = [Int](repeating: 0, count: 8)
    private var combOffR = [Int](repeating: 0, count: 8)
    private var combIdxL = [Int](repeating: 0, count: 8)
    private var combIdxR = [Int](repeating: 0, count: 8)
    private var combFltL = [Float](repeating: 0, count: 8)
    private var combFltR = [Float](repeating: 0, count: 8)

    private var apLenL = [Int](repeating: 1, count: 4)
    private var apLenR = [Int](repeating: 1, count: 4)
    private var apOffL = [Int](repeating: 0, count: 4)
    private var apOffR = [Int](repeating: 0, count: 4)
    private var apIdxL = [Int](repeating: 0, count: 4)
    private var apIdxR = [Int](repeating: 0, count: 4)

    // Pre-delay stereo ring inside `memory` (power-of-two per channel)
    private var preOffL: Int = 0
    private var preOffR: Int = 0
    private var preLen: Int = 128
    private var preMask: Int = 127
    private var preWriteIdx: Int = 0

    // Control-rate quadrature allpass modulation state (per-sample linear interpolation)
    private var modPhaseL: Float = 0.0
    private var modPhaseR: Float = Float.pi * 0.5
    private var modSinL: Float = 0.0
    private var modSinR: Float = 1.0
    private var modSinStepL: Float = 0.0
    private var modSinStepR: Float = 0.0
    private var modTick: Int = 0
    private var smoothedPreDelaySamples: Float = -1.0

    public var isAllocated: Bool { memory != nil }

    deinit {
        memory = nil
        memoryKeepAlive.removeAll()
    }

    /// Main thread or `allocateRenderResources`. Never call from the render callback.
    public func allocate(sampleRate: Double) {
        let rate = min(192_000, max(8_000, sampleRate))
        if memory != nil && abs(rate - allocatedRate) < 0.5 { return }
        allocatedRate = rate
        rateScale = Float(rate / 44_100.0)
        hpfPole = Float(exp(-2.0 * Double.pi * 80.0 / rate))
        var cursor = 0
        for i in 0..<8 {
            combLenL[i] = scaled(Self.combBase[i], rate: rate)
            combOffL[i] = cursor
            cursor += combLenL[i]
            combLenR[i] = scaled(Self.combBase[i] + Self.spread, rate: rate)
            combOffR[i] = cursor
            cursor += combLenR[i]
        }
        for i in 0..<4 {
            apLenL[i] = scaled(Self.allpassBase[i], rate: rate)
            apOffL[i] = cursor
            cursor += apLenL[i]
            apLenR[i] = scaled(Self.allpassBase[i] + Self.spread, rate: rate)
            apOffR[i] = cursor
            cursor += apLenR[i]
        }
        let neededPre = max(128, Int((0.095 * rate).rounded(.up)) + 16)
        var pow2 = 128
        while pow2 < neededPre { pow2 <<= 1 }
        preLen = pow2
        preMask = pow2 - 1
        preOffL = cursor
        cursor += pow2
        preOffR = cursor
        cursor += pow2

        let box = BufferBox(count: cursor)
        memoryKeepAlive.append(box)
        memory = box.ptr
        memoryCount = cursor
        reset()
        if memoryKeepAlive.count > 2 {
            memoryKeepAlive.removeFirst(memoryKeepAlive.count - 2)
        }
    }

    public func reset() {
        guard let memory else { return }
        for i in 0..<memoryCount { memory[i] = 0 }
        for i in 0..<8 {
            combIdxL[i] = 0
            combIdxR[i] = 0
            combFltL[i] = 0
            combFltR[i] = 0
        }
        for i in 0..<4 {
            apIdxL[i] = 0
            apIdxR[i] = 0
        }
        preWriteIdx = 0
        modPhaseL = 0
        modPhaseR = Float.pi * 0.5
        modSinL = 0
        modSinR = 1
        modTick = 0
        isClearing = false
    }

    public private(set) var isClearing: Bool = false
    private var clearCursor: Int = 0
    public var totalCount: Int { memoryCount }

    public func startIncrementalClear() {
        clearCursor = 0
        isClearing = (memory != nil && memoryCount > 0)
    }

    public func cancelIncrementalClear() {
        isClearing = false
        clearCursor = 0
    }

    @inline(__always)
    public func clearIncremental(count: Int = 2048) {
        guard isClearing, let memory, memoryCount > 0, clearCursor < memoryCount else {
            isClearing = false
            return
        }
        let end = min(memoryCount, clearCursor + count)
        for i in clearCursor..<end {
            memory[i] = 0
        }
        clearCursor = end
        if clearCursor >= memoryCount {
            isClearing = false
            for i in 0..<8 {
                combIdxL[i] = 0
                combIdxR[i] = 0
                combFltL[i] = 0
                combFltR[i] = 0
            }
            for i in 0..<4 {
                apIdxL[i] = 0
                apIdxR[i] = 0
            }
            preWriteIdx = 0
            modPhaseL = 0
            modPhaseR = Float.pi * 0.5
            modSinL = 0
            modSinR = 1
            modSinStepL = 0
            modSinStepR = 0
            modTick = 0
            smoothedPreDelaySamples = -1
            hpfPrevL = 0; hpfPrevR = 0
            hpfStateL = 0; hpfStateR = 0
        }
    }

    /// Wet stereo pair. The caller applies Mix. Returns the input when storage is missing.
    public func process(
        inputL: Float,
        inputR: Float,
        room: Float,
        damp: Float,
        preDelayMs: Float = 0,
        modulation: Float = 0
    ) -> (Float, Float) {
        guard let memory else { return (inputL, inputR) }
        let safeInL = inputL.isFinite ? inputL : 0
        let safeInR = inputR.isFinite ? inputR : 0
        let roomClamped = room.isFinite ? min(1, max(0, room)) : 0.5
        let feedback = min(0.96, 0.28 + 0.68 * roomClamped)
        let dampRaw = damp.isFinite ? min(0.95, max(0, damp)) : 0.4
        let damp1: Float
        if abs(allocatedRate - 44_100.0) < 0.5 || dampRaw <= 0 {
            damp1 = dampRaw
        } else {
            damp1 = pow(dampRaw, Float(44_100.0 / allocatedRate))
        }
        let damp2 = 1 - damp1

        // Gentle ~80 Hz input HPF / DC blocker prevents mud & sub-bass buildup in long tails.
        var hpL = hpfPole * (hpfStateL + safeInL - hpfPrevL)
        var hpR = hpfPole * (hpfStateR + safeInR - hpfPrevR)
        if !hpL.isFinite || abs(hpL) < 1e-20 { hpL = 0 }
        if !hpR.isFinite || abs(hpR) < 1e-20 { hpR = 0 }
        hpfPrevL = safeInL
        hpfPrevR = safeInR
        hpfStateL = hpL
        hpfStateR = hpR

        var inL = hpL * 0.30 + hpR * 0.14
        var inR = hpR * 0.30 + hpL * 0.14
        if abs(inL) < 1e-20 { inL = 0 }
        if abs(inR) < 1e-20 { inR = 0 }

        // Always keep pre-delay ring fresh so enabling pre-delay never replays stale audio.
        if preLen >= 8 {
            memory[preOffL + preWriteIdx] = inL
            memory[preOffR + preWriteIdx] = inR
            let safePreMs = preDelayMs.isFinite ? max(0, min(80, preDelayMs)) : 0
            let targetSamples = min(Float(preLen - 2), safePreMs * 0.001 * Float(allocatedRate))
            if smoothedPreDelaySamples < 0 {
                smoothedPreDelaySamples = targetSamples
            } else {
                smoothedPreDelaySamples += (targetSamples - smoothedPreDelaySamples) * 0.005
                if abs(targetSamples - smoothedPreDelaySamples) < 0.01 {
                    smoothedPreDelaySamples = targetSamples
                }
            }
            if smoothedPreDelaySamples > 0.05 {
                let iDelay = Int(smoothedPreDelaySamples)
                let frac = smoothedPreDelaySamples - Float(iDelay)
                let i0 = (preWriteIdx &- iDelay) & preMask
                let i1 = (i0 &- 1) & preMask
                let l0 = memory[preOffL + i0]
                let r0 = memory[preOffR + i0]
                inL = l0 + (memory[preOffL + i1] - l0) * frac
                inR = r0 + (memory[preOffR + i1] - r0) * frac
            }
            preWriteIdx = (preWriteIdx &+ 1) & preMask
        }

        let mod = modulation.isFinite ? min(1, max(0, modulation)) : 0
        if mod > 0.0001 {
            if (modTick & 15) == 0 {
                let inc = Float(16.0 / max(8_000.0, allocatedRate) * 2.0 * Double.pi)
                modPhaseL += inc * 0.95
                modPhaseR += inc * 1.17
                if modPhaseL >= Float.pi * 2 { modPhaseL -= Float.pi * 2 }
                if modPhaseR >= Float.pi * 2 { modPhaseR -= Float.pi * 2 }
                let targetL = sin(modPhaseL)
                let targetR = sin(modPhaseR)
                modSinStepL = (targetL - modSinL) * (1.0 / 16.0)
                modSinStepR = (targetR - modSinR) * (1.0 / 16.0)
            }
            modSinL += modSinStepL
            modSinR += modSinStepR
            modTick &+= 1
        }

        var wetL: Float = 0
        var wetR: Float = 0
        combOffL.withUnsafeBufferPointer { cOffLP in
            combOffR.withUnsafeBufferPointer { cOffRP in
                combLenL.withUnsafeBufferPointer { cLenLP in
                    combLenR.withUnsafeBufferPointer { cLenRP in
                        combIdxL.withUnsafeMutableBufferPointer { cIdxLP in
                            combIdxR.withUnsafeMutableBufferPointer { cIdxRP in
                                combFltL.withUnsafeMutableBufferPointer { cFltLP in
                                    combFltR.withUnsafeMutableBufferPointer { cFltRP in
                                        for i in 0..<8 {
                                            wetL += comb(memory, offset: cOffLP[i], length: cLenLP[i], index: &cIdxLP[i], filter: &cFltLP[i], input: inL, feedback: feedback, damp1: damp1, damp2: damp2)
                                            wetR += comb(memory, offset: cOffRP[i], length: cLenRP[i], index: &cIdxRP[i], filter: &cFltRP[i], input: inR, feedback: feedback, damp1: damp1, damp2: damp2)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        if mod > 0.0001 {
            let depth = mod * 4.5 * rateScale
            let baseShift = max(1.0, 6.0 * rateScale)
            let modL0 = depth * modSinL
            let modR0 = depth * modSinR
            for i in 0..<4 {
                let sign: Float = (i & 1) == 0 ? 1.0 : -1.0
                wetL = allpassModulated(memory, offset: apOffL[i], length: apLenL[i], index: &apIdxL[i], input: wetL, tapShift: baseShift + sign * modL0)
                wetR = allpassModulated(memory, offset: apOffR[i], length: apLenR[i], index: &apIdxR[i], input: wetR, tapShift: baseShift + sign * modR0)
            }
        } else {
            for i in 0..<4 {
                wetL = allpass(memory, offset: apOffL[i], length: apLenL[i], index: &apIdxL[i], input: wetL)
                wetR = allpass(memory, offset: apOffR[i], length: apLenR[i], index: &apIdxR[i], input: wetR)
            }
        }
        // Unity-gain Schroeder allpasses remove +17.75 dB metallic ringing peaks; 0.24 keeps lush wet balance.
        let outL = wetL * 0.24
        let outR = wetR * 0.24
        return (outL.isFinite ? outL : 0, outR.isFinite ? outR : 0)
    }

    private func scaled(_ base: Int, rate: Double) -> Int {
        var n = max(8, Int((Double(base) * rate / 44_100.0).rounded()))
        // At non-44.1k rates, nudge even lengths to odd so comb/allpass modes stay mutually prime.
        if abs(rate - 44_100.0) >= 0.5 && (n & 1) == 0 { n += 1 }
        return n
    }

    @inline(__always)
    private func comb(
        _ memory: UnsafeMutablePointer<Float>,
        offset: Int,
        length: Int,
        index: inout Int,
        filter: inout Float,
        input: Float,
        feedback: Float,
        damp1: Float,
        damp2: Float
    ) -> Float {
        let at = offset + index
        var output = memory[at]
        if abs(output) < 1e-20 || !output.isFinite { output = 0 }
        filter = output * damp2 + filter * damp1
        if abs(filter) < 1e-20 || !filter.isFinite { filter = 0 }
        memory[at] = input + filter * feedback
        index += 1
        if index >= length { index = 0 }
        return output
    }

    /// True unity-gain Schroeder allpass: H(z) = (-g + z^-D) / (1 - g*z^-D), |H(e^jw)| == 1.
    @inline(__always)
    private func allpass(
        _ memory: UnsafeMutablePointer<Float>,
        offset: Int,
        length: Int,
        index: inout Int,
        input: Float
    ) -> Float {
        let at = offset + index
        var buf = memory[at]
        if abs(buf) < 1e-20 || !buf.isFinite { buf = 0 }
        let w = input + buf * 0.5
        let output = buf - 0.5 * w
        memory[at] = w
        index += 1
        if index >= length { index = 0 }
        return output
    }

    @inline(__always)
    private func allpassModulated(
        _ memory: UnsafeMutablePointer<Float>,
        offset: Int,
        length: Int,
        index: inout Int,
        input: Float,
        tapShift: Float
    ) -> Float {
        let clampedShift = max(1.0, min(Float(length - 2), tapShift))
        let baseShift = Int(clampedShift)
        let frac = clampedShift - Float(baseShift)
        var i0 = index + baseShift
        if i0 >= length { i0 -= length }
        var i1 = i0 + 1
        if i1 >= length { i1 -= length }
        let b0 = memory[offset + i0]
        let b1 = memory[offset + i1]
        var buf = b0 + (b1 - b0) * frac
        if abs(buf) < 1e-20 || !buf.isFinite { buf = 0 }
        let w = input + buf * 0.5
        let output = buf - 0.5 * w
        memory[offset + index] = w
        index += 1
        if index >= length { index = 0 }
        return output
    }
}
