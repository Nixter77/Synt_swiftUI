//
//  DelayEffect.swift
//  Synt_swiftUI
//

import AVFoundation

public class DelayEffect {
    public let delay = AVAudioUnitDelay()

    public var delayTime: Float = 0.3 {
        didSet {
            let clamped = delayTime.isFinite ? max(0.001, min(2.0, delayTime)) : 0.3
            if clamped != delayTime {
                delayTime = clamped
                return
            }
            delay.delayTime = TimeInterval(clamped)
        }
    }

    /// Linear 0…1. `AVAudioUnitDelay.feedback` is a percent (0…100).
    public var feedback: Float = 0.4 {
        didSet {
            let clamped = max(0, min(1, feedback))
            if clamped != feedback {
                feedback = clamped
                return
            }
            delay.feedback = clamped * 100.0
        }
    }

    public var wetDryMix: Float = 0.0 {
        didSet {
            let clamped = wetDryMix.isFinite ? max(0.0, min(100.0, wetDryMix)) : 0.0
            if clamped != wetDryMix {
                wetDryMix = clamped
                return
            }
            delay.wetDryMix = clamped
        }
    }

    public init() {
        delay.delayTime = TimeInterval(delayTime)
        delay.feedback = feedback * 100.0
        delay.wetDryMix = wetDryMix
        delay.lowPassCutoff = 15000.0
    }

    /// Drop the delay line so a wet preset cannot replay the previous patch.
    public func reset() {
        delay.reset()
    }
}
