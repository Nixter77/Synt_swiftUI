//
//  FactoryPresets.swift
//  Synt_swiftUI
//
//  Factory library authored for the current engine (SYNT_30).
//
//  Live paths to showcase, not to avoid:
//  - Dual filter (serial / parallel), formant + vowel / vowel mod
//  - Amp env, dedicated filter ADSR / Env 2, MSEG 1 and MSEG 2
//  - Wavetable morph and index, dual wavetable, FM, hard sync, sub, ring, noise color
//  - Macros 1–8 into the matrix, raw LFO rows, arp and sequencer Pro
//  - FX order, rotary, frequency shifter, transient, trance gate, stereo bus, character
//  - MPE pressure / timbre on the dedicated MPE bank
//
//  Soft caps (FactoryPresetCoverageTests):
//  - masterVolume ≤ 0.75; poly pads and strings quieter than mono bass/lead
//  - reverbMix ≤ 0.35, delayMix ≤ 0.22, chorusMix ≤ 0.22
//    unless the patch is an explicit FX / ambient showcase
//  - unison ≤ 4; prefer 1–2 on dense pads
//  - every non-Init factory and expansion patch renders finite and non-silent for ≥ 1 s
//  - matrix rows use destinations the render path actually applies
//  - Init (`defaultPreset`) is not in this list and must stay bit-identical
//

import Foundation

public extension SynthPreset {
    private typealias A = FactoryAuthoring

    /// Legacy categories, then showcase, then the 2026-10-18 library (stage 8 last).
    /// SYNT_32: the character pass lifts every bank into the upper taste bands.
    static let factoryPresets: [SynthPreset] = A.characterPass(
        bassPresets + leadPresets + padPresets + keysPresets + pluckPresets + stringsPresets + fxPresets
            + showcasePresets
            + libraryPresets
    )

    // MARK: - Bass

    private static let bassPresets: [SynthPreset] = [
        A.make("Clean Sub", .bass) { p in
        p.osc1Waveform = .sine
        p.osc1Volume = 0.62
        p.osc1Octave = -2
        p.osc2Enabled = true
        p.osc2Waveform = .triangle
        p.osc2Volume = 0.24
        p.osc2Octave = -1
        p.osc2Detune = 5
        p.subOscVolume = 0.28
        p.subOscOctave = -1
        p.subOscWaveform = .sine
        p.envelopeModel = .analog
        p.attack = 0.006
        p.decay = 0.18
        p.sustain = 0.84
        p.release = 0.16
        p.filterCutoff = 420
        p.filterResonance = 0.24
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.20
        p.filterAttack = 0.002
        p.filterEnvHold = 0.012
        p.filterDecay = 0.12
        p.filterSustain = 0.15
        p.filterRelease = 0.12
        p.velocityToCutoff = 0.24
        p.reverbMix = 0.08
        p.reverbRoomSize = 0.32
        p.masterVolume = 0.62
        p.voiceMode = .mono
        p.portamento = 0.025
        p.character = .warm
        p.analogDrift = 0.08
        p.distortionEnabled = true
        p.distortionType = .tubeSaturation
        p.distortionDrive = 0.14
        p.distortionTone = 0.42
        p.distortionMix = 0.14
        p.eqEnabled = true
        p.eqLowGain = 4
        p.eqMidGain = -1
        p.eqHighGain = -3
        p.stereoEnabled = true
        p.stereoMonoBassHz = 110
        p.modMatrix = [
            A.mod(.env2, .pitch1, 0.18, curveShape: -0.60),
            A.mod(.env1, .cutoff, 0.18),
            A.mod(.velocity, .amp, 0.20)
        ]
    },
        A.make("Velvet Acid", .bass) { p in
        p.osc1Waveform = .sawtooth
        p.osc1Volume = 0.58
        p.osc1Octave = -1
        p.osc1Detune = -3
        p.osc2Enabled = true
        p.osc2Waveform = .square
        p.osc2Volume = 0.26
        p.osc2Octave = -1
        p.osc2Detune = 6
        p.osc2PulseWidth = 0.34
        p.subOscVolume = 0.16
        p.subOscWaveform = .square
        p.envelopeModel = .analog
        p.attack = 0.005
        p.decay = 0.20
        p.sustain = 0.42
        p.release = 0.13
        p.filterType = .ladder
        p.filterCutoff = 680
        p.filterResonance = 0.56
        p.filterResonanceComp = 0.52
        p.filterDrive = 0.24
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.56
        p.filterAttack = 0.002
        p.filterEnvHold = 0.008
        p.filterDecay = 0.18
        p.filterSustain = 0.14
        p.filterRelease = 0.12
        p.velocityToEnvAmount = 0.42
        p.reverbMix = 0.08
        p.reverbRoomSize = 0.34
        p.masterVolume = 0.61
        p.portamento = 0.045
        p.glideLegatoOnly = true
        p.voiceMode = .legato
        p.distortionEnabled = true
        p.distortionType = .tubeSaturation
        p.distortionDrive = 0.20
        p.distortionTone = 0.58
        p.distortionMix = 0.18
        p.fxOrder = A.orderDirtLast
        p.stereoEnabled = true
        p.stereoMonoBassHz = 120
        p.character = .warm
        p.lfoEnabled = true
        p.lfoRate = 0.45
        p.lfoTarget = .none
        p.modMatrix = [
            A.mod(.env2, .pwm2, 0.34, curveShape: -0.35),
            A.mod(.velocity, .resonance, 0.24),
            A.mod(.lfo1, .cutoff, 0.32, via: .modWheel)
        ]
    },
        A.make("Round Reese", .bass) { p in
        p.osc1Waveform = .sawtooth
        p.osc1Volume = 0.56
        p.osc1Octave = -1
        p.osc1Detune = -8
        p.osc2Enabled = true
        p.osc2Waveform = .wavetable
        p.osc2WavetableIndex = 2
        p.osc2WavetableMorph = 0.36
        p.osc2Volume = 0.34
        p.osc2Octave = -1
        p.osc2Detune = 9
        p.subOscVolume = 0.18
        p.subOscWaveform = .triangle
        p.fmRatioEnabled = true
        p.fmCoarse = 1
        p.fmFine = 0.015
        p.fmAmount = 0.18
        p.envelopeModel = .analog
        p.attack = 0.012
        p.decay = 0.28
        p.sustain = 0.76
        p.release = 0.22
        p.filterType = .ladder
        p.filterCutoff = 940
        p.filterResonance = 0.32
        p.filterResonanceComp = 0.48
        p.filterDrive = 0.18
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.34
        p.filterAttack = 0.008
        p.filterDecay = 0.22
        p.filterSustain = 0.34
        p.filterRelease = 0.18
        p.reverbMix = 0.08
        p.reverbRoomSize = 0.36
        p.chorusMix = 0.14
        p.unisonVoices = 2
        p.unisonDetune = 10
        p.unisonSpread = 0.36
        p.masterVolume = 0.59
        p.voiceMode = .legato
        p.portamento = 0.055
        p.distortionEnabled = true
        p.distortionType = .tapeSaturation
        p.distortionDrive = 0.18
        p.distortionTone = 0.54
        p.distortionMix = 0.16
        p.filter2Routing = .serial
        p.filter2Type = .bandPass
        p.filter2Cutoff = 1650
        p.filter2Resonance = 0.32
        p.filter2Balance = 0.58
        p.stereoEnabled = true
        p.stereoWidth = 1.25
        p.stereoMonoBassHz = 115
        p.character = .warm
        p.lfoEnabled = true
        p.lfoRate = 0.34
        p.lfoStereoPhase = 90
        p.lfoTarget = .none
        p.modMatrix = [
            A.mod(.lfo1, .cutoff, 0.34),
            A.mod(.lfo1, .wtMorph2, 0.32),
            A.mod(.modWheel, .lfoRate, 0.35),
            A.mod(.env2, .fm, 0.22)
        ]
    },
        A.make("Wavetable Growl", .bass) { p in
        p.osc1Waveform = .wavetable
        p.osc1Volume = 0.58
        p.osc1Octave = -1
        p.osc1WavetableMorph = 0.36
        p.osc1WavetableIndex = 1
        p.osc2Enabled = true
        p.osc2Waveform = .sawtooth
        p.osc2Volume = 0.28
        p.osc2Octave = -1
        p.osc2Detune = 7
        p.subOscVolume = 0.16
        p.subOscWaveform = .square
        p.fmRatioEnabled = true
        p.fmCoarse = 2
        p.fmFine = 0.02
        p.fmAmount = 0.26
        p.attack = 0.006
        p.decay = 0.26
        p.sustain = 0.70
        p.release = 0.18
        p.filterType = .ladder
        p.filterCutoff = 880
        p.filterResonance = 0.36
        p.filterResonanceComp = 0.50
        p.filterDrive = 0.20
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.48
        p.filterAttack = 0.004
        p.filterEnvHold = 0.008
        p.filterDecay = 0.18
        p.filterSustain = 0.26
        p.filterRelease = 0.14
        p.velocityToCutoff = 0.30
        p.velocityToEnvAmount = 0.38
        p.reverbMix = 0.08
        p.reverbRoomSize = 0.34
        p.masterVolume = 0.60
        p.voiceMode = .mono
        p.portamento = 0.03
        p.distortionEnabled = true
        p.distortionType = .wavefolder
        p.distortionOversampling = true
        p.distortionDrive = 0.22
        p.distortionTone = 0.58
        p.distortionMix = 0.20
        p.busGlueEnabled = true
        p.stereoEnabled = true
        p.stereoMonoBassHz = 120
        p.macro1 = 0.42
        p.lfoEnabled = true
        p.lfoRate = 0.85
        p.lfoTarget = .none
        p.mseg = A.loopingMSEG(rate: 0.45, [
            (0.0, -0.35, 0.0), (0.35, 0.75, -0.25), (0.72, -0.1, 0.2), (1.0, -0.35, 0.0)
        ])
        p.modMatrix = [
            A.mod(.macro1, .cutoff, 0.40),
            A.mod(.lfo1, .wtMorph1, 0.38),
            A.mod(.mseg, .fm, 0.26),
            A.mod(.env2, .fm, 0.22)
        ]
    },
        A.make("Muted Funk", .bass) { p in
        p.osc1Waveform = .square
        p.osc1Volume = 0.58
        p.osc1Octave = -1
        p.osc1PulseWidth = 0.32
        p.osc1Detune = -3
        p.osc2Enabled = true
        p.osc2Waveform = .sawtooth
        p.osc2Volume = 0.26
        p.osc2Octave = -1
        p.osc2Detune = 5
        p.subOscVolume = 0.15
        p.subOscWaveform = .square
        p.fmRatioEnabled = true
        p.fmCoarse = 3
        p.fmAmount = 0.14
        p.envelopeModel = .analog
        p.attack = 0.002
        p.decay = 0.15
        p.sustain = 0.38
        p.release = 0.10
        p.filterCutoff = 1150
        p.filterResonance = 0.30
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.54
        p.filterAttack = 0.002
        p.filterEnvHold = 0.010
        p.filterDecay = 0.11
        p.filterSustain = 0.14
        p.filterRelease = 0.09
        p.velocityToCutoff = 0.32
        p.velocityToEnvAmount = 0.42
        p.reverbMix = 0.08
        p.reverbRoomSize = 0.30
        p.masterVolume = 0.60
        p.voiceMode = .mono
        p.portamento = 0.02
        p.distortionEnabled = true
        p.distortionType = .tubeSaturation
        p.distortionDrive = 0.18
        p.distortionTone = 0.56
        p.distortionMix = 0.16
        p.transientEnabled = true
        p.transientAttack = 0.40
        p.transientSustain = -0.18
        p.transientMix = 0.65
        p.busGlueEnabled = true
        p.stereoEnabled = true
        p.stereoMonoBassHz = 115
        p.lfoEnabled = true
        p.lfoRate = 0.72
        p.lfoTarget = .none
        p.modMatrix = [
            A.mod(.env2, .pwm1, 0.30, curveShape: -0.40),
            A.mod(.env2, .pitch1, 0.16, curveShape: -0.60),
            A.mod(.env2, .fm, 0.20),
            A.mod(.lfo1, .pwm1, 0.32)
        ]
    },
        A.make("Soft 808", .bass) { p in
        p.osc1Waveform = .sine
        p.osc1Volume = 0.64
        p.osc1Octave = -2
        p.osc2Enabled = true
        p.osc2Waveform = .triangle
        p.osc2Volume = 0.20
        p.osc2Octave = -1
        p.osc2Detune = 4
        p.subOscVolume = 0.24
        p.subOscOctave = -1
        p.subOscWaveform = .triangle
        p.envelopeModel = .analog
        p.attack = 0.003
        p.ampHold = 0.014
        p.decay = 0.38
        p.sustain = 0.26
        p.release = 0.24
        p.filterCutoff = 440
        p.filterResonance = 0.22
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.24
        p.filterAttack = 0.001
        p.filterEnvHold = 0.012
        p.filterDecay = 0.075
        p.filterSustain = 0.0
        p.filterRelease = 0.12
        p.velocityToCutoff = 0.24
        p.reverbMix = 0.06
        p.reverbRoomSize = 0.28
        p.masterVolume = 0.64
        p.voiceMode = .mono
        p.portamento = 0.04
        p.glideLegatoOnly = true
        p.distortionEnabled = true
        p.distortionType = .tapeSaturation
        p.distortionDrive = 0.18
        p.distortionTone = 0.38
        p.distortionMix = 0.15
        p.transientEnabled = true
        p.transientAttack = 0.45
        p.transientSustain = -0.15
        p.transientMix = 0.7
        p.stereoEnabled = true
        p.stereoMonoBassHz = 130
        p.character = .warm
        p.modMatrix = [
            A.mod(.env2, .pitch1, 0.26, curveShape: -0.60)
        ]
    },
    ]

