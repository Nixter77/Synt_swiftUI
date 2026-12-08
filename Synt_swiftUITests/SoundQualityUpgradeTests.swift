//
//  SoundQualityUpgradeTests.swift
//  Synt_swiftUITests
//
//  Verifies audio quality upgrades and new DSP controls while keeping Init inert.
//

import Foundation
@testable import SynthCore
import Testing
@testable import Synt_swiftUI

@MainActor
struct SoundQualityUpgradeTests {

    @Test func polyBLEPHardSyncIsBandLimitedAndDiffersFromRawReset() {
        var osc = Oscillator()
        osc.waveform = .sawtooth
        osc.volume = 0.8

        let sr = 44_100.0
        let f1 = 1_100.0
        let f2 = 2_950.0
        let inc1 = AudioMath.twoPi * f1 / sr
        let inc2 = AudioMath.twoPi * f2 / sr

        var phase1 = 0.0
        var phase2 = 0.0
        var bleb: Float = 0
        var suppress = false
        var blepSamples: [Float] = []
        blepSamples.reserveCapacity(4096)

        var rawP1 = 0.0
        var rawP2 = 0.0
        var rawSamples: [Float] = []
        rawSamples.reserveCapacity(4096)

        for _ in 0..<4096 {
            let yBlep = osc.generateSyncedSample(
                phase2: phase2,
                phaseInc2: inc2,
                masterPhase1: phase1,
                masterInc1: inc1,
                syncBlebPending: &bleb,
                syncSuppressStartBLEP: &suppress
            )
            blepSamples.append(yBlep)

            phase1 += inc1
            if phase1 >= AudioMath.twoPi {
                phase1 -= AudioMath.twoPi
                phase2 = (inc1 > 0 ? phase1 / inc1 : 0) * inc2
            } else {
                phase2 += inc2
                if phase2 >= AudioMath.twoPi { phase2 -= AudioMath.twoPi }
            }

            let yRaw = osc.generateSample(phase: rawP2, phaseIncrement: inc2)
            rawSamples.append(yRaw)
            rawP1 += inc1
            if rawP1 >= AudioMath.twoPi {
                rawP1 -= AudioMath.twoPi
                rawP2 = (inc1 > 0 ? rawP1 / inc1 : 0) * inc2
            } else {
                rawP2 += inc2
                if rawP2 >= AudioMath.twoPi { rawP2 -= AudioMath.twoPi }
            }
        }

        let allFinite = blepSamples.allSatisfy(\.isFinite)
        #expect(allFinite)

        // Sub-fundamental alias power (k = 8...85, ~86 Hz..915 Hz, strictly below f1 = 1100 Hz)
        // A continuous periodic synced waveform has ZERO true spectral energy below f1;
        // any energy here is folded aliasing from hard-sync discontinuities.
        let nCount = blepSamples.count
        var blepAliasPower: Double = 0
        var rawAliasPower: Double = 0
        for k in 8...85 {
            var bRe = 0.0, bIm = 0.0
            var rRe = 0.0, rIm = 0.0
            let w0 = 2.0 * Double.pi * Double(k) / Double(nCount)
            for n in 0..<nCount {
                let hann = 0.5 * (1.0 - cos(2.0 * Double.pi * Double(n) / Double(nCount)))
                let c = cos(w0 * Double(n))
                let s = sin(w0 * Double(n))
                let bx = Double(blepSamples[n]) * hann
                let rx = Double(rawSamples[n]) * hann
                bRe += bx * c; bIm -= bx * s
                rRe += rx * c; rIm -= rx * s
            }
            blepAliasPower += bRe * bRe + bIm * bIm
            rawAliasPower += rRe * rRe + rIm * rIm
        }
        #expect(blepAliasPower < rawAliasPower * 0.15, "Expected PolyBLEP hard sync alias reduction: blep=\(blepAliasPower) raw=\(rawAliasPower)")
    }

    @Test func ladderResonanceCompensationRestoresPassbandBass() {
        let sr: Float = 44_100
        let cutoff: Float = 1_200
        let testFreq: Float = 110 // Well inside passband

        func measureRMS(comp: Float) -> Float {
            var ladder = LadderFilter()
            ladder.resonanceCompensation = comp
            var sumSq: Double = 0
            let settle = 1024
            let total = 3072
            for n in 0..<total {
                let x = 0.25 * sin(Float(n) * 2 * .pi * testFreq / sr)
                let y = ladder.process(x, cutoff: cutoff, resonance: 0.78, drive: 0, sampleRate: sr)
                if n >= settle {
                    sumSq += Double(y * y)
                }
            }
            return Float(sqrt(sumSq / Double(total - settle)))
        }

        let uncomp = measureRMS(comp: 0.0)
        let comp = measureRMS(comp: 0.65)
        #expect(uncomp.isFinite && comp.isFinite)
        #expect(comp > uncomp * 1.45, "Expected bass compensation lift, got uncomp=\(uncomp) comp=\(comp)")
    }

