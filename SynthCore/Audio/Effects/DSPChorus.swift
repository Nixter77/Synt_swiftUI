//
//  DSPChorus.swift
//  Synt_swiftUI
//

import Foundation

public class DSPChorus {
    private var bufferL: [Float]
    private var bufferR: [Float]
    private var writeIndex: Int = 0
    private var bufferSize: Int
    private var bufferMask: Int
    
    public var rate: Float = 1.5
    public var depth: Float = 0.5 // 0..1 corresponds to 0..maxDelay modulation
    public var mix: Float = 0.5
    public var stereo: Bool = true {
        didSet {
            if stereo && !oldValue {
                phaseR = phaseL + Double.pi / 2.0
                if phaseR >= 2.0 * Double.pi { phaseR -= 2.0 * Double.pi }
            } else if !stereo && oldValue {
                phaseR = phaseL
            }
        }
    }
    public var chorusStereo: Bool {
        get { stereo }
        set { stereo = newValue }
    }
    /// Off leaves `process` on the chorus body, including the mix early-out.
    public var flanger: Bool = false
    public var feedback: Float = 0
    /// Off leaves the chorus or flanger path alone.
    public var ensemble: Bool = false
    private var phaseE2: Double = 2.094
    private var phaseE3: Double = 4.189
    private var dcXL: Float = 0, dcYL: Float = 0
    private var dcXR: Float = 0, dcYR: Float = 0
    private var dcPole: Float = 0.998576
    
    // Internal LFO state
    private var phaseL: Double = 0.0
    private var phaseR: Double = Double.pi / 2.0 // 90 degree offset for stereo
    
    private let maxDelaySeconds: Double = 0.050 // 50ms max delay
    private var sampleRate: Double
    
    private static func nextPowerOfTwo(_ n: Int) -> Int {
        var p = 256
        while p < n { p <<= 1 }
        return p
    }

    public init(sampleRate: Double = 44100.0) {
        self.sampleRate = sampleRate
        let pow2 = Self.nextPowerOfTwo(Int(sampleRate * maxDelaySeconds) + 100)
        self.bufferSize = pow2
        self.bufferMask = pow2 - 1
        self.bufferL = Array(repeating: 0.0, count: pow2)
        self.bufferR = Array(repeating: 0.0, count: pow2)
    }
    
    public func process(input: Float) -> (Float, Float) {
        process(inputL: input, inputR: input)
    }

    public func process(inputL: Float, inputR: Float, mix mixOverride: Float? = nil) -> (Float, Float) {
        let effMix = mixOverride ?? self.mix
        if ensemble { return processEnsemble(inputL: inputL, inputR: inputR, mix: effMix) }
        if flanger { return processFlanger(inputL: inputL, inputR: inputR, mix: effMix) }
        if effMix <= 0.001 { return (inputL, inputR) }
        
        // Write to buffer
        bufferL[writeIndex] = inputL
        bufferR[writeIndex] = inputR
        
        // Update LFO
        let phaseIncrement = (2.0 * Double.pi * Double(rate)) / sampleRate
        phaseL += phaseIncrement
        if phaseL >= 2.0 * Double.pi { phaseL -= 2.0 * Double.pi }

        if stereo {
            phaseR += phaseIncrement
            if phaseR >= 2.0 * Double.pi { phaseR -= 2.0 * Double.pi }
        } else {
            phaseR = phaseL
        }
        
        // Calculate delay modulation
        // Base delay typically 15-20ms. Modulation swings +/- depth.
        // Let's say center is 20ms, swing is depth * 5ms.
        let centerDelay = 0.020 // 20ms
        let modAmount = 0.005 // 5ms excursion
        
        let safeDepth = depth.isFinite ? max(0.0, min(1.0, Double(depth))) : 0.5
        let delayTimeL = centerDelay + modAmount * safeDepth * sin(phaseL)
        let delayTimeR = centerDelay + modAmount * safeDepth * sin(phaseR)
        
        let delayedL = readBuffer(buffer: bufferL, delaySeconds: delayTimeL)
        let delayedR = readBuffer(buffer: bufferR, delaySeconds: delayTimeR)
        
        // Mix
        // Wet = delayed, Dry = input
        let outL = inputL * (1.0 - effMix) + delayedL * effMix
        let outR = inputR * (1.0 - effMix) + delayedR * effMix
        
        // Advance write index
        writeIndex = (writeIndex + 1) & bufferMask
        
        return (outL, outR)
    }

