//
//  ShimmerProcessor.swift
//  Synt_swiftUI
//
//  Real-time dual-grain octave (+12 st) pitch shifter for shimmer reverb.
//  Zero allocation, zero lock on the audio render thread.
//

import Foundation

public final class ShimmerProcessor {
    private var bufferL: [Float]
    private var bufferR: [Float]
    private var writeIndex: Int = 0
    private let bufferSize: Int = 4096
    private let bufferMask: Int = 4095
    private var sampleRate: Double

    // Grain size: 1024 samples (~23 ms at 44.1 kHz)
    private let grainSize: Int = 1024
    private var phase: Double = 0.0

    // Gentle ~9.5 kHz warmth low-pass so octave tails bloom without HF fizz
    private var lpL: Float = 0.0
    private var lpR: Float = 0.0
    private var lpCoeff: Float = 0.72

    // Precomputed C1-smooth Hann (sin^2) LUT: hannLUT[i] + hannLUT[(i + 512) & 1023] == 1.0
    private static let hannLUT: [Float] = (0..<1024).map { i in
        let s = sin(Double.pi * Double(i) / 1024.0)
        return Float(s * s)
    }

    public init(sampleRate: Double = 44100.0) {
        self.sampleRate = max(8_000, sampleRate)
        self.bufferL = Array(repeating: 0.0, count: 4096)
        self.bufferR = Array(repeating: 0.0, count: 4096)
        updateLPCoeff()
    }

    private func updateLPCoeff() {
        let dt = 1.0 / max(8_000.0, sampleRate)
        lpCoeff = Float(min(0.95, 2.0 * Double.pi * 9500.0 * dt / (1.0 + 2.0 * Double.pi * 9500.0 * dt)))
    }

    /// Processes stereo input and returns +1 octave pitch-shifted signal.
    @inline(__always)
    public func process(inputL: Float, inputR: Float) -> (Float, Float) {
        bufferL[writeIndex] = inputL
        bufferR[writeIndex] = inputR

        let grainD = Double(grainSize)
        let phaseInc = 1.0 / grainD
        phase += phaseInc
        if phase >= 1.0 { phase -= 1.0 }

        // Grain A
        let phaseA = phase
        let delayA = (1.0 - phaseA) * grainD
        let winA = grainWindow(phaseA)
        let sAL = readBuffer(buffer: bufferL, delay: delayA)
        let sAR = readBuffer(buffer: bufferR, delay: delayA)

        // Grain B (offset by 0.5 phase)
        var phaseB = phase + 0.5
        if phaseB >= 1.0 { phaseB -= 1.0 }
        let delayB = (1.0 - phaseB) * grainD
        let winB = grainWindow(phaseB)
        let sBL = readBuffer(buffer: bufferL, delay: delayB)
        let sBR = readBuffer(buffer: bufferR, delay: delayB)

        writeIndex = (writeIndex &+ 1) & bufferMask

        let rawL = sAL * winA + sBL * winB
        let rawR = sAR * winA + sBR * winB
        lpL += lpCoeff * (rawL - lpL)
        lpR += lpCoeff * (rawR - lpR)
        if abs(lpL) < 1e-15 { lpL = 0 }
        if abs(lpR) < 1e-15 { lpR = 0 }
        return (lpL, lpR)
    }

    @inline(__always)
    private func grainWindow(_ p: Double) -> Float {
        let idx = Int(p * 1024.0) & 1023
        return Self.hannLUT[idx]
    }

    @inline(__always)
    private func readBuffer(buffer: [Float], delay: Double) -> Float {
        let readPos = Double(writeIndex) - delay
        let floored = floor(readPos)
        let frac = Float(readPos - floored)
        let indexInt = Int(floored) & bufferMask
        let nextIndex = (indexInt &+ 1) & bufferMask

        let s0 = buffer[indexInt]
        let s1 = buffer[nextIndex]
        return s0 + (s1 - s0) * frac
    }

    public func setSampleRate(_ newRate: Double) {
        sampleRate = max(8_000, newRate)
        updateLPCoeff()
    }

    public func reset() {
        for i in 0..<bufferSize {
            bufferL[i] = 0.0
            bufferR[i] = 0.0
        }
        writeIndex = 0
        phase = 0.0
        lpL = 0.0
        lpR = 0.0
    }
}
