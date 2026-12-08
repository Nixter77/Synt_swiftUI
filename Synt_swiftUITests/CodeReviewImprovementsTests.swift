//
//  CodeReviewImprovementsTests.swift
//  Synt_swiftUITests
//
//  Verification tests for DSP safety (SceneHPF, DSPFrequencyShifter),
//  true stereo L/R metering (AtomicMeteringState, AudioMeterModel, AudioEngine),
//  and visualizer helpers (OscilloscopeView.risingZeroCrossingIndex, OutputSpectrumCalculator).
//

import AudioToolbox
import Foundation
@testable import SynthCore
import Testing
@testable import Synt_swiftUI

@MainActor
struct CodeReviewImprovementsTests {

    // MARK: - SceneHPF

    @Test func sceneHPFProducesFiniteOutputOnNonFiniteInputsAndRecovers() {
        let hpf = SceneHPF()

        let nonFiniteCases: [(Float, Float, Float, Float)] = [
            (.nan, .nan, 120, 44_100),
            (.infinity, -.infinity, 120, 44_100),
            (0.5, -0.5, .nan, 44_100),
            (0.5, -0.5, 120, .infinity),
        ]

        for (l, r, hz, sr) in nonFiniteCases {
            let (outL, outR) = hpf.process(left: l, right: r, hz: hz, sampleRate: sr)
            #expect(outL.isFinite)
            #expect(outR.isFinite)
        }

        // Subsequent finite signal recovers cleanly.
        for i in 0..<64 {
            let s = sin(Float(i) * 0.1) * 0.5
            let (outL, outR) = hpf.process(left: s, right: -s, hz: 120, sampleRate: 44_100)
            #expect(outL.isFinite)
            #expect(outR.isFinite)
        }
    }

    @Test func sceneHPFFlushesDenormalsAndTinyTailToZero() {
        let hpf = SceneHPF()

        // Tiny sub-1e-15 input flushes cleanly to zero.
        let (tinyL, tinyR) = hpf.process(left: 1e-20, right: -1e-25, hz: 120, sampleRate: 44_100)
        #expect(tinyL == 0)
        #expect(tinyR == 0)

        // Impulse followed by silence decays to exact zero rather than lingering as denormals.
        _ = hpf.process(left: 1.0, right: -1.0, hz: 120, sampleRate: 44_100)
        var lastL: Float = 1.0
        var lastR: Float = -1.0
        for _ in 0..<5_000 {
            let (outL, outR) = hpf.process(left: 0, right: 0, hz: 120, sampleRate: 44_100)
            #expect(outL.isFinite && !outL.isSubnormal)
            #expect(outR.isFinite && !outR.isSubnormal)
            lastL = outL
            lastR = outR
        }
        #expect(lastL == 0)
        #expect(lastR == 0)
    }

    // MARK: - DSPFrequencyShifter

    @Test func frequencyShifterProducesFiniteShiftedStereoSignal() {
        let shifter = DSPFrequencyShifter()
        let sampleRate: Float = 44_100
        let n = 512

        var energy: Float = 0
        var diffEnergy: Float = 0
        for i in 0..<n {
            let phase = 2.0 * Float.pi * 440.0 * Float(i) / sampleRate
            let inL = sin(phase) * 0.5
            let inR = cos(phase) * 0.5
            let out = shifter.process(
                inputL: inL,
                inputR: inR,
                shiftHz: 150.0,
                mix: 1.0,
                feedback: 0.25,
                sampleRate: sampleRate
            )
            #expect(out.left.isFinite)
            #expect(out.right.isFinite)
            energy += out.left * out.left + out.right * out.right
            diffEnergy += abs(out.left - inL) + abs(out.right - inR)
        }

        #expect(energy > 1.0)
        #expect(diffEnergy > 1.0)
    }