    // MARK: - Lead

    private static let leadPresets: [SynthPreset] = [
        A.make("Silk Lead", .lead) { p in
        p.osc1Waveform = .sawtooth
        p.osc1Volume = 0.56
        p.osc1Detune = -4
        p.osc2Enabled = true
        p.osc2Waveform = .sawtooth
        p.osc2Volume = 0.28
        p.osc2Octave = 1
        p.osc2Detune = 7
        p.subOscVolume = 0.10
        p.envelopeModel = .analog
        p.attack = 0.012
        p.decay = 0.24
        p.sustain = 0.74
        p.release = 0.24
        p.filterCutoff = 2750
        p.filterResonance = 0.24
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.42
        p.filterAttack = 0.005
        p.filterDecay = 0.18
        p.filterSustain = 0.38
        p.filterRelease = 0.20
        p.velocityToCutoff = 0.28
        p.noiseColor = .pink
        p.lfoEnabled = true
        p.lfoRate = 5.1
        p.lfoDepth = 0.10
        p.lfoTarget = .pitch
        p.lfo2Enabled = true
        p.lfo2Rate = 0.45
        p.lfo2StereoPhase = 140
        p.lfo2Target = .none
        p.reverbMix = 0.16
        p.reverbRoomSize = 0.44
        p.delayMix = 0.14
        p.delayTempoSync = true
        p.delaySyncDivision = .eighth
        p.delayPingPong = true
        p.delayFeedback = 0.20
        p.masterVolume = 0.54
        p.distortionEnabled = true
        p.distortionType = .tapeSaturation
        p.distortionDrive = 0.14
        p.distortionTone = 0.56
        p.distortionMix = 0.14
        p.analogDrift = 0.10
        p.character = .warm
        p.modMatrix = [
            A.mod(.env1, .cutoff, 0.24),
            A.mod(.env2, .noiseLevel, 0.18, curveShape: -0.45),
            A.mod(.lfo1, .finePitch, 0.16, via: .aftertouch),
            A.mod(.lfo2, .pan, 0.34),
            A.mod(.modWheel, .lfoDepth, 0.35)
        ]
    },
        A.make("Crystal Lead", .lead) { p in
        p.osc1Waveform = .wavetable
        p.osc1Volume = 0.54
        p.osc1WavetableMorph = 0.30
        p.osc1WavetableIndex = 2
        p.osc2Enabled = true
        p.osc2Waveform = .sine
        p.osc2Volume = 0.28
        p.osc2Octave = 1
        p.osc2Detune = 6
        p.fmRatioEnabled = true
        p.fmCoarse = 3
        p.fmFine = 0.01
        p.fmAmount = 0.24
        p.attack = 0.005
        p.decay = 0.24
        p.sustain = 0.62
        p.release = 0.28
        p.filterCutoff = 4100
        p.filterResonance = 0.34
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.36
        p.filterAttack = 0.003
        p.filterDecay = 0.18
        p.filterSustain = 0.34
        p.filterRelease = 0.22
        p.velocityToCutoff = 0.30
        p.reverbMix = 0.18
        p.reverbRoomSize = 0.44
        p.reverbShimmer = 0.14
        p.delayMix = 0.14
        p.delayTime = 0.26
        p.delayFeedback = 0.18
        p.analogDrift = 0.08
        p.masterVolume = 0.54
        p.character = .air
        p.eqEnabled = true
        p.eqLowFreq = 110
        p.eqLowGain = -1.5
        p.eqMidFreq = 380
        p.eqMidGain = -1.8
        p.eqHighFreq = 6200
        p.eqHighGain = 3.2
        p.lfoEnabled = true
        p.lfoRate = 0.42
        p.lfoStereoPhase = 135
        p.lfoTarget = .none
        p.lfo2Enabled = true
        p.lfo2Rate = 5.2
        p.lfo2Depth = 0.11
        p.lfo2Target = .pitch
        p.modMatrix = [
            A.mod(.lfo1, .wtMorph1, 0.36),
            A.mod(.env2, .fm, 0.26),
            A.mod(.lfo1, .pan, 0.24)
        ]
    },
        A.make("Warm Mono", .lead) { p in
        p.osc1Waveform = .sawtooth
        p.osc1Volume = 0.56
        p.osc1Detune = -4
        p.osc2Enabled = true
        p.osc2Waveform = .square
        p.osc2Volume = 0.30
        p.osc2Detune = 6
        p.osc2PulseWidth = 0.36
        p.oscSyncEnabled = true
        p.subOscVolume = 0.12
        p.envelopeModel = .analog
        p.attack = 0.006
        p.decay = 0.22
        p.sustain = 0.74
        p.release = 0.18
        p.filterType = .ladder
        p.filterCutoff = 2550
        p.filterResonance = 0.30
        p.filterResonanceComp = 0.46
        p.filterDrive = 0.18
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.42
        p.filterAttack = 0.003
        p.filterDecay = 0.18
        p.filterSustain = 0.36
        p.filterRelease = 0.16
        p.velocityToCutoff = 0.28
        p.reverbMix = 0.14
        p.reverbRoomSize = 0.40
        p.delayMix = 0.13
        p.delayTempoSync = true
        p.delaySyncDivision = .eighth
        p.delayPingPong = true
        p.delayFeedback = 0.18
        p.masterVolume = 0.58
        p.portamento = 0.065
        p.voiceMode = .mono
        p.distortionEnabled = true
        p.distortionType = .tapeSaturation
        p.distortionDrive = 0.18
        p.distortionTone = 0.52
        p.distortionMix = 0.16
        p.analogDrift = 0.12
        p.character = .warm
        p.lfoEnabled = true
        p.lfoRate = 0.42
        p.lfoStereoPhase = 110
        p.lfoTarget = .none
        p.lfo2Enabled = true
        p.lfo2Rate = 5.0
        p.lfo2Depth = 0.10
        p.lfo2Target = .pitch
        p.modMatrix = [
            A.mod(.lfo1, .pwm2, 0.34),
            A.mod(.env2, .pitch2, 0.28, curveShape: -0.35)
        ]
    },
        A.make("Arp Cascade", .lead) { p in
        p.osc1Waveform = .square
        p.osc1Volume = 0.54
        p.osc1PulseWidth = 0.34
        p.osc1Detune = -3
        p.osc2Enabled = true
        p.osc2Waveform = .sawtooth
        p.osc2Volume = 0.30
        p.osc2Octave = 1
        p.osc2Detune = 7
        p.subOscVolume = 0.10
        p.oscSyncEnabled = true
        p.attack = 0.004
        p.decay = 0.16
        p.sustain = 0.40
        p.release = 0.14
        p.filterCutoff = 2850
        p.filterResonance = 0.26
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.52
        p.filterAttack = 0.002
        p.filterDecay = 0.14
        p.filterSustain = 0.22
        p.filterRelease = 0.12
        p.velocityToCutoff = 0.30
        p.reverbMix = 0.12
        p.reverbRoomSize = 0.40
        p.delayMix = 0.16
        p.delayTempoSync = true
        p.delaySyncDivision = .eighthD
        p.delayPingPong = true
        p.delayFeedback = 0.20
        p.masterVolume = 0.54
        p.arpMode = .up
        p.arpRate = .sixteenth
        p.arpGateLength = 0.56
        p.arpOctaves = 2
        p.arpSwing = 0.12
        p.sequencerData = A.proSequencePattern(
            notes: [0, 7, 12, 7, 3, 10, 12, 15],
            ratchets: [6: 2, 14: 2],
            ties: [4, 12],
            probabilities: [10: 0.80],
            octaves: [12: 1]
        )
        p.distortionEnabled = true
        p.distortionType = .softClip
        p.distortionDrive = 0.16
        p.distortionMix = 0.14
        p.lfoEnabled = true
        p.lfoRate = 0.38
        p.lfoStereoPhase = 125
        p.lfoTarget = .none
        p.modMatrix = [
            A.mod(.env2, .pitch2, 0.38, curveShape: -0.35),
            A.mod(.lfo1, .pwm1, 0.34)
        ]
    },
        A.make("Supersaw Soft", .lead) { p in
        p.osc1Waveform = .sawtooth
        p.osc1Volume = 0.52
        p.osc1Detune = -7
        p.osc2Enabled = true
        p.osc2Waveform = .sawtooth
        p.osc2Volume = 0.34
        p.osc2Octave = 1
        p.osc2Detune = 9
        p.subOscVolume = 0.10
        p.envelopeModel = .analog
        p.attack = 0.012
        p.decay = 0.24
        p.sustain = 0.74
        p.release = 0.26
        p.filterCutoff = 2950
        p.filterResonance = 0.22
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.38
        p.filterAttack = 0.005
        p.filterDecay = 0.20
        p.filterSustain = 0.38
        p.filterRelease = 0.20
        p.velocityToCutoff = 0.28
        p.reverbMix = 0.16
        p.reverbRoomSize = 0.46
        p.reverbShimmer = 0.10
        p.chorusMix = 0.15
        p.masterVolume = 0.54
        p.unisonVoices = 2
        p.unisonDetune = 12
        p.unisonSpread = 0.52
        p.distortionEnabled = true
        p.distortionType = .softClip
        p.distortionDrive = 0.14
        p.distortionTone = 0.58
        p.distortionMix = 0.12
        p.stereoEnabled = true
        p.stereoWidth = 1.26
        p.lfoEnabled = true
        p.lfoRate = 0.28
        p.lfoStereoPhase = 120
        p.lfoTarget = .none
        p.modMatrix = [
            A.mod(.lfo1, .cutoff, 0.32),
            A.mod(.lfo1, .unisonDetune, 0.22, via: .modWheel)
        ]
    },
        A.make("PWM Whisper", .lead) { p in
        p.osc1Waveform = .square
        p.osc1Volume = 0.54
        p.osc1PulseWidth = 0.38
        p.osc1Detune = -3
        p.osc2Enabled = true
        p.osc2Waveform = .triangle
        p.osc2Volume = 0.26
        p.osc2Detune = 5
        p.subOscVolume = 0.10
        p.noiseColor = .pink
        p.envelopeModel = .analog
        p.attack = 0.018
        p.decay = 0.28
        p.sustain = 0.68
        p.release = 0.28
        p.filterCutoff = 1580
        p.filterResonance = 0.22
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.20
        p.filterAttack = 0.008
        p.filterDecay = 0.22
        p.filterSustain = 0.34
        p.filterRelease = 0.22
        p.velocityToCutoff = 0.24
        p.lfoEnabled = true
        p.lfoRate = 0.34
        p.lfoTarget = .none
        p.lfo2Enabled = true
        p.lfo2Rate = 5.1
        p.lfo2Depth = 0.10
        p.lfo2Target = .pitch
        p.reverbMix = 0.14
        p.reverbRoomSize = 0.45
        p.chorusMix = 0.14
        p.masterVolume = 0.53
        p.fxOrder = A.orderVerbEarly
        p.analogDrift = 0.10
        p.character = .warm
        p.modMatrix = [
            A.mod(.lfo1, .pwm1, 0.36),
            A.mod(.env2, .noiseLevel, 0.18, curveShape: -0.45),
            A.mod(.lfo2, .finePitch, 0.16, via: .aftertouch)
        ]
    },
    ]