    private func processFlanger(inputL: Float, inputR: Float, mix: Float? = nil) -> (Float, Float) {
        let safeInL = inputL.isFinite ? inputL : 0
        let safeInR = inputR.isFinite ? inputR : 0
        let effMix = mix ?? self.mix
        let fb = feedback.isFinite ? max(-0.95, min(0.95, feedback)) : 0
        if effMix <= 0.001 && abs(fb) <= 0.001 { return (safeInL, safeInR) }

        let phaseIncrement = (2.0 * Double.pi * Double(max(0.01, min(20, rate)))) / sampleRate
        phaseL += phaseIncrement
        if phaseL >= 2.0 * Double.pi { phaseL -= 2.0 * Double.pi }
        if stereo {
            phaseR += phaseIncrement
            if phaseR >= 2.0 * Double.pi { phaseR -= 2.0 * Double.pi }
        } else {
            phaseR = phaseL
        }

        let safeDepth = depth.isFinite ? max(0.0, min(1.0, Double(depth))) : 0.5
        let delayL = max(0.0003, 0.003 + 0.002 * safeDepth * sin(phaseL))
        let delayR = max(0.0003, 0.003 + 0.002 * safeDepth * sin(phaseR))
        let delayedL = readBuffer(buffer: bufferL, delaySeconds: delayL)
        let delayedR = readBuffer(buffer: bufferR, delaySeconds: delayR)

        // DC blocker + soft ceiling inside flanger feedback loop prevents DC latches and runaway peaks.
        var fbL = dcPole * (dcYL + delayedL - dcXL)
        var fbR = dcPole * (dcYR + delayedR - dcXR)
        if !fbL.isFinite || abs(fbL) < 1e-18 { fbL = 0 }
        if !fbR.isFinite || abs(fbR) < 1e-18 { fbR = 0 }
        dcXL = delayedL; dcYL = fbL
        dcXR = delayedR; dcYR = fbR

        bufferL[writeIndex] = AudioMath.cleanCeiling(safeInL + fbL * fb, knee: 0.95, ceiling: 1.4)
        bufferR[writeIndex] = AudioMath.cleanCeiling(safeInR + fbR * fb, knee: 0.95, ceiling: 1.4)
        let wet = max(0, min(1, effMix))
        let outL = safeInL * (1 - wet) + delayedL * wet
        let outR = safeInR * (1 - wet) + delayedR * wet
        writeIndex = (writeIndex + 1) & bufferMask
        return (outL.isFinite ? outL : safeInL, outR.isFinite ? outR : safeInR)
    }