    @Test func frequencyShifterRecoversCleanlyFromNaNAndInfInput() {
        let shifter = DSPFrequencyShifter()

        // Prime state with valid signal first.
        for i in 0..<32 {
            let s = sin(Float(i) * 0.1) * 0.4
            _ = shifter.process(inputL: s, inputR: s, shiftHz: 100, mix: 1.0, feedback: 0.5, sampleRate: 44_100)
        }

        // Feed non-finite samples and parameters.
        let bad = shifter.process(
            inputL: .nan,
            inputR: .infinity,
            shiftHz: .nan,
            mix: 1.0,
            feedback: 0.5,
            sampleRate: 44_100
        )
        #expect(bad.left.isFinite)
        #expect(bad.right.isFinite)

        let badParams = shifter.process(
            inputL: 0.3,
            inputR: -0.3,
            shiftHz: 50,
            mix: .nan,
            feedback: .infinity,
            sampleRate: .nan
        )
        #expect(badParams.left.isFinite)
        #expect(badParams.right.isFinite)

        // Confirm steady recovery on clean audio afterwards.
        var sumAbs: Float = 0
        for i in 0..<128 {
            let s = sin(Float(i) * 0.15) * 0.5
            let out = shifter.process(inputL: s, inputR: s, shiftHz: 80, mix: 1.0, feedback: 0.2, sampleRate: 44_100)
            #expect(out.left.isFinite)
            #expect(out.right.isFinite)
            sumAbs += abs(out.left) + abs(out.right)
        }
        #expect(sumAbs > 1.0)
    }

    @Test func frequencyShifterBypassesCleanlyWhenMixAndFeedbackAreZero() {
        let shifter = DSPFrequencyShifter()
        let inputs: [(Float, Float)] = [(0.25, -0.5), (-0.75, 0.125), (0.0, 0.9)]
        for (inL, inR) in inputs {
            let out = shifter.process(
                inputL: inL,
                inputR: inR,
                shiftHz: 250.0,
                mix: 0.0,
                feedback: 0.0,
                sampleRate: 44_100
            )
            #expect(out.left == inL)
            #expect(out.right == inR)
        }
    }

    // MARK: - True Stereo L/R Metering

    @Test func atomicMeteringStateStereoGettersAndSetters() {
        let state = AtomicMeteringState()
        state.setOutputLevel(0.75)
        state.setPeakLevel(0.92)
        state.setOutputLevelStereo(left: 0.31, right: 0.75)
        state.setPeakLevelStereo(left: 0.42, right: 0.92)

        #expect(state.getOutputLevel() == 0.75)
        #expect(state.getPeakLevel() == 0.92)
        #expect(state.getOutputLevelL() == 0.31)
        #expect(state.getOutputLevelR() == 0.75)
        #expect(state.getPeakLevelL() == 0.42)
        #expect(state.getPeakLevelR() == 0.92)
    }

    @Test func audioMeterModelStereoAndMonoIngestAndReset() {
        let model = AudioMeterModel()

        // Backward-compatible mono ingest populates L/R with mono fallbacks.
        let monoPublished = model.ingest(output: 0.4, peak: 0.6, now: 1.0)
        #expect(monoPublished)
        #expect(model.outputLevel == 0.4)
        #expect(model.peakLevel == 0.6)
        #expect(model.outputLevelL == 0.4)
        #expect(model.outputLevelR == 0.4)
        #expect(model.peakLevelL == 0.6)
        #expect(model.peakLevelR == 0.6)

        // Stereo ingest publishes distinct L/R values.
        let stereoPublished = model.ingest(
            output: 0.8,
            peak: 0.9,
            outputL: 0.2,
            outputR: 0.8,
            peakL: 0.3,
            peakR: 0.9,
            now: 2.0
        )
        #expect(stereoPublished)
        #expect(model.outputLevel == 0.8)
        #expect(model.peakLevel == 0.9)
        #expect(model.outputLevelL == 0.2)
        #expect(model.outputLevelR == 0.8)
        #expect(model.peakLevelL == 0.3)
        #expect(model.peakLevelR == 0.9)

        // Swapping L/R while mono max stays unchanged still counts as moved.
        let swapPublished = model.ingest(
            output: 0.8,
            peak: 0.9,
            outputL: 0.8,
            outputR: 0.2,
            peakL: 0.9,
            peakR: 0.3,
            now: 3.0
        )
        #expect(swapPublished)
        #expect(model.outputLevelL == 0.8)
        #expect(model.outputLevelR == 0.2)

        model.resetDisplay()
        #expect(model.outputLevel == 0)
        #expect(model.peakLevel == 0)
        #expect(model.outputLevelL == 0)
        #expect(model.outputLevelR == 0)
        #expect(model.peakLevelL == 0)
        #expect(model.peakLevelR == 0)
    }