    // MARK: - Pad

    private static let padPresets: [SynthPreset] = [
        A.make("Cloud Bed", .pad) { p in
        p.osc1Waveform = .triangle
        p.osc1Volume = 0.44
        p.osc1Detune = -3
        p.osc2Enabled = true
        p.osc2Waveform = .wavetable
        p.osc2WavetableIndex = 4
        p.osc2WavetableMorph = 0.32
        p.osc2Volume = 0.30
        p.osc2Octave = 1
        p.osc2Detune = 5
        p.attack = 0.52
        p.ampDelay = 0.015
        p.decay = 0.50
        p.sustain = 0.85
        p.release = 1.35
        p.filterCutoff = 2850
        p.filterResonance = 0.14
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.22
        p.filterEnvDelay = 0.030
        p.filterAttack = 0.38
        p.filterDecay = 0.55
        p.filterSustain = 0.58
        p.filterRelease = 1.10
        p.dspReverbEnabled = true
        p.reverbMix = 0.24
        p.reverbRoomSize = 0.52
        p.reverbPreDelayMs = 30
        p.reverbModulation = 0.62
        p.reverbShimmer = 0.20
        p.chorusMix = 0.18
        p.chorusMode = .ensemble
        p.sceneHPFEnabled = true
        p.sceneHPFFrequency = 105
        p.masterVolume = 0.35
        p.macro2 = 0.30
        p.stereoEnabled = true
        p.stereoWidth = 1.25
        p.stereoHaasMs = 4.0
        p.analogDrift = 0.12
        p.lfoEnabled = true
        p.lfoRate = 0.14
        p.lfoStereoPhase = 135
        p.lfoTarget = .none
        p.mseg = A.loopingMSEG(rate: 0.14, [
            (0.0, 0.0, 0.0), (0.28, 0.75, -0.3), (0.58, -0.35, 0.25), (0.82, 0.55, -0.2), (1.0, 0.0, 0.2)
        ], continuous: true)
        p.mseg2 = A.loopingMSEG(rate: 0.19, [
            (0.0, -0.25, 0.0), (0.45, 0.65, -0.2), (0.80, 0.15, 0.2), (1.0, -0.25, 0.0)
        ], continuous: true)
        p.modMatrix = [
            A.mod(.macro2, .amp, 0.20),
            A.mod(.mseg, .cutoff, 0.36),
            A.mod(.mseg2, .wtMorph2, 0.36),
            A.mod(.lfo1, .pan, 0.26)
        ]
    },
        A.make("Glass Horizon", .pad) { p in
        p.osc1Waveform = .wavetable
        p.osc1Volume = 0.44
        p.osc1WavetableMorph = 0.24
        p.osc1WavetableIndex = 1
        p.osc2Enabled = true
        p.osc2Waveform = .sine
        p.osc2Volume = 0.28
        p.osc2Octave = 1
        p.osc2Detune = 5
        p.fmRatioEnabled = true
        p.fmCoarse = 3
        p.fmAmount = 0.14
        p.attack = 0.52
        p.decay = 0.55
        p.sustain = 0.84
        p.release = 1.40
        p.filterCutoff = 3800
        p.filterResonance = 0.16
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.22
        p.filterEnvDelay = 0.025
        p.filterAttack = 0.42
        p.filterDecay = 0.55
        p.filterSustain = 0.54
        p.filterRelease = 1.15
        p.lfoEnabled = true
        p.lfoRate = 0.14
        p.lfoStereoPhase = 140
        p.lfoDepth = 0.12
        p.lfoTarget = .none
        p.dspReverbEnabled = true
        p.reverbMix = 0.26
        p.reverbRoomSize = 0.52
        p.reverbPreDelayMs = 32
        p.reverbModulation = 0.64
        p.reverbShimmer = 0.22
        p.chorusMix = 0.18
        p.chorusMode = .ensemble
        p.sceneHPFEnabled = true
        p.sceneHPFFrequency = 120
        p.masterVolume = 0.35
        p.phaserEnabled = false
        p.phaserMode = .phaser2
        p.phaserMix = 0.12
        p.phaserRate = 0.10
        p.character = .air
        p.stereoEnabled = true
        p.stereoWidth = 1.24
        p.stereoHaasMs = 3.5
        p.mseg = A.loopingMSEG(rate: 0.16, [
            (0.0, -0.2, 0.0), (0.30, 0.7, -0.25), (0.65, 0.25, 0.2), (0.85, 0.85, -0.2), (1.0, -0.2, 0.2)
        ], continuous: true)
        p.modMatrix = [
            A.mod(.mseg, .wtMorph1, 0.38),
            A.mod(.lfo1, .pan, 0.26),
            A.mod(.env1, .fm, 0.18),
            A.mod(.modWheel, .cutoff, 0.28)
        ]
    },
        A.make("Analog Drift", .pad) { p in
        p.osc1Waveform = .sawtooth
        p.osc1Volume = 0.40
        p.osc1Octave = -1
        p.osc1Detune = -4
        p.osc2Enabled = true
        p.osc2Waveform = .sawtooth
        p.osc2Volume = 0.32
        p.osc2Detune = 7
        p.attack = 0.50
        p.decay = 0.48
        p.sustain = 0.86
        p.release = 1.35
        p.filterType = .ladder
        p.filterCutoff = 2450
        p.filterResonance = 0.20
        p.filterResonanceComp = 0.42
        p.filterDrive = 0.12
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.26
        p.filterEnvDelay = 0.025
        p.filterAttack = 0.40
        p.filterDecay = 0.52
        p.filterSustain = 0.54
        p.filterRelease = 1.10
        p.lfoEnabled = true
        p.lfoRate = 0.10
        p.lfoDepth = 0.10
        p.lfoStereoPhase = 120
        p.lfoTarget = .pitch
        p.dspReverbEnabled = true
        p.reverbMix = 0.24
        p.reverbRoomSize = 0.50
        p.reverbPreDelayMs = 28
        p.reverbModulation = 0.55
        p.reverbShimmer = 0.12
        p.chorusMix = 0.18
        p.chorusMode = .ensemble
        p.sceneHPFEnabled = true
        p.sceneHPFFrequency = 100
        p.masterVolume = 0.35
        p.analogDrift = 0.16
        p.stereoEnabled = true
        p.stereoWidth = 1.26
        p.stereoHaasMs = 4.5
        p.character = .warm
        p.lfoRowsFollowDepth = true
        p.mseg = A.loopingMSEG(rate: 0.12, [
            (0.0, -0.3, 0.0), (0.35, 0.8, -0.25), (0.70, 0.1, 0.2), (1.0, -0.3, 0.15)
        ], continuous: true)
        p.modMatrix = [
            A.mod(.mseg, .cutoff, 0.42),
            A.mod(.lfo1, .pan, 0.26)
        ]
    },
        A.make("Noir Pad", .pad) { p in
        p.osc1Waveform = .triangle
        p.osc1Volume = 0.46
        p.osc1Octave = -1
        p.osc1Detune = -3
        p.osc2Enabled = true
        p.osc2Waveform = .square
        p.osc2Volume = 0.16
        p.osc2PulseWidth = 0.44
        p.osc2Detune = 5
        p.attack = 0.60
        p.decay = 0.52
        p.sustain = 0.78
        p.release = 1.40
        p.filterType = .ladder
        p.filterCutoff = 920
        p.filterResonance = 0.20
        p.filterDrive = 0.10
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.18
        p.filterEnvDelay = 0.035
        p.filterAttack = 0.46
        p.filterDecay = 0.55
        p.filterSustain = 0.46
        p.filterRelease = 1.15
        p.reverbMix = 0.18
        p.reverbRoomSize = 0.50
        p.chorusMix = 0.16
        p.sceneHPFEnabled = true
        p.sceneHPFFrequency = 95
        p.masterVolume = 0.34
        p.stereoEnabled = true
        p.stereoWidth = 1.30
        p.stereoHaasMs = 5.0
        p.character = .warm
        p.noiseColor = .pink
        p.analogDrift = 0.15
        p.lfoEnabled = true
        p.lfoRate = 0.12
        p.lfoStereoPhase = 150
        p.lfoTarget = .none
        p.modMatrix = [
            A.mod(.lfo1, .cutoff, 0.34),
            A.mod(.lfo1, .pwm2, 0.28),
            A.mod(.lfo1, .pan, 0.22)
        ]
    },
        A.make("Air Choir", .pad) { p in
        p.osc1Waveform = .sawtooth
        p.osc1Volume = 0.64
        p.osc1Detune = -3
        p.osc2Enabled = true
        p.osc2Waveform = .triangle
        p.osc2Volume = 0.36
        p.osc2Octave = 1
        p.osc2Detune = 4
        p.attack = 0.50
        p.decay = 0.44
        p.sustain = 0.84
        p.release = 1.25
        p.filterType = .formant
        p.filterCutoff = 2200
        p.filterResonance = 0.10
        p.filterVowel = 0.25
        p.filter2Routing = .parallel
        p.filter2Type = .lowPass
        p.filter2Cutoff = 1850
        p.filter2Resonance = 0.12
        p.filter2Balance = 0.44
        p.lfoEnabled = true
        p.lfoRate = 0.18
        p.lfoStereoPhase = 160
        p.lfoTarget = .none
        p.reverbMix = 0.18
        p.reverbRoomSize = 0.50
        p.chorusMix = 0.16
        p.chorusMode = .ensemble
        p.sceneHPFEnabled = true
        p.sceneHPFFrequency = 130
        p.masterVolume = 0.34
        p.stereoEnabled = true
        p.stereoWidth = 1.24
        p.stereoHaasMs = 4.0
        p.character = .bright
        p.mseg = A.loopingMSEG(rate: 0.16, [
            (0.0, 0.0, 0.0), (0.35, 0.7, -0.25), (0.72, -0.3, 0.2), (1.0, 0.0, 0.15)
        ], continuous: true)
        p.mseg2 = A.loopingMSEG(rate: 0.11, [
            (0.0, -0.4, 0.0), (0.50, 0.5, 0.0), (1.0, -0.4, 0.0)
        ], continuous: true)
        p.modMatrix = [
            A.mod(.mseg, .vowel, 0.38),
            A.mod(.mseg2, .pan, 0.26)
        ]
    },
        A.make("Slow Motion", .pad) { p in
        p.osc1Waveform = .wavetable
        p.osc1Volume = 0.42
        p.osc1Octave = -1
        p.osc1WavetableMorph = 0.28
        p.osc1WavetableIndex = 2
        p.osc2Enabled = true
        p.osc2Waveform = .sawtooth
        p.osc2Octave = 1
        p.osc2Volume = 0.26
        p.osc2Detune = 5
        p.attack = 0.56
        p.decay = 0.55
        p.sustain = 0.85
        p.release = 1.45
        p.filterCutoff = 2650
        p.filterResonance = 0.16
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.24
        p.filterEnvDelay = 0.030
        p.filterAttack = 0.44
        p.filterDecay = 0.60
        p.filterSustain = 0.54
        p.filterRelease = 1.20
        p.lfoEnabled = true
        p.lfoRate = 0.08
        p.lfoDepth = 0.12
        p.lfoStereoPhase = 145
        p.lfoTarget = .filter
        p.dspReverbEnabled = true
        p.reverbMix = 0.24
        p.reverbRoomSize = 0.52
        p.reverbPreDelayMs = 30
        p.reverbModulation = 0.60
        p.reverbShimmer = 0.18
        p.chorusMix = 0.18
        p.chorusMode = .ensemble
        p.sceneHPFEnabled = true
        p.sceneHPFFrequency = 105
        p.masterVolume = 0.34
        p.character = .air
        p.stereoEnabled = true
        p.stereoWidth = 1.24
        p.stereoHaasMs = 4.0
        p.mseg = A.loopingMSEG(rate: 0.14, [
            (0.0, -0.35, 0.0), (0.38, 0.75, -0.25), (0.72, 0.10, 0.2), (1.0, -0.35, 0.15)
        ], continuous: true)
        p.modMatrix = [
            A.mod(.lfo1, .wtMorph1, 0.42),
            A.mod(.mseg, .cutoff, 0.34),
            A.mod(.lfo1, .pan, 0.26)
        ]
    },
    ]

