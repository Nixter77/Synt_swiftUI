//
//  DSPStereoTool.swift
//  Synt_swiftUI
//
//  Width, mid/side balance, Haas delay and mono bass. The render path calls
//  this only while the preset enables it, so the default stays bit-exact.
//

import Foundation

public final class DSPStereoTool {
    public static let maxDelaySamples = 8192

    private var delay: [Float]
    private var write: Int = 0
    private var lpL: Float = 0
    private var lpR: Float = 0
    private var lpCoeff: Float = 0
    private var lpFreq: Float = -1
    private var lpRate: Float = 0
    /// -1 until the first call, so a delay that starts above zero stays a plain line.
    private var lastHaasMs: Float = -1
    private var smoothedHaasSamples: Float = -1
    private var haasFade: Float = 0
    private var haasFadeStep: Float = 1

    public init() {
        delay = [Float](repeating: 0, count: Self.maxDelaySamples)
    }

    public func reset() {
        for i in 0..<delay.count {
            delay[i] = 0
        }
        write = 0
        lpL = 0
        lpR = 0
        lpFreq = -1
        lpRate = 0
        lastHaasMs = -1
        smoothedHaasSamples = -1
        haasFade = 0
        haasFadeStep = 1
    }

    /// Haas delays the right channel (above `monoBassHz` when mono-bass is active) by 0...30 ms.
    /// Width 0 collapses to mono. Mid/side is −1 (mid) ... +1 (side). Mono bass ≤ 0 leaves the split off.
    public func process(
        left: Float,
        right: Float,
        width: Float,
        midSide: Float,
        haasMs: Float,
        monoBassHz: Float,
        sampleRate: Float
    ) -> (Float, Float) {
        var l = left.isFinite ? left : 0
        var r = right.isFinite ? right : 0

        // Split mono bass BEFORE Haas so low frequencies stay phase-aligned (no 125 Hz Haas cancellation).
        let hz = monoBassHz.isFinite ? max(0, min(400, monoBassHz)) : 0
        var bassLow: Float = 0
        var hasMonoBass = false
        if hz > 1, sampleRate > 0 {
            if hz != lpFreq || sampleRate != lpRate {
                lpFreq = hz
                lpRate = sampleRate
                lpCoeff = 1 - exp(-2 * Float.pi * hz / sampleRate)
            }
            lpL += lpCoeff * (l - lpL)
            lpR += lpCoeff * (r - lpR)
            if !lpL.isFinite || abs(lpL) < 1e-18 { lpL = 0 }
            if !lpR.isFinite || abs(lpR) < 1e-18 { lpR = 0 }
            bassLow = (lpL + lpR) * 0.5
            l = l - lpL
            r = r - lpR
            hasMonoBass = true
        }

        let ms = haasMs.isFinite ? max(0, min(30, haasMs)) : 0
        if sampleRate > 0 {
            let fadeSamples = max(1, Int(0.005 * sampleRate))
            haasFadeStep = 1 / Float(fadeSamples)
            if ms > 0 {
                let targetSamples = max(1.0, min(Float(Self.maxDelaySamples - 2), ms * 0.001 * sampleRate))
                if lastHaasMs < 0 {
                    // First call starting active: snap immediately (no initial ramp/blur).
                    smoothedHaasSamples = targetSamples
                    haasFade = 1
                } else if lastHaasMs == 0 {
                    for i in 0..<delay.count { delay[i] = 0 }
                    write = 0
                    smoothedHaasSamples = targetSamples
                    haasFade = 0
                } else {
                    smoothedHaasSamples += (targetSamples - smoothedHaasSamples) * 0.004
                    if abs(targetSamples - smoothedHaasSamples) < 0.01 {
                        smoothedHaasSamples = targetSamples
                    }
                }
                haasFade = min(1, haasFade + haasFadeStep)
                lastHaasMs = ms
            } else {
                if lastHaasMs > 0 {
                    haasFade = max(0, haasFade - haasFadeStep)
                    if haasFade <= 0 { lastHaasMs = 0 }
                } else {
                    haasFade = 0
                    lastHaasMs = 0
                }
            }

            if haasFade > 0, smoothedHaasSamples > 0 {
                let iDelay = Int(smoothedHaasSamples)
                let frac = smoothedHaasSamples - Float(iDelay)
                let mask = Self.maxDelaySamples - 1
                let r0 = (write &- iDelay) & mask
                let r1 = (r0 &- 1) & mask
                let delayed = delay[r0] + (delay[r1] - delay[r0]) * frac
                delay[write] = r
                write = (write &+ 1) & mask
                if haasFade < 1 {
                    r = r * (1 - haasFade) + delayed * haasFade
                } else {
                    r = delayed
                }
            }
        }

        if hasMonoBass {
            l += bassLow
            r += bassLow
        }

        let w = width.isFinite ? max(0, min(2, width)) : 1
        let balance = midSide.isFinite ? max(-1, min(1, midSide)) : 0
        var mid = (l + r) * 0.5
        var side = (l - r) * 0.5
        mid *= 1 - max(balance, 0)
        side *= w * (1 + min(balance, 0))
        return (mid + side, mid - side)
    }
}