    @Test func audioEnginePannedVoiceProducesDistinctStereoMeterLevels() {
        func renderPannedLevels(pan: Float) -> (l: Float, r: Float, peakL: Float, peakR: Float) {
            let engine = AudioEngine()
            engine.prepare(sampleRate: 44_100, maxFrames: 512)

            var preset = SynthPreset.defaultPreset
            preset.pan = pan
            preset.unisonVoices = 1
            preset.chorusMix = 0
            preset.delayMix = 0
            preset.reverbMix = 0
            preset.stereoEnabled = false
            engine.preset = preset
            engine.applyPresetForTesting()

            engine.noteOn(midiNote: 60, velocity: 1.0)
            engine.processCommandsForTesting()

            let frames = engine.levelUpdateInterval * 2 + 64
            for _ in 0..<frames {
                _ = engine.renderOneSample()
            }
            engine.pollMetering()

            let result = (
                l: engine.meters.outputLevelL,
                r: engine.meters.outputLevelR,
                peakL: engine.meters.peakLevelL,
                peakR: engine.meters.peakLevelR
            )

            engine.stop()
            #expect(engine.currentLevelL == 0)
            #expect(engine.currentLevelR == 0)
            #expect(engine.meteringState.getOutputLevelL() == 0)
            #expect(engine.meteringState.getOutputLevelR() == 0)

            return result
        }

        let leftPanned = renderPannedLevels(pan: -1.0)
        #expect(leftPanned.l > 0.02)
        #expect(leftPanned.l > leftPanned.r * 10.0)
        #expect(leftPanned.peakL > leftPanned.peakR * 10.0)

        let rightPanned = renderPannedLevels(pan: 1.0)
        #expect(rightPanned.r > 0.02)
        #expect(rightPanned.r > rightPanned.l * 10.0)
        #expect(rightPanned.peakR > rightPanned.peakL * 10.0)
    }

    // MARK: - Oscilloscope & Spectrum Helpers

    @Test func oscilloscopeRisingZeroCrossingIndexFindsExpectedTrigger() {
        #expect(OscilloscopeView.risingZeroCrossingIndex(in: [], maxSearch: 16) == 0)
        #expect(OscilloscopeView.risingZeroCrossingIndex(in: [0.5], maxSearch: 16) == 0)

        // Exact 0.0 -> positive counts as rising zero crossing (<= 0 then > 0).
        let atZero: [Float] = [0.4, 0.2, 0.0, 0.3, 0.5]
        #expect(OscilloscopeView.risingZeroCrossingIndex(in: atZero, maxSearch: 4) == 2)

        // Negative -> positive crossing.
        let negToPos: [Float] = [0.2, -0.3, -0.1, 0.15, 0.4]
        #expect(OscilloscopeView.risingZeroCrossingIndex(in: negToPos, maxSearch: 4) == 2)

        // Crossing past maxSearch falls back to 0.
        #expect(OscilloscopeView.risingZeroCrossingIndex(in: negToPos, maxSearch: 2) == 0)

        // Falling-only or unipolar buffers fall back to 0.
        #expect(OscilloscopeView.risingZeroCrossingIndex(in: [0.5, 0.2, 0.0, -0.1, -0.4], maxSearch: 4) == 0)
        #expect(OscilloscopeView.risingZeroCrossingIndex(in: [0.1, 0.2, 0.3, 0.4], maxSearch: 4) == 0)
    }