    // MARK: - Keys

    private static let keysPresets: [SynthPreset] = [
        A.make("Soft EP", .keys) { p in
        p.osc1Waveform = .sine
        p.osc1Volume = 0.56
        p.osc2Enabled = true
        p.osc2Waveform = .triangle
        p.osc2Volume = 0.24
        p.osc2Octave = 1
        p.osc2Detune = 2
        p.fmRatioEnabled = true
        p.fmCoarse = 2
        p.fmFine = 0.015
        p.fmAmount = 0.18
        p.attack = 0.005
        p.decay = 0.55
        p.sustain = 0.35
        p.release = 0.42
        p.filterCutoff = 2200
        p.filterResonance = 0.14
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.22
        p.filterAttack = 0.003
        p.filterDecay = 0.26
        p.filterSustain = 0.20
        p.filterRelease = 0.24
        p.velocityToCutoff = 0.28
        p.velocityToEnvAmount = 0.26
        p.reverbMix = 0.12
        p.reverbRoomSize = 0.40
        p.chorusMix = 0.16
        p.masterVolume = 0.45
        p.distortionEnabled = true
        p.distortionType = .tapeSaturation
        p.distortionDrive = 0.10
        p.distortionTone = 0.48
        p.distortionMix = 0.10
        p.lfoEnabled = true
        p.lfoRate = 3.2
        p.lfoStereoPhase = 120
        p.lfoTarget = .none
        p.character = .warm
        p.modMatrix = [
            A.mod(.velocity, .fm, 0.28, curveShape: -0.25),
            A.mod(.lfo1, .pan, 0.30),
            A.mod(.velocity, .amp, 0.24)
        ]
    },
        A.make("Organ Soft", .keys) { p in
        p.osc1Waveform = .square
        p.osc1Volume = 0.38
        p.osc1PulseWidth = 0.48
        p.osc2Enabled = true
        p.osc2Waveform = .sine
        p.osc2Volume = 0.26
        p.osc2Octave = 1
        p.osc2Detune = 2
        p.subOscVolume = 0.16
        p.subOscWaveform = .sine
        p.attack = 0.018
        p.decay = 0.12
        p.sustain = 0.75
        p.release = 0.18
        p.filterCutoff = 2400
        p.filterResonance = 0.10
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.12
        p.filterAttack = 0.005
        p.filterDecay = 0.10
        p.filterSustain = 0.50
        p.filterRelease = 0.14
        p.velocityToCutoff = 0.18
        p.reverbMix = 0.14
        p.reverbRoomSize = 0.40
        p.chorusMix = 0.15
        p.masterVolume = 0.45
        p.rotaryEnabled = true
        p.rotaryMix = 0.78
        p.rotaryDrive = 0.16
        p.rotaryHornSlow = 0.75
        p.rotaryDrumSlow = 0.58
        p.distortionEnabled = true
        p.distortionType = .tubeSaturation
        p.distortionDrive = 0.12
        p.distortionMix = 0.10
        p.lfo2Enabled = true
        p.lfo2Rate = 0.75
        p.lfo2Target = .none
        p.character = .warm
        p.modMatrix = [
            A.mod(.lfo2, .amp, 0.30),
            A.mod(.velocity, .amp, 0.18)
        ]
    },
        A.make("Clav Tick", .keys) { p in
        p.osc1Waveform = .square
        p.osc1Volume = 0.44
        p.osc1PulseWidth = 0.26
        p.osc2Enabled = true
        p.osc2Waveform = .sawtooth
        p.osc2Volume = 0.16
        p.osc2Detune = 3
        p.fmRatioEnabled = true
        p.fmCoarse = 3
        p.fmAmount = 0.16
        p.attack = 0.002
        p.decay = 0.16
        p.sustain = 0.16
        p.release = 0.15
        p.filterCutoff = 2600
        p.filterResonance = 0.24
        p.filterDrive = 0.10
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.32
        p.filterAttack = 0.001
        p.filterDecay = 0.11
        p.filterSustain = 0.12
        p.filterRelease = 0.08
        p.velocityToCutoff = 0.30
        p.velocityToEnvAmount = 0.32
        p.transientEnabled = true
        p.transientAttack = 0.16
        p.transientSustain = -0.12
        p.reverbMix = 0.08
        p.reverbRoomSize = 0.32
        p.chorusMix = 0.14
        p.busGlueEnabled = true
        p.masterVolume = 0.45
        p.distortionEnabled = true
        p.distortionType = .tubeSaturation
        p.distortionDrive = 0.14
        p.distortionTone = 0.56
        p.distortionMix = 0.12
        p.modMatrix = [
            A.mod(.env2, .pwm1, 0.26),
            A.mod(.velocity, .fm, 0.24, curveShape: -0.25),
            A.mod(.velocity, .amp, 0.20)
        ]
    },
        A.make("Bell Keys", .keys) { p in
        p.osc1Waveform = .sine
        p.osc1Volume = 0.52
        p.osc2Enabled = true
        p.osc2Waveform = .sine
        p.osc2Volume = 0.28
        p.osc2Octave = 1
        p.osc2Detune = 4
        p.fmRatioEnabled = true
        p.fmCoarse = 4
        p.fmFine = 0.025
        p.fmAmount = 0.28
        p.attack = 0.002
        p.decay = 0.72
        p.sustain = 0.18
        p.release = 0.55
        p.filterCutoff = 4400
        p.filterResonance = 0.12
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.32
        p.filterAttack = 0.002
        p.filterDecay = 0.32
        p.filterSustain = 0.18
        p.filterRelease = 0.30
        p.velocityToCutoff = 0.30
        p.dspReverbEnabled = true
        p.reverbMix = 0.18
        p.reverbRoomSize = 0.46
        p.reverbPreDelayMs = 24
        p.reverbModulation = 0.42
        p.reverbShimmer = 0.16
        p.chorusMix = 0.16
        p.masterVolume = 0.46
        p.lfoEnabled = true
        p.lfoRate = 0.48
        p.lfoStereoPhase = 140
        p.lfoTarget = .none
        p.character = .air
        p.modMatrix = [
            A.mod(.velocity, .fm, 0.34, curveShape: -0.20),
            A.mod(.env2, .fm, 0.26),
            A.mod(.lfo1, .pan, 0.32),
            A.mod(.velocity, .amp, 0.26)
        ]
    },
        A.make("Rhodes Warm", .keys) { p in
        p.osc1Waveform = .sine
        p.osc1Volume = 0.56
        p.osc2Enabled = true
        p.osc2Waveform = .triangle
        p.osc2Volume = 0.22
        p.osc2Detune = 3
        p.osc2Octave = 1
        p.fmRatioEnabled = true
        p.fmCoarse = 2
        p.fmFine = 0.01
        p.fmAmount = 0.16
        p.attack = 0.005
        p.decay = 0.48
        p.sustain = 0.38
        p.release = 0.40
        p.filterType = .ladder
        p.filterCutoff = 1850
        p.filterResonance = 0.16
        p.filterDrive = 0.10
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.22
        p.filterAttack = 0.003
        p.filterDecay = 0.24
        p.filterSustain = 0.22
        p.filterRelease = 0.22
        p.velocityToCutoff = 0.28
        p.velocityToEnvAmount = 0.24
        p.reverbMix = 0.12
        p.reverbRoomSize = 0.40
        p.chorusMix = 0.15
        p.masterVolume = 0.45
        p.distortionEnabled = true
        p.distortionType = .tapeSaturation
        p.distortionDrive = 0.12
        p.distortionMix = 0.12
        p.lfoEnabled = true
        p.lfoRate = 3.8
        p.lfoStereoPhase = 180
        p.lfoTarget = .none
        p.analogDrift = 0.10
        p.character = .warm
        p.modMatrix = [
            A.mod(.lfo1, .pan, 0.34),
            A.mod(.velocity, .fm, 0.24, curveShape: -0.25),
            A.mod(.velocity, .amp, 0.24)
        ]
    },
    ]

