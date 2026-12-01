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

    private var memory: UnsafeMutablePointer<Float>?
    private var memoryCount = 0
    private var allocatedRate: Double = 0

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

    // Control-rate quadrature allpass modulation state
    private var modPhaseL: Float = 0.0
    private var modPhaseR: Float = Float.pi * 0.5
    private var modSinL: Float = 0.0
    private var modSinR: Float = 1.0
    private var modTick: Int = 0

    public var isAllocated: Bool { memory != nil }

    deinit {
        memory?.deallocate()
    }

    /// Main thread or `allocateRenderResources`. Never call from the render callback.
    public func allocate(sampleRate: Double) {
        let rate = min(192_000, max(8_000, sampleRate))
        if memory != nil && abs(rate - allocatedRate) < 0.5 { return }
        allocatedRate = rate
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

        let mem = UnsafeMutablePointer<Float>.allocate(capacity: cursor)
        mem.initialize(repeating: 0, count: cursor)
        let oldMemory = memory
        memory = mem
        memoryCount = cursor
        reset()
        oldMemory?.deallocate()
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
            modTick = 0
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
        let roomClamped = min(1, max(0, room))
        let feedback = min(0.96, 0.28 + 0.68 * roomClamped)
        let damp1 = min(0.95, max(0, damp))
        let damp2 = 1 - damp1
        var inL = inputL * 0.30 + inputR * 0.14
        var inR = inputR * 0.30 + inputL * 0.14
        if abs(inL) < 1e-20 { inL = 0 }
        if abs(inR) < 1e-20 { inR = 0 }

        if preDelayMs > 0.05 && preLen >= 8 {
            memory[preOffL + preWriteIdx] = inL
            memory[preOffR + preWriteIdx] = inR
            let delaySamples = min(Float(preLen - 2), max(0, preDelayMs) * 0.001 * Float(allocatedRate))
            let iDelay = Int(delaySamples)
            let frac = delaySamples - Float(iDelay)
            let i0 = (preWriteIdx &- iDelay) & preMask
            let i1 = (i0 &- 1) & preMask
            let l0 = memory[preOffL + i0]
            let r0 = memory[preOffR + i0]
            inL = l0 + (memory[preOffL + i1] - l0) * frac
            inR = r0 + (memory[preOffR + i1] - r0) * frac
            preWriteIdx = (preWriteIdx &+ 1) & preMask
        }

        let mod = min(1, max(0, modulation))
        if mod > 0.0001 {
            if (modTick & 15) == 0 {
                let inc = Float(16.0 / max(8_000.0, allocatedRate) * 2.0 * Double.pi)
                modPhaseL += inc * 0.95
                modPhaseR += inc * 1.17
                if modPhaseL >= Float.pi * 2 { modPhaseL -= Float.pi * 2 }
                if modPhaseR >= Float.pi * 2 { modPhaseR -= Float.pi * 2 }
                modSinL = sin(modPhaseL)
                modSinR = sin(modPhaseR)
            }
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
            let depth = mod * 4.5
            let modL0 = depth * modSinL
            let modR0 = depth * modSinR
            for i in 0..<4 {
                let sign: Float = (i & 1) == 0 ? 1.0 : -1.0
                wetL = allpassModulated(memory, offset: apOffL[i], length: apLenL[i], index: &apIdxL[i], input: wetL, tapShift: 6.0 + sign * modL0)
                wetR = allpassModulated(memory, offset: apOffR[i], length: apLenR[i], index: &apIdxR[i], input: wetR, tapShift: 6.0 + sign * modR0)
            }
        } else {
            for i in 0..<4 {
                wetL = allpass(memory, offset: apOffL[i], length: apLenL[i], index: &apIdxL[i], input: wetL)
                wetR = allpass(memory, offset: apOffR[i], length: apLenR[i], index: &apIdxR[i], input: wetR)
            }
        }
        return (wetL * 0.18, wetR * 0.18)
    }

    private func scaled(_ base: Int, rate: Double) -> Int {
        max(8, Int((Double(base) * rate / 44_100.0).rounded()))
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
        if abs(output) < 1e-20 { output = 0 }
        filter = output * damp2 + filter * damp1
        if abs(filter) < 1e-20 { filter = 0 }
        memory[at] = input + filter * feedback
        index += 1
        if index >= length { index = 0 }
        return output
    }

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
        if abs(buf) < 1e-20 { buf = 0 }
        let output = -input + buf
        memory[at] = input + buf * 0.5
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
        if abs(buf) < 1e-20 { buf = 0 }
        let output = -input + buf
        memory[offset + index] = input + buf * 0.5
        index += 1
        if index >= length { index = 0 }
        return output
    }
}
