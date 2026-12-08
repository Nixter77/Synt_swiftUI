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
    private var bufferSize: Int = 4096
    private var bufferMask: Int = 4095
    private var sampleRate: Double

    // Grain size scaled to sample rate (~46 ms: 2048 @ 44.1/48k, 4096 @ 88.2/96k, 8192 @ 192k)
    private var grainSize: Int = 2048
    private var phase: Double = 0.0

    // Pre-shift anti-aliasing LPF (~8.5 kHz, eliminates Nyquist foldback on +1 octave shift)
    private var preLpL: Float = 0.0
    private var preLpR: Float = 0.0
    private var preLpCoeff: Float = 0.55

    // Gentle ~9.5 kHz post warmth low-pass so octave tails bloom without HF fizz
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
        self.bufferL = []
        self.bufferR = []
        configureBuffersForRate()
        updateLPCoeff()
    }

    private func configureBuffersForRate() {
        let targetGrain = max(512, Int((0.046 * sampleRate).rounded()))
        var g = 512
        while g < targetGrain && g < 16384 { g <<= 1 }
        grainSize = g
        let needed = max(4096, g * 4)
        var b = 4096
        while b < needed { b <<= 1 }
        if bufferL.count != b {
            bufferSize = b
            bufferMask = b - 1
            bufferL = Array(repeating: 0.0, count: b)
            bufferR = Array(repeating: 0.0, count: b)
            writeIndex = 0
        }
    }

    private func updateLPCoeff() {
        let sr = max(8_000.0, sampleRate)
        // Pre-shift anti-aliasing filter stays well below Fs/4 so 2x octave shift never folds across Nyquist
        let preCutoff = min(8500.0, sr * 0.20)
        preLpCoeff = Float(1.0 - exp(-2.0 * Double.pi * preCutoff / sr))
        lpCoeff = Float(1.0 - exp(-2.0 * Double.pi * 9500.0 / sr))
    }

    /// Processes stereo input and returns +1 octave pitch-shifted signal.
    @inline(__always)
    public func process(inputL: Float, inputR: Float) -> (Float, Float) {
        let safeL = inputL.isFinite ? inputL : 0.0
        let safeR = inputR.isFinite ? inputR : 0.0

        // Anti-aliasing low-pass BEFORE writing delay ring prevents HF Nyquist foldback
        preLpL += preLpCoeff * (safeL - preLpL)
        preLpR += preLpCoeff * (safeR - preLpR)
        if !preLpL.isFinite || abs(preLpL) < 1e-18 { preLpL = 0 }
        if !preLpR.isFinite || abs(preLpR) < 1e-18 { preLpR = 0 }

        bufferL[writeIndex] = preLpL
        bufferR[writeIndex] = preLpR

        let grainD = Double(grainSize)
        let phaseInc = 1.0 / grainD
        phase += phaseInc
        if phase >= 1.0 { phase -= 1.0 }

        // Left channel dual grains (phase and phase + 0.5)
        let phaseAL = phase
        let delayAL = (1.0 - phaseAL) * grainD
        let winAL = grainWindow(phaseAL)
        let sAL = readHermite(buffer: bufferL, delay: delayAL)

        var phaseBL = phase + 0.5
        if phaseBL >= 1.0 { phaseBL -= 1.0 }
        let delayBL = (1.0 - phaseBL) * grainD
        let winBL = grainWindow(phaseBL)
        let sBL = readHermite(buffer: bufferL, delay: delayBL)

        // Right channel offset by 0.25 phase for smooth uncorrelated stereo shimmer
        var phaseAR = phase + 0.25
        if phaseAR >= 1.0 { phaseAR -= 1.0 }
        let delayAR = (1.0 - phaseAR) * grainD
        let winAR = grainWindow(phaseAR)
        let sAR = readHermite(buffer: bufferR, delay: delayAR)

        var phaseBR = phaseAR + 0.5
        if phaseBR >= 1.0 { phaseBR -= 1.0 }
        let delayBR = (1.0 - phaseBR) * grainD
        let winBR = grainWindow(phaseBR)
        let sBR = readHermite(buffer: bufferR, delay: delayBR)

        writeIndex = (writeIndex &+ 1) & bufferMask

        let rawL = sAL * winAL + sBL * winBL
        let rawR = sAR * winAR + sBR * winBR
        lpL += lpCoeff * (rawL - lpL)
        lpR += lpCoeff * (rawR - lpR)
        if !lpL.isFinite || abs(lpL) < 1e-18 { lpL = 0 }
        if !lpR.isFinite || abs(lpR) < 1e-18 { lpR = 0 }
        return (lpL, lpR)
    }

    @inline(__always)
    private func grainWindow(_ p: Double) -> Float {
        let scaled = p * 1024.0
        let i0 = Int(scaled) & 1023
        let i1 = (i0 &+ 1) & 1023
        let frac = Float(scaled - floor(scaled))
        let w0 = Self.hannLUT[i0]
        return w0 + (Self.hannLUT[i1] - w0) * frac
    }

    @inline(__always)
    private func readHermite(buffer: [Float], delay: Double) -> Float {
        let safeDelay = max(2.0, min(Double(bufferSize - 4), delay))
        let readPos = Double(writeIndex) - safeDelay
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

    public func setSampleRate(_ newRate: Double) {
        let safeRate = max(8_000, newRate)
        guard abs(safeRate - sampleRate) > 0.5 else { return }
        sampleRate = safeRate
        configureBuffersForRate()
        updateLPCoeff()
    }

    public func reset() {
        for i in 0..<bufferSize {
            bufferL[i] = 0.0
            bufferR[i] = 0.0
        }
        writeIndex = 0
        phase = 0.0
        preLpL = 0.0
        preLpR = 0.0
        lpL = 0.0
        lpR = 0.0
    }
}