    // MARK: - Pluck

    private static let pluckPresets: [SynthPreset] = [
        A.make("Nylon Pluck", .pluck) { p in
        p.osc1Waveform = .sawtooth
        p.osc1Volume = 0.48
        p.osc1Detune = -2
        p.osc2Enabled = true
        p.osc2Waveform = .sine
        p.osc2Volume = 0.22
        p.osc2Detune = 3
        p.noiseColor = .pink
        p.attack = 0.003
        p.decay = 0.28
        p.sustain = 0.12
        p.release = 0.22
        p.filterType = .ladder
        p.filterCutoff = 1550
        p.filterResonance = 0.16
        p.filterDrive = 0.10
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.34
        p.filterAttack = 0.002
        p.filterEnvHold = 0.006
        p.filterDecay = 0.12
        p.filterSustain = 0.08
        p.filterRelease = 0.16
        p.velocityToCutoff = 0.30
        p.velocityToEnvAmount = 0.30
        p.transientEnabled = true
        p.transientAttack = 0.24
        p.transientSustain = -0.10
        p.reverbMix = 0.12
        p.reverbRoomSize = 0.38
        p.delayMix = 0.12
        p.delayTempoSync = true
        p.delaySyncDivision = .eighth
        p.delayFeedback = 0.16
        p.delayPingPong = true
        p.masterVolume = 0.45
        p.analogDrift = 0.08
        p.character = .warm
        p.modMatrix = [
            A.mod(.env2, .noiseLevel, 0.16, curveShape: -0.45),
            A.mod(.velocity, .osc2Level, 0.28, curveShape: -0.25),
            A.mod(.velocity, .amp, 0.26)
        ]
    },
        A.make("Steel Spark", .pluck) { p in
        p.osc1Waveform = .square
        p.osc1Volume = 0.46
        p.osc1PulseWidth = 0.30
        p.osc2Enabled = true
        p.osc2Waveform = .triangle
        p.osc2Volume = 0.20
        p.osc2Octave = 1
        p.osc2Detune = 4
        p.noiseColor = .pink
        p.attack = 0.002
        p.decay = 0.24
        p.sustain = 0.10
        p.release = 0.18
        p.filterCutoff = 2800
        p.filterResonance = 0.18
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.32
        p.filterAttack = 0.001
        p.filterEnvHold = 0.005
        p.filterDecay = 0.12
        p.filterSustain = 0.08
        p.filterRelease = 0.14
        p.velocityToCutoff = 0.28
        p.velocityToEnvAmount = 0.28
        p.transientEnabled = true
        p.transientAttack = 0.28
        p.transientSustain = -0.12
        p.delayMix = 0.14
        p.delayTempoSync = true
        p.delaySyncDivision = .eighthD
        p.delayFeedback = 0.16
        p.delayPingPong = true
        p.reverbMix = 0.10
        p.reverbRoomSize = 0.38
        p.masterVolume = 0.45
        p.character = .bright
        p.modMatrix = [
            A.mod(.env2, .noiseLevel, 0.18, curveShape: -0.45),
            A.mod(.env2, .pwm1, 0.24),
            A.mod(.velocity, .amp, 0.26)
        ]
    },
        A.make("Kalimba Soft", .pluck) { p in
        p.osc1Waveform = .sine
        p.osc1Volume = 0.56
        p.osc2Enabled = true
        p.osc2Waveform = .sine
        p.osc2Volume = 0.20
        p.osc2Octave = 1
        p.osc2Detune = 4
        p.fmRatioEnabled = true
        p.fmCoarse = 3
        p.fmFine = 0.02
        p.fmAmount = 0.18
        p.attack = 0.002
        p.decay = 0.34
        p.sustain = 0.08
        p.release = 0.28
        p.filterCutoff = 2500
        p.filterResonance = 0.12
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.26
        p.filterAttack = 0.001
        p.filterDecay = 0.16
        p.filterSustain = 0.06
        p.filterRelease = 0.18
        p.velocityToCutoff = 0.26
        p.velocityToEnvAmount = 0.24
        p.transientEnabled = true
        p.transientAttack = 0.22
        p.transientSustain = -0.08
        p.reverbMix = 0.14
        p.reverbRoomSize = 0.42
        p.delayMix = 0.12
        p.delayTempoSync = true
        p.delaySyncDivision = .eighth
        p.delayFeedback = 0.14
        p.delayPingPong = true
        p.masterVolume = 0.45
        p.lfoEnabled = true
        p.lfoRate = 0.35
        p.lfoTarget = .none
        p.character = .warm
        p.modMatrix = [
            A.mod(.velocity, .fm, 0.28, curveShape: -0.20),
            A.mod(.env2, .fm, 0.18),
            A.mod(.lfo1, .pan, 0.22),
            A.mod(.velocity, .amp, 0.26)
        ]
    },
        A.make("WT Pluck", .pluck) { p in
        p.osc1Waveform = .wavetable
        p.osc1Volume = 0.52
        p.osc1WavetableMorph = 0.28
        p.osc1WavetableIndex = 2
        p.osc2Enabled = true
        p.osc2Waveform = .sine
        p.osc2Volume = 0.18
        p.osc2Octave = 1
        p.osc2Detune = 3
        p.attack = 0.003
        p.decay = 0.26
        p.sustain = 0.10
        p.release = 0.22
        p.filterCutoff = 2300
        p.filterResonance = 0.18
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.32
        p.filterAttack = 0.002
        p.filterDecay = 0.15
        p.filterSustain = 0.08
        p.filterRelease = 0.16
        p.velocityToCutoff = 0.28
        p.velocityToEnvAmount = 0.28
        p.transientEnabled = true
        p.transientAttack = 0.24
        p.transientSustain = -0.10
        p.reverbMix = 0.12
        p.reverbRoomSize = 0.40
        p.delayMix = 0.13
        p.delayTempoSync = true
        p.delaySyncDivision = .eighth
        p.delayFeedback = 0.16
        p.delayPingPong = true
        p.masterVolume = 0.45
        p.lfoEnabled = true
        p.lfoRate = 0.30
        p.lfoTarget = .none
        p.modMatrix = [
            A.mod(.env1, .wtMorph1, 0.28),
            A.mod(.lfo1, .pan, 0.22),
            A.mod(.velocity, .amp, 0.24)
        ]
    },
        A.make("Muted Guitar", .pluck) { p in
        p.osc1Waveform = .square
        p.osc1Volume = 0.48
        p.osc1PulseWidth = 0.36
        p.osc2Enabled = true
        p.osc2Waveform = .sawtooth
        p.osc2Volume = 0.16
        p.osc2Detune = -5
        p.attack = 0.002
        p.decay = 0.18
        p.sustain = 0.14
        p.release = 0.12
        p.filterType = .ladder
        p.filterCutoff = 1320
        p.filterResonance = 0.20
        p.filterDrive = 0.12
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.34
        p.filterAttack = 0.001
        p.filterEnvHold = 0.006
        p.filterDecay = 0.11
        p.filterSustain = 0.08
        p.filterRelease = 0.10
        p.velocityToCutoff = 0.30
        p.velocityToEnvAmount = 0.32
        p.transientEnabled = true
        p.transientAttack = 0.28
        p.transientSustain = -0.14
        p.reverbMix = 0.16
        p.reverbRoomSize = 0.34
        p.masterVolume = 0.45
        p.distortionEnabled = true
        p.distortionType = .tapeSaturation
        p.distortionDrive = 0.12
        p.distortionMix = 0.10
        p.noiseColor = .pink
        p.character = .warm
        p.modMatrix = [
            A.mod(.env2, .noiseLevel, 0.16, curveShape: -0.45),
            A.mod(.env2, .pwm1, 0.24),
            A.mod(.velocity, .amp, 0.28)
        ]
    },
    ]

