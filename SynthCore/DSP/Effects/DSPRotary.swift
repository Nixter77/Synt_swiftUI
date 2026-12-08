//
//  DSPRotary.swift
//  SynthCore
//
//  Optional Leslie-style rotor. Off in the engine skips this entirely, so the
//  insert chain stays bit-exact. The delay buffer and sine table are built
//  once; process does not allocate and does not call exp or pow.
//

import Foundation

public final class DSPRotary {
    private static let tableSize = 1024
    private static let tableMask = 1023
    private static let sine: [Float] = {
        (0..<tableSize).map { i in
            Float(sin(2 * Double.pi * Double(i) / Double(tableSize)))
        }
    }()

    private static let bufferSize = 4096
    private static let bufferMask = 4095

    // Separate crossover-split horn (high) and drum (low) Doppler delay lines
    private let bufferL: UnsafeMutablePointer<Float>
    private let bufferR: UnsafeMutablePointer<Float>
    private var writeIndex = 0
    private var sampleRate: Float = 44_100
    private var lpCoeff: Float = 0.1
    private var low: Float = 0
    private var hornPhase: Float = 0
    private var drumPhase: Float = 0.2
    private var hornHz: Float = 0
    private var drumHz: Float = 0
    private var speedsPrimed: Bool = false

    public init(sampleRate: Double = 44_100) {
        // Eagerly evaluate static sine table on init so render thread never creates it.
        _ = Self.sine[0]
        bufferL = .allocate(capacity: Self.bufferSize)
        bufferL.initialize(repeating: 0, count: Self.bufferSize)
        bufferR = .allocate(capacity: Self.bufferSize)
        bufferR.initialize(repeating: 0, count: Self.bufferSize)
        setSampleRate(sampleRate)
    }

    deinit {
        bufferL.deallocate()
        bufferR.deallocate()
    }

    /// Main thread or sample-rate change only. Does not grow the delay buffer.
    public func setSampleRate(_ rate: Double) {
        guard rate > 1 else { return }
        sampleRate = Float(rate)
        let fc = 800.0
        lpCoeff = Float(1 - exp(-2 * Double.pi * fc / rate))
        if lpCoeff < 0 { lpCoeff = 0 }
        if lpCoeff > 1 { lpCoeff = 1 }
    }

    public func reset() {
        for i in 0..<Self.bufferSize {
            bufferL[i] = 0
            bufferR[i] = 0
        }
        writeIndex = 0
        low = 0
        hornPhase = 0
        drumPhase = 0.2
        hornHz = 0
        drumHz = 0
        speedsPrimed = false
    }

    /// Place the rotors on their targets. Call from preset load/switch, not per sample.
    public func snapSpeeds(hornSlow: Float, hornFast: Float, drumSlow: Float, drumFast: Float, fast: Bool) {
        hornHz = fast ? hornFast : hornSlow
        drumHz = fast ? drumFast : drumSlow
        speedsPrimed = true
    }