    @Test func outputSpectrumCalculatorHandlesShortBuffersRepeatsAndPeaksCleanly() {
        let calc = OutputSpectrumCalculator.shared

        #expect(calc.computeMagnitudes(from: []).isEmpty)
        #expect(calc.computeMagnitudes(from: [Float](repeating: 0, count: 511)).isEmpty)

        let n = 512
        let sampleRate = 44_100.0
        let lowSine: [Float] = (0..<n).map { i in
            Float(sin(2.0 * Double.pi * 1000.0 * Double(i) / sampleRate))
        }
        let highSine: [Float] = (0..<n).map { i in
            Float(sin(2.0 * Double.pi * 6000.0 * Double(i) / sampleRate))
        }

        let magsLow1 = calc.computeMagnitudes(from: lowSine)
        let magsHigh = calc.computeMagnitudes(from: highSine)
        let magsLow2 = calc.computeMagnitudes(from: lowSine)

        #expect(magsLow1.count == 256)
        #expect(magsHigh.count == 256)
        #expect(magsLow1 == magsLow2)
        #expect(magsLow1.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
        #expect(magsHigh.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })

        let lowPeakBin = magsLow1.enumerated().max(by: { $0.element < $1.element })?.offset ?? -1
        let highPeakBin = magsHigh.enumerated().max(by: { $0.element < $1.element })?.offset ?? -1
        #expect(abs(lowPeakBin - Int(round(1000.0 * Double(n) / sampleRate))) <= 1)
        #expect(abs(highPeakBin - Int(round(6000.0 * Double(n) / sampleRate))) <= 1)
        #expect(highPeakBin > lowPeakBin + 40)
    }

    // MARK: - Security, Memory Safety & Sanitization

    @Test func wtz1EmptyPayloadThrowsAndDataSliceDeserializesSafely() throws {
        // Exactly 16-byte WTZ1 header with 0 compressed payload bytes must throw, not crash.
        var header = Data("WTZ1".utf8)
        var uncompLen: UInt32 = 64
        withUnsafeBytes(of: &uncompLen) { header.append(contentsOf: $0) }
        header.append(contentsOf: [UInt8](repeating: 0, count: 8))
        #expect(header.count == 16)
        #expect(throws: Error.self) {
            _ = try Wavetable.deserializeOrThrow(from: header)
        }

