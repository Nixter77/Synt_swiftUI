//
//  Oscillator.swift
//  Synt_swiftUI
//

import Foundation

public struct Oscillator {
    public var waveform: WaveformType = .sawtooth
    public var volume: Float = 0.7
    public var octave: Int = 0
    public var detune: Float = 0.0
    public var pulseWidth: Float = 0.5 // For Square wave (PWM)

    /// Shared wavetable engine (owned by AudioEngine). Only used when `waveform == .wavetable`.
    /// SYNT_22 Stage 2: unowned(unsafe) so copying this struct (once per voice per sample on render)
    /// is a plain memcpy — a strong ref made every copy a retain/release pair (the "ARC in
    /// generateSample" item). The owner (AudioEngine, which holds `wavetableEngine1/2` strongly
    /// for its whole life) must keep the engine alive while this oscillator can use it.
    /// SYNT_23 R19-1: the setter is internal — outside SynthCore nobody can hand in a temporary
    /// engine (it would dangle silently). Inside SynthCore only AudioEngine wires its own
    /// `wavetableEngine1/2`; tests (@testable) must keep the engine alive (withExtendedLifetime).
    public internal(set) unowned(unsafe) var wavetableEngine: WavetableOscillator? = nil
    /// Morph 0…1 across wavetable frames (smoothed inside the engine).
    public var wavetableMorph: Float = 0.0
    public var wavetableSampleRate: Double = 44100.0

    public func generateSample(
        phase: Double,
        phaseIncrement: Double,
        noiseValue: Float = 0.0,
        pulseWidthOverride: Float? = nil,
        pullWavetable: Bool = true,
        frameOffset: Float = 0
    ) -> Float {
        let sample: Float
        let twoPi = AudioMath.twoPi
        let normalizedPhase = phase / twoPi
        let normalizedIncrement = phaseIncrement / twoPi
        let pw = Double(max(0.05, min(0.95, pulseWidthOverride ?? pulseWidth)))

        switch waveform {
        case .sine:
            sample = Float(sin(phase))

        case .sawtooth:
            // Naive Sawtooth: 2 * phase - 1
            var value = 2.0 * normalizedPhase - 1.0

            // Apply PolyBLEP correction for discontinuity at phase 0/1
            value -= Self.polyBLEP(t: normalizedPhase, dt: normalizedIncrement)

            sample = Float(value)

        case .square:
            // Variable Pulse Width Square
            // 1 if phase < pw, else -1
            var value = normalizedPhase < pw ? 1.0 : -1.0

            // PolyBLEP for rising edge at 0
            value += Self.polyBLEP(t: normalizedPhase, dt: normalizedIncrement)

            // PolyBLEP for falling edge at pulseWidth
            var phaseShifted = normalizedPhase - pw
            if phaseShifted < 0.0 { phaseShifted += 1.0 }

            value -= Self.polyBLEP(t: phaseShifted, dt: normalizedIncrement)

            sample = Float(value)

        case .triangle:
            // Naive triangle has slope breaks at 0 and 0.5 — those alias.
            // PolyBLAMP (integral of the same 2-point PolyBLEP as saw/square)
            // rounds only those corners. Mid-slope is unchanged.
            var value = 4.0 * abs(normalizedPhase - 0.5) - 1.0
            value += 8.0 * Self.polyBLAMP(t: normalizedPhase, dt: normalizedIncrement)
            var half = normalizedPhase - 0.5
            if half < 0 { half += 1.0 }
            value -= 8.0 * Self.polyBLAMP(t: half, dt: normalizedIncrement)
            sample = Float(value)

        case .noise:
            sample = noiseValue

        case .wavetable:
            // Raw table sample (no engine volume) → single volume multiply below.
            // Morph is advanced once per audio sample in AudioEngine, not per voice.
            if let engine = wavetableEngine {
                // SYNT_24 Stage 2: the engine render already pulled this sample (advanceMorph).
                sample = pullWavetable
                    ? engine.generateSample(phase: phase, phaseIncrement: phaseIncrement, sampleRate: wavetableSampleRate, frameOffset: frameOffset)
                    : engine.generateSampleNoPull(phase: phase, phaseIncrement: phaseIncrement, sampleRate: wavetableSampleRate, frameOffset: frameOffset)
            } else {
                // Fallback if engine not attached — keep signal finite
                sample = Float(sin(phase))
            }
        }

        // Single gain stage for all waveforms (including wavetable).
        return sample * volume
    }