    private func processEnsemble(inputL: Float, inputR: Float, mix: Float? = nil) -> (Float, Float) {
        let safeInL = inputL.isFinite ? inputL : 0
        let safeInR = inputR.isFinite ? inputR : 0
        let effMix = mix ?? self.mix
        if effMix <= 0.001 { return (safeInL, safeInR) }
        bufferL[writeIndex] = safeInL
        bufferR[writeIndex] = safeInR
        let increment = (2.0 * Double.pi * Double(max(0.05, min(20, rate))) * 0.35) / sampleRate
        phaseL += increment
        phaseE2 += increment * 1.37
        phaseE3 += increment * 0.81
        if phaseL >= 2.0 * Double.pi { phaseL -= 2.0 * Double.pi }
        if phaseE2 >= 2.0 * Double.pi { phaseE2 -= 2.0 * Double.pi }
        if phaseE3 >= 2.0 * Double.pi { phaseE3 -= 2.0 * Double.pi }

        // Respect depth (floor 0.35 so low depth retains rich ensemble sheen, scales up to 1.0)
        // and use true 120°/quadrature L/R phase opposition when stereo == true (no static Haas comb).
        let dScale = 0.35 + 0.65 * (depth.isFinite ? max(0.0, min(1.0, Double(depth))) : 0.5)
        let s1L = sin(phaseL), s2L = sin(phaseE2), s3L = sin(phaseE3)
        let d1L = 0.006 + 0.0014 * dScale * s1L
        let d2L = 0.0085 + 0.0018 * dScale * s2L
        let d3L = 0.011 + 0.0022 * dScale * s3L
        let wetL = (
            readBuffer(buffer: bufferL, delaySeconds: d1L)
            + readBuffer(buffer: bufferL, delaySeconds: d2L)
            + readBuffer(buffer: bufferL, delaySeconds: d3L)
        ) / 3
        let wetR: Float
        if stereo {
            let d1R = 0.006 + 0.0014 * dScale * cos(phaseL)
            let d2R = 0.0085 - 0.0018 * dScale * s2L
            let d3R = 0.011 + 0.0022 * dScale * cos(phaseE3)
            wetR = (
                readBuffer(buffer: bufferR, delaySeconds: d1R)
                + readBuffer(buffer: bufferR, delaySeconds: d2R)
                + readBuffer(buffer: bufferR, delaySeconds: d3R)
            ) / 3
        } else {
            wetR = (
                readBuffer(buffer: bufferR, delaySeconds: d1L)
                + readBuffer(buffer: bufferR, delaySeconds: d2L)
                + readBuffer(buffer: bufferR, delaySeconds: d3L)
            ) / 3
        }
        let wet = max(0, min(1, effMix))
        let outL = safeInL * (1 - wet) + wetL * wet
        let outR = safeInR * (1 - wet) + wetR * wet
        writeIndex = (writeIndex + 1) & bufferMask
        return (outL.isFinite ? outL : safeInL, outR.isFinite ? outR : safeInR)
    }
    
    @inline(__always)
    private func readBuffer(buffer: [Float], delaySeconds: Double) -> Float {
        let rawSamples = delaySeconds * sampleRate
        let delaySamples = max(2.0, min(Double(bufferSize - 4), rawSamples.isFinite ? rawSamples : 2.0))
        let readPos = Double(writeIndex) - delaySamples
        let floored = floor(readPos)
        let frac = Float(readPos - floored)
        let indexInt = Int(floored) & bufferMask

        let im1 = (indexInt &- 1) & bufferMask
        let i1 = (indexInt &+ 1) & bufferMask
        let i2 = (indexInt &+ 2) & bufferMask

        let ym1 = buffer[im1]
        let y0 = buffer[indexInt]
        let y1 = buffer[i1]
        let y2 = buffer[i2]

        let c0 = y0
        let c1 = 0.5 * (y1 - ym1)
        let c2 = ym1 - 2.5 * y0 + 2.0 * y1 - 0.5 * y2
        let c3 = 0.5 * (y2 - ym1) + 1.5 * (y0 - y1)

        return ((c3 * frac + c2) * frac + c1) * frac + c0
    }
    
    public func setSampleRate(_ newRate: Double) {
        let newRate = max(8_000, newRate)
        guard abs(newRate - sampleRate) > 0.5 else { return }
        sampleRate = newRate
        dcPole = Float(exp(-2.0 * Double.pi * 10.0 / newRate))
        let pow2 = Self.nextPowerOfTwo(Int(sampleRate * maxDelaySeconds) + 100)
        bufferSize = pow2
        bufferMask = pow2 - 1
        bufferL = Array(repeating: 0, count: pow2)
        bufferR = Array(repeating: 0, count: pow2)
        writeIndex = 0
    }

    public func reset() {
        // In place: reset runs on the render thread (no allocation, no free).
        for i in 0..<bufferL.count { bufferL[i] = 0 }
        for i in 0..<bufferR.count { bufferR[i] = 0 }
        writeIndex = 0
        phaseL = 0.0
        phaseR = stereo ? (Double.pi / 2.0) : 0.0
        phaseE2 = 2.094
        phaseE3 = 4.189
        dcXL = 0; dcYL = 0; dcXR = 0; dcYR = 0
    }
}