        // Data slice with non-zero startIndex must deserialize cleanly.
        let wt = WavetableOscillator.basicWavetables[0]
        let payload = wt.serializedData()
        var padded = Data([0xAA, 0xBB, 0xCC, 0xDD])
        padded.append(payload)
        let slice = padded[4...]
        let decoded = try Wavetable.deserializeOrThrow(from: slice)
        #expect(decoded.frames.count == wt.frames.count)
        #expect(decoded.frames[0].count == wt.frames[0].count)
    }

    @Test func audioMathAndDSPNonFiniteSafety() {
        #expect(AudioMath.fastTanh(.nan) == 0)
        #expect(AudioMath.fastTanh(.infinity) == 1)
        #expect(AudioMath.fastTanh(-.infinity) == -1)
        #expect(AudioMath.clamp(.nan, min: -1, max: 1) == -1)
        #expect(AudioMath.cleanCeiling(.nan) == 0)
        #expect(AudioMath.cleanCeiling(.infinity).isFinite)
        #expect(AudioMath.cleanCeiling(-.infinity).isFinite)

        let matrix = RTModMatrix()
        matrix.publish([ModMatrixEntry(source: .lfo1, destination: .cutoff, amount: .nan, curve: .exponential, curveShape: .infinity)])
        matrix.pullRT()
        let v = matrix.lookup(bank: 0, slot: 0, source: .nan)
        #expect(v.isFinite)

        let mseg = DSPMSEG(sampleRate: 44_100)
        mseg.publish(DSPMSEGModel(
            points: [DSPMSEGPoint(time: 0, value: 0), DSPMSEGPoint(time: 1, value: 1)],
            isOneShot: true,
            syncMode: .hz,
            rateHz: .infinity,
            syncBeats: 4,
            triggerMode: .retrigger,
            loopStartIndex: 1,
            loopEndIndex: 0,
            sustainIndex: nil
        ))
        mseg.pullRT()
        #expect(mseg.evaluate(at: .nan).isFinite)
        #expect(mseg.evaluate(at: 1.0).isFinite)
        #expect(mseg.tick(gate: true, bpm: .nan).isFinite)

        let rotary = DSPRotary(sampleRate: 44_100)
        let spun = rotary.process(
            inputL: .nan, inputR: .infinity,
            hornSlow: 1, hornFast: 6, drumSlow: 1, drumFast: 5,
            fast: true, drive: 0.5, mix: 1.0, accelHz: .infinity
        )
        #expect(spun.0.isFinite && spun.1.isFinite)
    }

    @Test func midiCCLearnStoreRejectsInvalidCCAndClampsValues() {
        let store = MIDICCLearnStore.shared
        store.clearMappings()
        store.map(cc: 200, to: .cutoff)
        #expect(store.mappings[200] == nil)

        var preset = SynthPreset.defaultPreset
        store.applyValue(255, to: MIDIControlTarget.amp, preset: &preset)
        #expect(preset.masterVolume <= 1.0 && preset.masterVolume >= 0.0)
        store.clearMappings()
    }

    @Test func auv3FullStateSanitizesAndUnpublishedReverbParamsWork() throws {
        let desc = AudioComponentDescription(
            componentType: kAudioUnitType_MusicDevice,
            componentSubType: 0x5379_6E74,
            componentManufacturer: 0x4E69_7872,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        let unit = try SyntAudioUnit(componentDescription: desc)

        // Oversized (>1 MB) state payload is safely ignored without crashing.
        let huge = Data(count: SynthPreset.maxImportBytes + 1024)
        unit.fullState = ["syntPreset": huge]
        #expect(unit.uiPreset.filterCutoff.isFinite)

        // Unpublished Reverb Mix/Room knobs reach DSP and fullState cleanly.
        unit.setUnpublishedAddressedParameter(.reverbMix, value: 0.72)
        unit.setUnpublishedAddressedParameter(.reverbRoomSize, value: 0.85)
        unit.engine.processCommandsForTesting()
        #expect(abs(unit.uiPreset.reverbMix - 0.72) < 1e-4)
        #expect(abs(unit.uiPreset.reverbRoomSize - 0.85) < 1e-4)
        #expect(abs(unit.engine.cachedReverbMix - 0.72) < 1e-4)
        #expect(abs(unit.engine.cachedReverbRoom - 0.85) < 1e-4)
    }

    // MARK: - DSP & Effects Quality Upgrades

    @Test func audioEngineInitAllocatesDSPReverbAndSendReverbAt44100() {
        let engine = AudioEngine()
        #expect(engine.dspReverb.isAllocated)
        #expect(engine.sendReverb.isAllocated)
    }

    @Test func compressorSoftKneeIsContinuousAcrossKneeBoundary() {
        let comp = Compressor(sampleRate: 44_100)
        comp.enabled = true
        comp.threshold = -12
        comp.ratio = 4
        comp.kneeWidth = 12
        comp.attack = 0.001
        comp.release = 0.05

        // Probe steady-state gain reduction at 0.5 dB increments across [-20, 0] dBFS.
        var prevOut: Float = 0
        var maxJump: Float = 0
        for step in stride(from: -20.0 as Float, through: 0.0, by: 0.5) {
            comp.reset()
            let amp = powf(10.0, step / 20.0)
            var out: Float = 0
            for _ in 0..<2048 {
                let res = comp.processStereo(inputL: amp, inputR: amp)
                out = res.0
            }
            if step > -20.0 {
                let jump = abs(out - prevOut)
                if jump > maxJump { maxJump = jump }
                #expect(out >= prevOut - 1e-4, "Compressor output must be monotonic across knee")
            }
            prevOut = out
        }
        #expect(maxJump < 0.06, "Soft-knee curve must have no discontinuity cliff")
    }

    @Test func distortionBitcrusherPreservesStereoIndependence() {
        let dist = Distortion()
        dist.enabled = true
        dist.type = .bitcrusher
        dist.drive = 0.6
        dist.mix = 1.0
        dist.oversampling = false

        var diffSum: Float = 0
        for i in 0..<256 {
            let l = sin(Float(i) * 0.08) * 0.7
            let r = cos(Float(i) * 0.13) * 0.7
            let (outL, outR) = dist.processStereo(inputL: l, inputR: r)
            #expect(outL.isFinite && outR.isFinite)
            diffSum += abs(outL - outR)
        }
        #expect(diffSum > 10.0, "Bitcrusher must keep L and R channels independent")
    }

    @Test func characterToneWarmRollsOffHighFrequencies() {
        let tone = DSPCharacterTone()
        let sr: Float = 44_100
        func measureRMS(freq: Float) -> Float {
            tone.reset()
            var sumSq: Float = 0
            for i in 0..<1024 {
                let s = sin(2 * Float.pi * freq * Float(i) / sr)
                let y = tone.process(s, mode: .warm, sampleRate: sr)
                if i >= 256 { sumSq += y * y }
            }
            return sqrt(sumSq / 768.0)
        }
        let lowRMS = measureRMS(freq: 200)
        let highRMS = measureRMS(freq: 12_000)
        #expect(highRMS < lowRMS * 0.65, "Warm mode must genuinely roll off 12 kHz relative to 200 Hz")
    }

    @Test func transientShaperNegativeSustainRemainsStrictlyPositive() {
        let shaper = DSPTransientShaper(sampleRate: 44_100)
        var energy: Float = 0
        for i in 0..<1024 {
            let s = sin(2 * Float.pi * 220 * Float(i) / 44_100) * 0.5
            let (l, r) = shaper.process(left: s, right: s, attack: -1.0, sustain: -1.0, output: 1.0, mix: 1.0)
            #expect(l.isFinite && r.isFinite)
            if i >= 256 { energy += l * l }
        }
        #expect(energy > 0.05, "Negative attack/sustain must attenuate smoothly without hard-muting to zero")
    }

    @Test func stereoToolMonoBassPreserves125HzWithHaasDelay() {
        let tool = DSPStereoTool()
        let sr: Float = 44_100
        // 4 ms Haas delay has a 125 Hz half-wave null; monoBassHz=120 applied BEFORE Haas prevents bass cancellation.
        var sumSq: Float = 0
        for i in 0..<4096 {
            let s = sin(2 * Float.pi * 125 * Float(i) / sr) * 0.5
            let (l, r) = tool.process(left: s, right: s, width: 1.0, midSide: 0, haasMs: 4.0, monoBassHz: 120.0, sampleRate: sr)
            if i >= 1024 {
                let monoSum = (l + r) * 0.5
                sumSq += monoSum * monoSum
            }
        }
        let rms = sqrt(sumSq / 3072.0)
        #expect(rms > 0.20, "Mono bass crossover before Haas must preserve 125 Hz mono sum (got \(rms))")
    }

    @Test func cachedBiquadFilterTracksSlowIncrementalCutoffRamp() {
        let filter = CachedBiquadFilter()
        filter.cutoff = 200.0
        filter.snapCutoff()
        // Advance cutoff in tiny 0.05 Hz increments (previously swallowed by incremental deadband).
        for _ in 0..<2000 {
            filter.cutoff += 0.05
        }
        #expect(abs(filter.cutoff - 300.0) < 0.01)
    }

    @Test func oscilloscopeSpectrumBandsAdaptToSampleRate() {
        let n = 512
        let freq = 4000.0
        func peakBand(sampleRate: Double) -> Int {
            let sine: [Float] = (0..<n).map { i in
                Float(sin(2.0 * Double.pi * freq * Double(i) / sampleRate))
            }
            let mags = OutputSpectrumCalculator.shared.computeMagnitudes(from: sine)
            let bands = OscilloscopeView.spectrumBands(from: mags, bandCount: 32, sampleRate: Float(sampleRate))
            return bands.enumerated().max(by: { $0.element < $1.element })?.offset ?? -1
        }
        // Same 4 kHz tone at 44.1 kHz and 96 kHz should map to the same logarithmic frequency band!
        let band44 = peakBand(sampleRate: 44_100)
        let band96 = peakBand(sampleRate: 96_000)
        #expect(abs(band44 - band96) <= 1, "4 kHz band must stay aligned across sample rates (\(band44) vs \(band96))")
    }
}