    // MARK: - Strings

    private static let stringsPresets: [SynthPreset] = [
        A.make("Section Soft", .strings) { p in
        p.osc1Waveform = .sawtooth
        p.osc1Volume = 0.38
        p.osc1Detune = -4
        p.osc2Enabled = true
        p.osc2Waveform = .sawtooth
        p.osc2Volume = 0.30
        p.osc2Octave = 1
        p.osc2Detune = 6
        p.attack = 0.28
        p.ampDelay = 0.020
        p.decay = 0.38
        p.sustain = 0.85
        p.release = 0.80
        p.filterType = .ladder
        p.filterCutoff = 2650
        p.filterResonance = 0.16
        p.filterResonanceComp = 0.36
        p.filterDrive = 0.08
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.24
        p.filterEnvDelay = 0.040
        p.filterAttack = 0.22
        p.filterDecay = 0.40
        p.filterSustain = 0.58
        p.filterRelease = 0.65
        p.velocityToCutoff = 0.22
        p.dspReverbEnabled = true
        p.reverbMix = 0.22
        p.reverbRoomSize = 0.48
        p.reverbPreDelayMs = 28
        p.reverbModulation = 0.56
        p.reverbShimmer = 0.12
        p.chorusMix = 0.18
        p.chorusMode = .ensemble
        p.sceneHPFEnabled = true
        p.sceneHPFFrequency = 110
        p.masterVolume = 0.34
        p.stereoEnabled = true
        p.stereoWidth = 1.24
        p.stereoHaasMs = 4.0
        p.analogDrift = 0.14
        p.character = .warm
        p.macro1 = 0.28
        p.lfoEnabled = true
        p.lfoRate = 4.8
        p.lfoDepth = 0.06
        p.lfoStereoPhase = 120
        p.lfoTarget = .pitch
        p.mseg = A.loopingMSEG(rate: 0.14, [
            (0.0, 0.0, 0.0), (0.35, 0.7, -0.25), (0.70, -0.2, 0.2), (1.0, 0.0, 0.15)
        ], continuous: true)
        p.modMatrix = [
            A.mod(.macro1, .cutoff, 0.25),
            A.mod(.mseg, .cutoff, 0.34),
            A.mod(.modWheel, .lfoDepth, 0.30)
        ]
    },
        A.make("Cello Warm", .strings) { p in
        p.osc1Waveform = .sawtooth
        p.osc1Volume = 0.48
        p.osc1Octave = -1
        p.osc1Detune = -3
        p.osc2Enabled = true
        p.osc2Waveform = .sawtooth
        p.osc2Volume = 0.24
        p.osc2Octave = -1
        p.osc2Detune = 5
        p.attack = 0.20
        p.ampDelay = 0.015
        p.decay = 0.34
        p.sustain = 0.82
        p.release = 0.65
        p.filterType = .ladder
        p.filterCutoff = 1480
        p.filterResonance = 0.20
        p.filterResonanceComp = 0.44
        p.filterDrive = 0.12
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.28
        p.filterEnvDelay = 0.035
        p.filterAttack = 0.16
        p.filterDecay = 0.32
        p.filterSustain = 0.50
        p.filterRelease = 0.45
        p.velocityToCutoff = 0.24
        p.dspReverbEnabled = true
        p.reverbMix = 0.20
        p.reverbRoomSize = 0.44
        p.reverbPreDelayMs = 26
        p.reverbModulation = 0.52
        p.chorusMix = 0.16
        p.chorusMode = .ensemble
        p.sceneHPFEnabled = true
        p.sceneHPFFrequency = 95
        p.masterVolume = 0.35
        p.analogDrift = 0.14
        p.character = .warm
        p.lfoEnabled = true
        p.lfoRate = 4.6
        p.lfoDepth = 0.06
        p.lfoTarget = .pitch
        p.mseg = A.loopingMSEG(rate: 0.16, [
            (0.0, -0.2, 0.0), (0.38, 0.75, -0.25), (0.75, 0.1, 0.2), (1.0, -0.2, 0.15)
        ], continuous: true)
        p.modMatrix = [
            A.mod(.mseg, .cutoff, 0.34),
            A.mod(.env1, .cutoff, 0.20),
            A.mod(.modWheel, .lfoDepth, 0.30)
        ]
    },
        A.make("High Ensemble", .strings) { p in
        p.osc1Waveform = .sawtooth
        p.osc1Volume = 0.36
        p.osc1Octave = 1
        p.osc1Detune = -4
        p.osc2Enabled = true
        p.osc2Waveform = .sawtooth
        p.osc2Volume = 0.28
        p.osc2Octave = 1
        p.osc2Detune = 7
        p.attack = 0.24
        p.ampDelay = 0.020
        p.decay = 0.35
        p.sustain = 0.84
        p.release = 0.72
        p.filterCutoff = 3650
        p.filterResonance = 0.14
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.24
        p.filterEnvDelay = 0.040
        p.filterAttack = 0.20
        p.filterDecay = 0.36
        p.filterSustain = 0.58
        p.filterRelease = 0.60
        p.velocityToCutoff = 0.22
        p.dspReverbEnabled = true
        p.reverbMix = 0.24
        p.reverbRoomSize = 0.48
        p.reverbPreDelayMs = 30
        p.reverbModulation = 0.58
        p.reverbShimmer = 0.16
        p.chorusMix = 0.18
        p.chorusMode = .ensemble
        p.sceneHPFEnabled = true
        p.sceneHPFFrequency = 135
        p.masterVolume = 0.32
        p.stereoEnabled = true
        p.stereoWidth = 1.26
        p.stereoHaasMs = 4.0
        p.analogDrift = 0.12
        p.character = .air
        p.lfoEnabled = true
        p.lfoRate = 5.0
        p.lfoDepth = 0.06
        p.lfoStereoPhase = 140
        p.lfoTarget = .pitch
        p.mseg = A.loopingMSEG(rate: 0.18, [
            (0.0, 0.0, 0.0), (0.32, 0.7, -0.2), (0.68, -0.15, 0.2), (1.0, 0.0, 0.15)
        ], continuous: true)
        p.modMatrix = [
            A.mod(.mseg, .cutoff, 0.34),
            A.mod(.lfo1, .pan, 0.24)
        ]
    },
        A.make("Tremolo Strings", .strings) { p in
        p.osc1Waveform = .sawtooth
        p.osc1Volume = 0.40
        p.osc1Detune = -3
        p.osc2Enabled = true
        p.osc2Waveform = .sawtooth
        p.osc2Volume = 0.26
        p.osc2Detune = 7
        p.attack = 0.24
        p.decay = 0.30
        p.sustain = 0.82
        p.release = 0.65
        p.filterCutoff = 1650
        p.filterResonance = 0.12
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.16
        p.filterAttack = 0.18
        p.filterDecay = 0.30
        p.filterSustain = 0.50
        p.filterRelease = 0.50
        p.velocityToCutoff = 0.20
        p.lfoEnabled = true
        p.lfoRate = 4.8
        p.lfoDepth = 0.50
        p.lfoTarget = .none
        p.reverbMix = 0.18
        p.reverbRoomSize = 0.46
        p.chorusMix = 0.15
        p.sceneHPFEnabled = true
        p.sceneHPFFrequency = 110
        p.masterVolume = 0.34
        p.stereoEnabled = true
        p.stereoWidth = 1.22
        p.stereoHaasMs = 3.5
        p.analogDrift = 0.12
        p.character = .warm
        p.lfoRowsFollowDepth = true
        p.mseg2 = A.loopingMSEG(rate: 0.15, [
            (0.0, -0.25, 0.0), (0.40, 0.75, -0.25), (0.75, 0.15, 0.2), (1.0, -0.25, 0.15)
        ], continuous: true)
        p.modMatrix = [
            A.mod(.lfo1, .amp, 0.26),
            A.mod(.mseg2, .cutoff, 0.34)
        ]
    },
        A.make("WT Orchestra", .strings) { p in
        p.osc1Waveform = .wavetable
        p.osc1Volume = 0.38
        p.osc1WavetableMorph = 0.34
        p.osc1WavetableIndex = 2
        p.osc2Enabled = true
        p.osc2Waveform = .sawtooth
        p.osc2Volume = 0.22
        p.osc2Detune = 5
        p.attack = 0.30
        p.ampDelay = 0.025
        p.decay = 0.36
        p.sustain = 0.84
        p.release = 0.78
        p.filterCutoff = 1750
        p.filterResonance = 0.12
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.18
        p.filterEnvDelay = 0.045
        p.filterAttack = 0.24
        p.filterDecay = 0.38
        p.filterSustain = 0.52
        p.filterRelease = 0.65
        p.velocityToCutoff = 0.20
        p.reverbMix = 0.18
        p.reverbRoomSize = 0.48
        p.chorusMix = 0.16
        p.sceneHPFEnabled = true
        p.sceneHPFFrequency = 115
        p.masterVolume = 0.32
        p.stereoEnabled = true
        p.stereoWidth = 1.26
        p.stereoHaasMs = 4.0
        p.analogDrift = 0.12
        p.lfoEnabled = true
        p.lfoRate = 0.20
        p.lfoStereoPhase = 135
        p.lfoTarget = .none
        p.modMatrix = [
            A.mod(.lfo1, .wtMorph1, 0.36),
            A.mod(.lfo1, .cutoff, 0.22)
        ]
    },
    ]

