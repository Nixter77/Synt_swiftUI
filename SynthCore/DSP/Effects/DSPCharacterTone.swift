//
//  DSPCharacterTone.swift
//  SynthCore
//
//  Output character contour (Warm / Bright). Gentle tone curve applied
//  right before final ceiling. Real-time safe: zero allocations, zero locks.
//

import Foundation

public enum CharacterMode: String, CaseIterable, Codable, Sendable {
    case off = "Off"
    case warm = "Warm"
    case bright = "Bright"
    case air = "Air"
}

public final class DSPCharacterTone: @unchecked Sendable {
    // 1-pole low and high filters for shelving tone curves
    private var lowState: Float = 0.0
    private var highState: Float = 0.0
    private var dcX: Float = 0.0
    private var dcY: Float = 0.0

    private var coeffSampleRate: Float = -1
    private var coeffMode: CharacterMode = .off
    private var lowAlpha: Float = 0
    private var highAlpha: Float = 0
    private var dcPole: Float = 0

    public init() {}

    public func reset() {
        lowState = 0.0
        highState = 0.0
        dcX = 0.0
        dcY = 0.0
    }

    /// Poles and the warm DC coefficient. Recomputed when the rate or mode changes, not per sample.
    private func refreshCoeffs(mode: CharacterMode, sampleRate: Float) {
        let sr = max(22050.0, sampleRate)
        if coeffSampleRate == sr && coeffMode == mode { return }
        if coeffMode != mode {
            reset()
        }
        coeffSampleRate = sr
        coeffMode = mode
        let srD = Double(sr)
        switch mode {
        case .off:
            break
        case .warm:
            lowAlpha = Float(1.0 - exp(-2.0 * Double.pi * 250.0 / srD))
            highAlpha = Float(1.0 - exp(-2.0 * Double.pi * 7000.0 / srD))
            dcPole = Float(exp(-2.0 * Double.pi * 10.0 / srD))
        case .bright:
            highAlpha = Float(1.0 - exp(-2.0 * Double.pi * 4000.0 / srD))
        case .air:
            lowAlpha = Float(1.0 - exp(-2.0 * Double.pi * 35.0 / srD))
            highAlpha = Float(1.0 - exp(-2.0 * Double.pi * 5500.0 / srD))
        }
    }

    @inline(__always)
    public func process(_ input: Float, mode: CharacterMode, sampleRate: Float) -> Float {
        if mode == .off {
            if coeffMode != .off {
                coeffMode = .off
                reset()
            }
            return input
        }
        let safeIn = input.isFinite ? input : 0.0
        refreshCoeffs(mode: mode, sampleRate: sampleRate)

        switch mode {
        case .off:
            return safeIn

        case .warm:
            // Warm: low boost and genuine 7 kHz high rolloff + soft saturation.
            lowState += lowAlpha * (safeIn - lowState)
            if abs(lowState) < 1.0e-15 || !lowState.isFinite { lowState = 0.0 }

            highState += highAlpha * (safeIn - highState)
            if abs(highState) < 1.0e-15 || !highState.isFinite { highState = 0.0 }

            let shaped = highState + lowState * 0.2
            let warmRaw = shaped + 0.08 * (shaped * shaped)
            let y = warmRaw - dcX + dcPole * dcY
            dcX = warmRaw
            let yFlushed = abs(y) < 1.0e-15 ? 0.0 : (y.isFinite ? y : 0.0)
            dcY = yFlushed
            return AudioMath.fastTanh(yFlushed)

        case .bright:
            highState += highAlpha * (safeIn - highState)
            if abs(highState) < 1.0e-15 || !highState.isFinite { highState = 0.0 }
            let highs = safeIn - highState

            let boosted = safeIn + highs * 0.35
            return AudioMath.fastTanh(boosted)

        case .air:
            // Silky top-end air shelf (~5.5 kHz+ transition) with gentle sub-35 Hz tightening and clean soft knee.
            lowState += lowAlpha * (safeIn - lowState)
            if abs(lowState) < 1.0e-15 || !lowState.isFinite { lowState = 0.0 }
            let cleanIn = safeIn - lowState * 0.35

            highState += highAlpha * (cleanIn - highState)
            if abs(highState) < 1.0e-15 || !highState.isFinite { highState = 0.0 }
            let airBand = cleanIn - highState
            let lifted = cleanIn + airBand * 0.38
            let polished = (lifted / (1.0 + 0.06 * abs(lifted))) * 1.02
            return polished.isFinite ? polished : safeIn
        }
    }
}