    /// Band-limited 2-point PolyBLEP hard-sync generator for OSC 2 slaved to OSC 1 wraps.
    /// Applies any causal post-step residual queued from the previous master reset, suppresses
    /// natural wrap BLEPs pre-empted by master reset, and queues next-sample post-step BLEP.
    @inline(__always)
    public func generateSyncedSample(
        phase2: Double,
        phaseInc2: Double,
        masterPhase1: Double,
        masterInc1: Double,
        noiseValue: Float = 0.0,
        pulseWidthOverride: Float? = nil,
        pullWavetable: Bool = true,
        frameOffset: Float = 0,
        syncBlebPending: inout Float,
        syncSuppressStartBLEP: inout Bool
    ) -> Float {
        guard waveform == .sawtooth || waveform == .square || waveform == .triangle || waveform == .sine else {
            syncBlebPending = 0
            syncSuppressStartBLEP = false
            return generateSample(
                phase: phase2,
                phaseIncrement: phaseInc2,
                noiseValue: noiseValue,
                pulseWidthOverride: pulseWidthOverride,
                pullWavetable: pullWavetable,
                frameOffset: frameOffset
            )
        }

        let twoPi = AudioMath.twoPi
        let t1 = masterPhase1 / twoPi
        let dt1 = masterInc1 / twoPi
        let t2 = phase2 / twoPi
        let dt2 = phaseInc2 / twoPi
        let pw = Double(max(0.05, min(0.95, pulseWidthOverride ?? pulseWidth)))

        let suppressStart = syncSuppressStartBLEP
        let pendingBleb = syncBlebPending
        syncSuppressStartBLEP = false
        syncBlebPending = 0

        let nextPhase1 = masterPhase1 + masterInc1
        let masterResets = masterInc1 > 0 && masterInc1 < twoPi && nextPhase1 >= twoPi
        var dAfterReset: Double = 0
        var masterResetStepBeforeEndWrap = false
        var slaveValueBeforeReset: Double = 0
        var naturalWrapPostBleb: Float = 0

        if masterResets {
            dAfterReset = max(0.0, min(1.0, (nextPhase1 - twoPi) / masterInc1))
            let raw2AtReset = t2 + (1.0 - dAfterReset) * dt2
            if raw2AtReset < 1.0 {
                masterResetStepBeforeEndWrap = true
                slaveValueBeforeReset = Self.naiveValue(waveform: waveform, t: raw2AtReset, pw: pw)
            } else {
                let wrapped = raw2AtReset - floor(raw2AtReset)
                slaveValueBeforeReset = Self.naiveValue(waveform: waveform, t: wrapped, pw: pw)
                let dNat = dt2 > 0 ? max(0.0, min(1.0, (t2 + dt2 - 1.0) / dt2)) : 0.0
                let oneMinusDNat = 1.0 - dNat
                let deltaNat: Double = (waveform == .sawtooth) ? -2.0 : (waveform == .square ? 2.0 : 0.0)
                naturalWrapPostBleb = Float(-0.5 * deltaNat * oneMinusDNat * oneMinusDNat) * volume
            }
        }

        var value: Double
        switch waveform {
        case .sine:
            value = sin(phase2)
        case .sawtooth:
            value = 2.0 * t2 - 1.0
            if !suppressStart && t2 < dt2 {
                value -= Self.polyBLEP(t: t2, dt: dt2)
            }
            if !masterResetStepBeforeEndWrap && t2 > 1.0 - dt2 {
                value -= Self.polyBLEP(t: t2, dt: dt2)
            }
        case .square:
            value = t2 < pw ? 1.0 : -1.0
            if !suppressStart && t2 < dt2 {
                value += Self.polyBLEP(t: t2, dt: dt2)
            }
            if !masterResetStepBeforeEndWrap && t2 > 1.0 - dt2 {
                value += Self.polyBLEP(t: t2, dt: dt2)
            }
            var phaseShifted = t2 - pw
            if phaseShifted < 0.0 { phaseShifted += 1.0 }
            if !(masterResetStepBeforeEndWrap && t2 + (1.0 - dAfterReset) * dt2 < pw) {
                value -= Self.polyBLEP(t: phaseShifted, dt: dt2)
            }
        case .triangle:
            value = 4.0 * abs(t2 - 0.5) - 1.0
            if !suppressStart && t2 < dt2 {
                value += 8.0 * Self.polyBLAMP(t: t2, dt: dt2)
            }
            if !masterResetStepBeforeEndWrap && t2 > 1.0 - dt2 {
                value += 8.0 * Self.polyBLAMP(t: t2, dt: dt2)
            }
            var half = t2 - 0.5
            if half < 0 { half += 1.0 }
            value -= 8.0 * Self.polyBLAMP(t: half, dt: dt2)
        case .noise, .wavetable:
            value = 0
        }

        var out = Float(value) * volume + pendingBleb
        if masterResets {
            let yAfter = Self.naiveValue(waveform: waveform, t: 0.0, pw: pw)
            let deltaY = yAfter - slaveValueBeforeReset
            if deltaY != 0 {
                let oneMinusD = 1.0 - dAfterReset
                out += Float(0.5 * deltaY * dAfterReset * dAfterReset) * volume
                syncBlebPending = naturalWrapPostBleb + Float(-0.5 * deltaY * oneMinusD * oneMinusD) * volume
            } else if naturalWrapPostBleb != 0 {
                syncBlebPending = naturalWrapPostBleb
            }
            syncSuppressStartBLEP = true
        }
        return out
    }