    public func process(
        inputL: Float,
        inputR: Float,
        hornSlow: Float,
        hornFast: Float,
        drumSlow: Float,
        drumFast: Float,
        fast: Bool,
        drive: Float,
        mix: Float,
        accelHz: Float
    ) -> (Float, Float) {
        if !inputL.isFinite || !inputR.isFinite { return (0, 0) }
        let wetMix = Self.clamp01(mix)
        if wetMix <= 0 { return (inputL, inputR) }
        let sr = sampleRate
        if sr < 2 { return (inputL, inputR) }

        let hornTarget = (fast ? hornFast : hornSlow).isFinite ? max(0, min(20, fast ? hornFast : hornSlow)) : 0.7
        let drumTarget = (fast ? drumFast : drumSlow).isFinite ? max(0, min(20, fast ? drumFast : drumSlow)) : 0.55
        if !speedsPrimed {
            hornHz = hornTarget
            drumHz = drumTarget
            speedsPrimed = true
        } else {
            let step = (accelHz.isFinite ? max(0, accelHz) : 2.0) / sr
            hornHz = Self.slew(hornHz, hornTarget, step)
            drumHz = Self.slew(drumHz, drumTarget, step)
        }

        // Crossover split (~800 Hz): bufferL carries horn (high band), bufferR carries drum (low band).
        let mono = flush(0.5 * (inputL + inputR))
        low = flush(low + lpCoeff * (mono - low))
        let high = flush(mono - low)

        hornPhase = Self.wrap(hornPhase + hornHz / sr)
        drumPhase = Self.wrap(drumPhase + drumHz / sr)

        bufferL[writeIndex] = high
        bufferR[writeIndex] = low

        // Physical Leslie Doppler: opposite L/R microphone pickups; closest point = shortest delay & loudest gain.
        let hornPhaseR = Self.wrap(hornPhase + 0.37)
        let drumPhaseR = Self.wrap(drumPhase + 0.61)
        let sinHornL = Self.sineSample(hornPhase)
        let sinHornR = Self.sineSample(hornPhaseR)
        let sinDrumL = Self.sineSample(drumPhase)
        let sinDrumR = Self.sineSample(drumPhaseR)

        let base = sr * 0.0022
        let hornDelayL = base - sr * 0.0011 * sinHornL
        let hornDelayR = base - sr * 0.0011 * sinHornR
        let drumDelayL = base - sr * 0.00055 * sinDrumL
        let drumDelayR = base - sr * 0.00055 * sinDrumR

        let hornL = readHermite(from: bufferL, delay: hornDelayL)
        let hornR = readHermite(from: bufferL, delay: hornDelayR)
        let drumL = readHermite(from: bufferR, delay: drumDelayL)
        let drumR = readHermite(from: bufferR, delay: drumDelayR)

        let hornGainL = 0.62 + 0.38 * sinHornL
        let hornGainR = 0.62 + 0.38 * sinHornR
        let drumGainL = 0.74 + 0.26 * sinDrumL
        let drumGainR = 0.74 + 0.26 * sinDrumR

        var wetL = flush(hornL * hornGainL + drumL * drumGainL)
        var wetR = flush(hornR * hornGainR + drumR * drumGainR)
        wetL = shape(wetL, drive: drive)
        wetR = shape(wetR, drive: drive)

        writeIndex = (writeIndex &+ 1) & Self.bufferMask

        let dry = 1 - wetMix
        return (
            flush(inputL * dry + wetL * wetMix),
            flush(inputR * dry + wetR * wetMix)
        )
    }

    @inline(__always)
    private func readHermite(from buffer: UnsafeMutablePointer<Float>, delay: Float) -> Float {
        guard delay.isFinite else { return 0 }
        let clamped = min(max(delay, 2.0), Float(Self.bufferSize - 4))
        let pos = Float(writeIndex) - clamped
        let floored = floor(pos)
        let frac = pos - floored
        let i0 = Int(floored) & Self.bufferMask
        let im1 = (i0 &- 1) & Self.bufferMask
        let i1 = (i0 &+ 1) & Self.bufferMask
        let i2 = (i0 &+ 2) & Self.bufferMask
        let ym1 = buffer[im1]
        let y0 = buffer[i0]
        let y1 = buffer[i1]
        let y2 = buffer[i2]
        let c0 = y0
        let c1 = 0.5 * (y1 - ym1)
        let c2 = ym1 - 2.5 * y0 + 2.0 * y1 - 0.5 * y2
        let c3 = 0.5 * (y2 - ym1) + 1.5 * (y0 - y1)
        return flush(((c3 * frac + c2) * frac + c1) * frac + c0)
    }

    private func shape(_ x: Float, drive: Float) -> Float {
        let d = max(0, drive)
        if d <= 0.0001 { return x }
        let y = x * (1 + d * 6)
        let ax = abs(y)
        return flush(y / (1 + ax))
    }

    private func flush(_ x: Float) -> Float {
        if !x.isFinite || abs(x) < 1.0e-15 { return 0 }
        return x
    }

    private static func sineSample(_ phase: Float) -> Float {
        let scaled = phase * Float(tableSize)
        let i0 = Int(scaled) & tableMask
        let frac = scaled - Float(Int(scaled))
        let i1 = (i0 + 1) & tableMask
        let a = sine[i0]
        return a + (sine[i1] - a) * frac
    }

    private static func wrap(_ phase: Float) -> Float {
        guard phase.isFinite else { return 0 }
        var p = phase - floor(phase)
        if !p.isFinite || p < 0 || p >= 1 { p = 0 }
        return p
    }

    private static func slew(_ current: Float, _ target: Float, _ step: Float) -> Float {
        let delta = target - current
        if abs(delta) <= step { return target }
        return current + (delta > 0 ? step : -step)
    }

    private static func blend(_ slow: Float, _ fast: Float, _ amount: Float) -> Float {
        return slow + (fast - slow) * amount
    }

    private static func clamp01(_ value: Float) -> Float {
        if value <= 0 { return 0 }
        if value >= 1 { return 1 }
        return value
    }
}