    // MARK: - FX

    private static let fxPresets: [SynthPreset] = [
        A.make("Shimmer Rise", .fx) { p in
        p.osc1Waveform = .wavetable
        p.osc1Volume = 0.44
        p.osc1Octave = 1
        p.osc1WavetableMorph = 0.25
        p.osc1WavetableIndex = 2
        p.osc2Enabled = true
        p.osc2Waveform = .triangle
        p.osc2Volume = 0.20
        p.osc2Detune = 5
        p.attack = 0.28
        p.decay = 0.45
        p.sustain = 0.72
        p.release = 0.95
        p.filterCutoff = 2000
        p.filterResonance = 0.16
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.22
        p.filterAttack = 0.35
        p.filterDecay = 0.55
        p.filterSustain = 0.60
        p.filterRelease = 0.85
        p.reverbMix = 0.32
        p.reverbRoomSize = 0.52
        p.reverbShimmer = 0.26
        p.chorusMix = 0.14
        p.frequencyShifterEnabled = true
        p.frequencyShifterShiftHz = 8
        p.frequencyShifterMix = 0.22
        p.masterVolume = 0.40
        p.fxOrder = A.orderDelayFirst
        p.stereoEnabled = true
        p.stereoWidth = 1.28
        p.stereoHaasMs = 4.5
        p.lfoEnabled = true
        p.lfoRate = 0.18
        p.lfoTarget = .none
        p.mseg = A.loopingMSEG(rate: 0.20, [
            (0.0, -0.4, 0.0), (0.35, 0.4, -0.2), (0.75, 0.9, 0.15), (1.0, -0.4, 0.2)
        ])
        p.modMatrix = [
            A.mod(.lfo1, .cutoff, 0.24),
            A.mod(.mseg, .wtMorph1, 0.32),
            A.mod(.lfo1, .pan, 0.22)
        ]
    },
        A.make("Noise Sweep", .fx) { p in
        p.osc1Waveform = .noise
        p.osc1Volume = 0.40
        p.osc2Enabled = true
        p.osc2Waveform = .triangle
        p.osc2Volume = 0.16
        p.osc2Detune = 4
        p.attack = 0.12
        p.decay = 0.45
        p.sustain = 0.58
        p.release = 0.55
        p.filterType = .bandPass
        p.filterCutoff = 1400
        p.filterResonance = 0.34
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.26
        p.filterAttack = 0.18
        p.filterDecay = 0.45
        p.filterSustain = 0.40
        p.filterRelease = 0.50
        p.lfoEnabled = true
        p.lfoRate = 0.24
        p.lfoDepth = 0.28
        p.lfoTarget = .filter
        p.perlinRate = 1.6
        p.reverbMix = 0.31
        p.reverbRoomSize = 0.50
        p.delayMix = 0.12
        p.delayTime = 0.32
        p.delayFeedback = 0.18
        p.delayPingPong = true
        p.masterVolume = 0.38
        p.noiseColor = .pink
        p.fxOrder = A.orderDirtLast
        p.stereoEnabled = true
        p.stereoWidth = 1.26
        p.modMatrix = [
            A.mod(.smoothRandom, .cutoff, 0.32),
            A.mod(.lfo1, .pan, 0.28),
            A.mod(.lfo1, .cutoff, 0.24)
        ]
    },
        A.make("Glitch Arp", .fx) { p in
        p.osc1Waveform = .square
        p.osc1Volume = 0.46
        p.osc1Octave = 1
        p.osc1PulseWidth = 0.22
        p.osc2Enabled = true
        p.osc2Waveform = .noise
        p.osc2Volume = 0.14
        p.osc2FixedFrequency = true
        p.osc2FrequencyHz = 317
        p.attack = 0.003
        p.decay = 0.11
        p.sustain = 0.24
        p.release = 0.08
        p.filterCutoff = 2800
        p.filterResonance = 0.26
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.28
        p.filterAttack = 0.002
        p.filterDecay = 0.09
        p.filterSustain = 0.15
        p.filterRelease = 0.07
        p.reverbMix = 0.30
        p.reverbRoomSize = 0.38
        p.delayMix = 0.14
        p.delayTime = 0.14
        p.delayFeedback = 0.18
        p.delayPingPong = true
        p.masterVolume = 0.45
        p.arpMode = .random
        p.arpRate = .sixteenth
        p.arpGateLength = 0.52
        p.arpSwing = 0.14
        p.sequencerData = A.proSequencePattern(
            notes: [0, 12, -5, 7, 15, 0, 10, 3],
            ratchets: [2: 3, 9: 2, 13: 4],
            ties: [5],
            probabilities: [4: 0.65, 11: 0.70, 15: 0.80],
            octaves: [6: 1, 14: -1]
        )
        p.distortionEnabled = true
        p.distortionType = .bitcrusher
        p.distortionDrive = 0.14
        p.distortionMix = 0.16
        p.lfoEnabled = true
        p.lfoRate = 3.6
        p.lfoTarget = .none
        p.modMatrix = [
            A.mod(.sampleAndHold, .pan, 0.26),
            A.mod(.lfo1, .pwm1, 0.30),
            A.mod(.lfo1, .pan, 0.24)
        ]
    },
        A.make("Deep Drone", .fx) { p in
        p.osc1Waveform = .sawtooth
        p.osc1Volume = 0.38
        p.osc1Octave = -2
        p.osc1Detune = -3
        p.osc2Enabled = true
        p.osc2Waveform = .sine
        p.osc2Volume = 0.32
        p.osc2Octave = -1
        p.osc2Detune = 4
        p.osc2FixedFrequency = true
        p.osc2FrequencyHz = 110
        p.subOscVolume = 0.16
        p.subOscWaveform = .triangle
        p.attack = 0.48
        p.decay = 0.55
        p.sustain = 0.90
        p.release = 1.35
        p.filterType = .ladder
        p.filterCutoff = 520
        p.filterResonance = 0.22
        p.filterDrive = 0.12
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.18
        p.filterAttack = 0.40
        p.filterDecay = 0.60
        p.filterSustain = 0.55
        p.filterRelease = 1.10
        p.lfoEnabled = true
        p.lfoRate = 0.06
        p.lfoDepth = 0.16
        p.lfoTarget = .filter
        p.perlinRate = 0.45
        p.reverbMix = 0.32
        p.reverbRoomSize = 0.52
        p.chorusMix = 0.14
        p.masterVolume = 0.36
        p.stereoEnabled = true
        p.stereoWidth = 1.24
        p.stereoMonoBassHz = 110
        p.character = .warm
        p.mseg2 = A.loopingMSEG(rate: 0.12, [
            (0.0, -0.4, 0.0), (0.35, 0.7, -0.3), (0.70, -0.2, 0.2), (1.0, -0.4, 0.0)
        ], continuous: true)
        p.modMatrix = [
            A.mod(.mseg2, .cutoff, 0.32),
            A.mod(.smoothRandom, .pan, 0.24),
            A.mod(.lfo1, .pan, 0.20)
        ]
    },
        A.make("Space Pluck FX", .fx) { p in
        p.osc1Waveform = .wavetable
        p.osc1Volume = 0.46
        p.osc1WavetableMorph = 0.34
        p.osc1WavetableIndex = 3
        p.osc2Enabled = true
        p.osc2Waveform = .triangle
        p.osc2Volume = 0.20
        p.osc2Octave = 1
        p.osc2Detune = 8
        p.osc2FixedFrequency = true
        p.osc2FrequencyHz = 660
        p.attack = 0.004
        p.decay = 0.34
        p.sustain = 0.14
        p.release = 0.55
        p.filterCutoff = 2600
        p.filterResonance = 0.20
        p.filterEnvUseDedicatedADSR = true
        p.filterEnvelopeAmount = 0.28
        p.filterAttack = 0.002
        p.filterDecay = 0.20
        p.filterSustain = 0.12
        p.filterRelease = 0.30
        p.reverbMix = 0.31
        p.reverbRoomSize = 0.50
        p.delayMix = 0.14
        p.delayTime = 0.32
        p.delayFeedback = 0.18
        p.delayPingPong = true
        p.frequencyShifterEnabled = true
        p.frequencyShifterShiftHz = 14
        p.frequencyShifterMix = 0.22
        p.masterVolume = 0.43
        p.arpMode = .upDown
        p.arpRate = .eighth
        p.fxOrder = A.orderVerbEarly
        p.eqEnabled = true
        p.eqLowGain = -2
        p.eqMidGain = 1
        p.eqHighGain = 1
        p.lfoEnabled = true
        p.lfoRate = 0.26
        p.lfoTarget = .none
        p.modMatrix = [
            A.mod(.lfo1, .wtMorph1, 0.32),
            A.mod(.sampleAndHold, .pan, 0.26),
            A.mod(.lfo1, .pan, 0.22)
        ]
    },
    ]
}