    @inline(__always)
    private static func naiveValue(waveform: WaveformType, t: Double, pw: Double) -> Double {
        switch waveform {
        case .sine: return sin(t * AudioMath.twoPi)
        case .sawtooth: return 2.0 * t - 1.0
        case .square: return t < pw ? 1.0 : -1.0
        case .triangle: return 4.0 * abs(t - 0.5) - 1.0
        case .noise, .wavetable: return 0.0
        }
    }
    
    // PolyBLEP (Polynomial Band-Limited Step) function
    // t: normalized phase [0, 1]
    // dt: normalized phase increment
    internal static func polyBLEP(t: Double, dt: Double) -> Double {
        guard dt > 0.0 && dt < 1.0 else { return 0.0 }

        // Discontinuity at 0 (or 1)
        
        // 0 < t < dt: Interpolate beginning of step
        if t < dt {
            let u = t / dt
            return u + u - u * u - 1.0
        }
        // 1 - dt < t < 1: Interpolate end of step
        else if t > 1.0 - dt {
            let u = (t - 1.0) / dt
            return u * u + u + u + 1.0
        }
        
        return 0.0
    }

    /// 2-point PolyBLAMP residual for a unit slope change. Matches `polyBLEP`.
    internal static func polyBLAMP(t: Double, dt: Double) -> Double {
        guard dt > 0.0 && dt < 1.0 else { return 0.0 }
        if t < dt {
            let u = t / dt
            return dt * ((u * u * u) / 3.0 - u * u + u - 1.0 / 3.0)
        }
        if t > 1.0 - dt {
            let u = (t - 1.0) / dt
            return dt * ((u * u * u) / 3.0 + u * u + u + 1.0 / 3.0)
        }
        return 0.0
    }

    public func frequencyWithModifiers(_ baseFrequency: Double) -> Double {
        var frequency = baseFrequency

        if octave != 0 {
            frequency *= pow(2.0, Double(octave))
        }

        if detune != 0 {
            frequency = AudioMath.detuneFrequency(frequency, cents: detune)
        }

        return frequency
    }
}

