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
        
        let delayTimeL = centerDelay + modAmount * Double(depth) * sin(phaseL)
        let delayTimeR = centerDelay + modAmount * Double(depth) * sin(phaseR)
        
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
        let effMix = mix ?? self.mix
        let fb = max(-0.95, min(0.95, feedback))
        if effMix <= 0.001 && abs(fb) <= 0.001 { return (inputL, inputR) }

        let phaseIncrement = (2.0 * Double.pi * Double(rate)) / sampleRate
        phaseL += phaseIncrement
        if phaseL >= 2.0 * Double.pi { phaseL -= 2.0 * Double.pi }
        if stereo {
            phaseR += phaseIncrement
            if phaseR >= 2.0 * Double.pi { phaseR -= 2.0 * Double.pi }
        } else {
            phaseR = phaseL
        }

        let delayL = max(0.0003, 0.003 + 0.002 * Double(depth) * sin(phaseL))
        let delayR = max(0.0003, 0.003 + 0.002 * Double(depth) * sin(phaseR))
        let delayedL = readBuffer(buffer: bufferL, delaySeconds: delayL)
        let delayedR = readBuffer(buffer: bufferR, delaySeconds: delayR)
        bufferL[writeIndex] = inputL + delayedL * fb
        bufferR[writeIndex] = inputR + delayedR * fb
        let wet = max(0, min(1, effMix))
        let outL = inputL * (1 - wet) + delayedL * wet
        let outR = inputR * (1 - wet) + delayedR * wet
        writeIndex = (writeIndex + 1) & bufferMask
        return (outL, outR)
    }

    private func processEnsemble(inputL: Float, inputR: Float, mix: Float? = nil) -> (Float, Float) {
        let effMix = mix ?? self.mix
        if effMix <= 0.001 { return (inputL, inputR) }
        bufferL[writeIndex] = inputL
        bufferR[writeIndex] = inputR
        let increment = (2.0 * Double.pi * Double(max(0.05, rate)) * 0.35) / sampleRate
        phaseL += increment
        phaseE2 += increment * 1.37
        phaseE3 += increment * 0.81
        if phaseL >= 2.0 * Double.pi { phaseL -= 2.0 * Double.pi }
        if phaseE2 >= 2.0 * Double.pi { phaseE2 -= 2.0 * Double.pi }
        if phaseE3 >= 2.0 * Double.pi { phaseE3 -= 2.0 * Double.pi }
        let d1 = 0.006 + 0.0014 * sin(phaseL)
        let d2 = 0.0085 + 0.0018 * sin(phaseE2)
        let d3 = 0.011 + 0.0022 * sin(phaseE3)
        let wetL = (
            readBuffer(buffer: bufferL, delaySeconds: d1)
            + readBuffer(buffer: bufferL, delaySeconds: d2)
            + readBuffer(buffer: bufferL, delaySeconds: d3)
        ) / 3
        let wetR = (
            readBuffer(buffer: bufferR, delaySeconds: d1 + 0.0007)
            + readBuffer(buffer: bufferR, delaySeconds: d2)
            + readBuffer(buffer: bufferR, delaySeconds: max(0.0003, d3 - 0.0007))
        ) / 3
        let wet = max(0, min(1, effMix))
        let outL = inputL * (1 - wet) + wetL * wet
        let outR = inputR * (1 - wet) + wetR * wet
        writeIndex = (writeIndex + 1) & bufferMask
        return (outL, outR)
    }
    
    @inline(__always)
    private func readBuffer(buffer: [Float], delaySeconds: Double) -> Float {
        let delaySamples = delaySeconds * sampleRate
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
    }
}