    @Test func dspReverbPreDelayAndModulationBehaveCleanly() {
        let sr = 44_100.0
        let revZero = DSPReverb()
        revZero.allocate(sampleRate: sr)

        let revPre = DSPReverb()
        revPre.allocate(sampleRate: sr)

        let delayMs: Float = 25.0
        let delaySamples = Int((delayMs * 0.001 * Float(sr)).rounded())

        var firstPreSample = -1
        var energyMod: Double = 0
        for n in 0..<4096 {
            let x: Float = (n == 0) ? 1.0 : 0.0
            let (_, _) = revZero.process(inputL: x, inputR: x, room: 0.6, damp: 0.35, preDelayMs: 0, modulation: 0)
            let p = revPre.process(inputL: x, inputR: -x * 0.5, room: 0.6, damp: 0.35, preDelayMs: delayMs, modulation: 0.55)
            #expect(p.0.isFinite && p.1.isFinite)
            if firstPreSample < 0 && (abs(p.0) > 1e-4 || abs(p.1) > 1e-4) {
                firstPreSample = n
            }
            energyMod += Double(p.0 * p.0 + p.1 * p.1)
        }
        // Allpass delays add latency on top of preDelay; total wet onset must be strictly after preDelay
        #expect(firstPreSample >= delaySamples, "Wet onset \(firstPreSample) before preDelay \(delaySamples)")
        #expect(energyMod > 0.001)
    }

    @Test func pingPongTapeModulationModulatesEchoesWithoutArtifacts() {
        let sr = 44_100.0
        let cleanDelay = PingPongDelay(sampleRate: sr)
        cleanDelay.enabled = true
        cleanDelay.delayTime = 0.05
        cleanDelay.feedback = 0.5
        cleanDelay.mix = 1.0
        cleanDelay.modulation = 0.0

        let tapeDelay = PingPongDelay(sampleRate: sr)
        tapeDelay.enabled = true
        tapeDelay.delayTime = 0.05
        tapeDelay.feedback = 0.5
        tapeDelay.mix = 1.0
        tapeDelay.modulation = 0.6

        var diffEnergy: Double = 0
        for n in 0..<8192 {
            let s = Float(sin(Double(n) * 2.0 * .pi * 440.0 / sr)) * 0.4
            let a = cleanDelay.process(inputL: s, inputR: s)
            let b = tapeDelay.process(inputL: s, inputR: s)
            #expect(a.0.isFinite && a.1.isFinite && b.0.isFinite && b.1.isFinite)
            let d = Double(a.0 - b.0)
            diffEnergy += d * d
        }
        #expect(diffEnergy > 0.1)
    }

    @Test func characterAirLiftsHighEndSmoothlyAndMatchesEnumEquality() {
        #expect(CharacterMode.allCases.count == 4)
        #expect(CharacterMode.air == CharacterMode(rawValue: "Air"))
        let tone = DSPCharacterTone()
        let sr: Float = 44_100

        func gainAt(_ hz: Float) -> Float {
            tone.reset()
            var inSq: Double = 0
            var outSq: Double = 0
            for n in 0..<2048 {
                let x = 0.3 * sin(Float(n) * 2 * .pi * hz / sr)
                let y = tone.process(x, mode: .air, sampleRate: sr)
                if n >= 512 {
                    inSq += Double(x * x)
                    outSq += Double(y * y)
                }
            }
            return Float(sqrt(outSq / inSq))
        }

        let lowGain = gainAt(200)
        let airGain = gainAt(12_000)
        #expect(airGain > lowGain * 1.15, "Expected Air shelf boost at 12 kHz vs 200 Hz: low=\(lowGain) air=\(airGain)")
    }

    @Test func hannShimmerProducesFiniteSilkyOctaveTail() {
        let shimmer = ShimmerProcessor(sampleRate: 44_100)
        var energy: Double = 0
        for n in 0..<4096 {
            let x = 0.35 * sin(Float(n) * 2 * .pi * 440.0 / 44_100.0)
            let (l, r) = shimmer.process(inputL: x, inputR: x)
            #expect(l.isFinite && r.isFinite)
            if n >= 1024 {
                energy += Double(l * l + r * r)
            }
        }
        #expect(energy > 1.0)
    }
}
