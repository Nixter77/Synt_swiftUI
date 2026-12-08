//
//  FactoryAuthoring.swift
//  Shared builder for the SYNT_30 factory, expansion, and MPE banks.
//  Init is never built here.
//

import Foundation

// SYNT_32 dead paths — never target these in factory presets:
// 1. Env2 / Mod Env / Random / S&H as a matrix source into a global destination
//    (cutoff, resonance, WT morph, vowel, FX mix, LFO rate/depth): the engine ignores it.
//    Use LFO1 / LFO2 / MSEG / velocity / aftertouch / mod wheel instead.
// 2. Formant filter ignores cutoff, resonance and filter env. Modulate `.vowel` only.
// 3. `dspReverbEnabled` is never set by default, so reverb in fxOrder / matrix is weak.
//    Set it to true on every preset where reverb should take part.
enum FactoryAuthoring {
    static let orderDelayFirst: [FXSlotID] = [.delay, .chorus, .eq, .distortion, .phaser, .reverb]
    static let orderDirtLast: [FXSlotID] = [.eq, .phaser, .chorus, .delay, .reverb, .distortion]
    static let orderVerbEarly: [FXSlotID] = [.reverb, .eq, .distortion, .phaser, .chorus, .delay]

    static func mod(
        _ source: ModSource,
        _ destination: ModDestination,
        _ amount: Float,
        curve: ModCurve = .linear,
        curveShape: Float = 0,
        via: ModSource? = nil
    ) -> ModMatrixEntry {
        ModMatrixEntry(
            source: source,
            destination: destination,
            amount: amount,
            curve: curve,
            curveShape: curveShape,
            viaSource: via
        )
    }

    /// Three-point MSEG. Empty points would leave the generator idle.
    static func shape(rate: Float, _ start: Float, _ mid: Float, _ end: Float) -> MSEGPreset {
        var shape = MSEGPreset()
        shape.points = [
            DSPMSEGPoint(time: 0, value: start),
            DSPMSEGPoint(time: 0.42, value: mid, curve: -0.22),
            DSPMSEGPoint(time: 1, value: end, curve: 0.18)
        ]
        shape.rateHz = rate
        shape.sustainIndex = nil
        shape.triggerMode = .retrigger
        return shape
    }

    /// Multi-point looping MSEG (`loopStartIndex: 0`, `loopEndIndex` at final point, no sustain lock).
    static func loopingMSEG(
        rate: Float,
        _ points: [(time: Float, value: Float, curve: Float)],
        continuous: Bool = false
    ) -> MSEGPreset {
        var mseg = MSEGPreset()
        let mapped = points
            .map { DSPMSEGPoint(time: $0.time, value: $0.value, curve: $0.curve) }
            .sorted { $0.time < $1.time }
        mseg.points = mapped
        mseg.rateHz = rate
        mseg.isOneShot = false
        mseg.sustainIndex = nil
        mseg.triggerMode = continuous ? .continuous : .retrigger
        if mapped.count >= 2 {
            mseg.loopStartIndex = 0
            mseg.loopEndIndex = mapped.count - 1
        }
        return mseg
    }

    /// Tie, ratchet, and probability so the step is Sequencer Pro, not a plain gate.
    static func proSequence() -> [SequencerStep] {
        let notes = [0, 0, 3, 7, 7, 10, 12, 7, 3, 0, -5, 7, 12, 10, 7, 0]
        return (0..<16).map { index in
            SequencerStep(
                isActive: index % 2 == 0 || index == 9,
                noteOffset: notes[index],
                velocity: index % 4 == 0 ? 0.9 : 0.72,
                octave: index == 14 ? 1 : 0,
                tie: index == 4 || index == 10,
                gate: 0.62,
                ratchet: index == 8 ? 2 : 1,
                probability: index == 12 ? 0.75 : 1
            )
        }
    }

    /// Musical 16-step Sequencer Pro pattern builder with per-step ratchets, ties, octaves, and probability.
    static func proSequencePattern(
        notes: [Int],
        activeSteps: Set<Int>? = nil,
        ratchets: [Int: Int] = [:],
        ties: Set<Int> = [],
        probabilities: [Int: Float] = [:],
        octaves: [Int: Int] = [:],
        gate: Float = 0.58
    ) -> [SequencerStep] {
        return (0..<16).map { index in
            let active = activeSteps?.contains(index) ?? (index % 2 == 0 || index == 7 || index == 11)
            return SequencerStep(
                isActive: active,
                noteOffset: notes[index % max(1, notes.count)],
                velocity: index % 4 == 0 ? 0.92 : (index % 2 == 0 ? 0.76 : 0.64),
                octave: octaves[index] ?? 0,
                tie: ties.contains(index),
                gate: gate,
                ratchet: ratchets[index] ?? 1,
                probability: probabilities[index] ?? 1.0
            )
        }
    }

    /// Starts from `SynthPreset(name:category:)`, then applies the factory
    /// authoring defaults (osc 2 off, darker filter, quieter master). The body
    /// overrides only the fields that patch needs. Init is never built here.
    static func make(
        _ name: String,
        _ category: PresetCategory,
        _ body: (inout SynthPreset) -> Void
    ) -> SynthPreset {
        var preset = SynthPreset(name: name, category: category)
        preset.osc1Volume = 0.58
        preset.osc2Enabled = false
        preset.osc2Volume = 0.28
        preset.osc2Detune = 5
        preset.attack = 0.012
        preset.decay = 0.24
        preset.sustain = 0.72
        preset.release = 0.28
        preset.filterCutoff = 1600
        preset.filterResonance = 0.16
        preset.filterAttack = 0.008
        preset.filterDecay = 0.26
        preset.filterSustain = 0.4
        preset.filterRelease = 0.24
        preset.lfoRate = 0.4
        preset.lfoDepth = 0.2
        preset.lfoTarget = .none
        preset.lfo2Rate = 0.15
        preset.lfo2Depth = 0.2
        preset.reverbMix = 0.06
        preset.reverbRoomSize = 0.34
        preset.delayTime = 0.28
        preset.delayFeedback = 0.16
        preset.masterVolume = 0.46
        preset.arpRate = .eighth
        preset.phaserRate = 0.25
        preset.phaserMix = 0.22
        preset.distortionDrive = 0.14
        preset.distortionMix = 0.08
        preset.filter2Type = .bandPass
        preset.filter2Cutoff = 1400
        preset.filter2Resonance = 0.22
        preset.filter2Balance = 0.58
        body(&preset)
        if preset.unisonVoices <= 1 {
            preset.unisonDetune = 0
            preset.unisonSpread = 0
        }
        return preset
    }
}

// MARK: - SYNT_32 character pass

/// Pushes factory values into the upper part of the PRESET_TASTE bands and
/// enforces the SYNT_32 floors (docs/PRESET_TASTE.md, rule blocks A–E).
/// Values only: it edits preset fields, never the engine. Init is never passed in.
extension FactoryAuthoring {
    /// Categories the pass touches.
    static let characterCategories: Set<PresetCategory> = Set(PresetCategory.allCases)

    static let deadSources: Set<ModSource> = [.env2, .modEnv, .random, .sampleAndHold]
    /// Destinations read once per sample from the global matrix scan.
    static let globalDestinations: Set<ModDestination> = [
        .cutoff, .resonance, .wtMorph1, .wtMorph2, .vowel, .chorusMix, .delayMix, .reverbMix, .lfoRate, .lfoDepth
    ]
    static let pitchDestinations: Set<ModDestination> = [.pitch1, .pitch2, .finePitch]
    /// Sources that move without a performer touching a controller.
    static let liveSources: Set<ModSource> = [
        .lfo1, .lfo2, .velocity, .env1, .keyTrack, .mseg, .mseg2, .smoothRandom, .envelopeFollower, .env2, .modEnv
    ]

    static func isDeadRow(_ entry: ModMatrixEntry) -> Bool {
        deadSources.contains(entry.source) && globalDestinations.contains(entry.destination)
    }

    /// Formant ignores cutoff, resonance and filter env, so those rows are not motion.
    static func isFormantDeadRow(_ entry: ModMatrixEntry, _ p: SynthPreset) -> Bool {
        p.filterType == .formant && (entry.destination == .cutoff || entry.destination == .resonance)
    }

    /// Strongest audible-by-default modulator (matrix row or enabled LFO direct target).
    static func strongestMotion(_ p: SynthPreset) -> Float {
        var best: Float = 0
        for e in p.modMatrix where liveSources.contains(e.source) && !isDeadRow(e) && !isFormantDeadRow(e, p) {
            if (e.source == .mseg && p.mseg.points.isEmpty) || (e.source == .mseg2 && p.mseg2.points.isEmpty) { continue }
            best = max(best, abs(e.amount))
        }
        if p.lfoEnabled && p.lfoTarget != .none && !(p.filterType == .formant && p.lfoTarget == .filter) {
            best = max(best, p.lfoDepth)
        }
        if p.lfo2Enabled && p.lfo2Target != .none && !(p.filterType == .formant && p.lfo2Target == .filter) {
            best = max(best, p.lfo2Depth)
        }
        return best
    }

    static func resonanceBand(_ c: PresetCategory) -> (lo: Float, hi: Float) {
        switch c {
        case .pad, .strings: return (0.10, 0.45)
        case .keys, .pluck: return (0.15, 0.55)
        default: return (0.20, 0.70)
        }
    }

    static func widthBand(_ c: PresetCategory) -> (lo: Float, hi: Float) {
        switch c {
        case .bass: return (0.90, 1.30)
        case .lead: return (1.00, 1.50)
        case .pad: return (1.20, 1.80)
        case .strings: return (1.15, 1.70)
        case .keys: return (1.00, 1.45)
        case .pluck: return (1.05, 1.55)
        case .brass: return (1.00, 1.40)
        case .arp: return (1.05, 1.60)
        case .fx: return (1.15, 1.85)
        }
    }

    /// `salt` keeps width sequences of different banks apart.
    static func characterPass(_ bank: [SynthPreset], salt: Int = 0) -> [SynthPreset] {
        var counters: [PresetCategory: Int] = [:]
        return bank.map { preset in
            let index = counters[preset.category, default: 0]
            counters[preset.category] = index + 1
            guard characterCategories.contains(preset.category), preset.name != "Init" else { return preset }
            var p = preset
            character(&p, index: index, salt: salt)
            return p
        }
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    static func character(_ p: inout SynthPreset, index i: Int, salt: Int) {
        let c = p.category
        let acid = p.name.localizedCaseInsensitiveContains("acid")
        let upper = i % 5 < 2 || acid
        let formant = p.filterType == .formant
        let dirtCategory = c == .bass || c == .lead || c == .brass

        // A — resonance and filter env into the upper part of the band.
        if !formant {
            let band = resonanceBand(c)
            let upperFloor = band.lo + (band.hi - band.lo) * 2 / 3
            let floor = band.lo + (band.hi - band.lo) * 0.35
            p.filterResonance = min(band.hi, max(p.filterResonance, upper ? upperFloor + 0.03 : floor))
            let envFloor: Float
            switch c {
            case .brass: envFloor = 0.42
            case .bass, .lead, .pluck, .arp: envFloor = 0.35
            case .keys: envFloor = 0.28
            case .fx: envFloor = 0.25
            case .pad, .strings: envFloor = 0.18
            }
            if p.filterEnvelopeAmount >= 0 {
                p.filterEnvelopeAmount = min(0.70, max(p.filterEnvelopeAmount, upper ? 0.52 : envFloor))
            }
        }
        if acid {
            p.filterResonance = min(0.70, max(p.filterResonance, 0.63))
            p.filterEnvelopeAmount = min(0.70, max(p.filterEnvelopeAmount, 0.58))
            p.portamento = p.portamento < 0.02 || p.portamento > 0.08 ? 0.045 : p.portamento
        }
        if c == .brass {
            p.filterAttack = min(p.filterAttack, 0.03)
        }

        // B — dirt.
        if dirtCategory && (i % 5 < 4 || acid) {
            p.distortionEnabled = true
            let cap: Float = c == .brass ? 0.30 : 0.35
            p.distortionMix = min(cap, max(p.distortionMix, upper ? 0.30 : 0.20, acid ? 0.24 : 0))
            p.distortionDrive = max(p.distortionDrive, 0.22)
        }
        if p.distortionEnabled && p.distortionMix < 0.12 {
            if c == .pad || c == .strings {
                p.distortionEnabled = false
            } else {
                p.distortionMix = 0.14
            }
        }

        // C — matrix hygiene: no dead paths, no rows under 0.15.
        var rows: [ModMatrixEntry] = []
        var droppedLFO1Vibrato = false
        for var e in p.modMatrix {
            if isDeadRow(e) {
                if e.source == .random || e.source == .sampleAndHold {
                    e.source = .smoothRandom
                } else {
                    if e.destination == .cutoff && !formant && e.amount > 0 {
                        p.filterEnvelopeAmount = min(0.70, max(p.filterEnvelopeAmount, e.amount))
                    }
                    continue
                }
            }
            if abs(e.amount) < 0.15 {
                if e.amount == 0 || pitchDestinations.contains(e.destination) {
                    if e.source == .lfo1 && e.amount != 0 { droppedLFO1Vibrato = true }
                    continue
                }
                e.amount = e.amount < 0 ? -0.15 : 0.15
            }
            rows.append(e)
        }
        if droppedLFO1Vibrato && !p.lfoEnabled && !rows.contains(where: { $0.source == .lfo1 }) {
            p.lfoEnabled = true
            p.lfoTarget = .pitch
            p.lfoTempoSync = false
            p.lfoRate = min(6.0, max(4.5, p.lfoRate))
            p.lfoDepth = 0.10
        }
        if c == .lead && p.lfoEnabled && p.lfoTarget == .pitch {
            p.lfoDepth = max(p.lfoDepth, 0.10)
        }
        if c == .lead && p.lfo2Enabled && p.lfo2Target == .pitch {
            p.lfo2Depth = max(p.lfo2Depth, 0.10)
        }

        // Wobble bass: LFO1 → cutoff ≥ 0.30 (never Env2 → matrix).
        if p.name.localizedCaseInsensitiveContains("wobble") && !formant {
            if let k = rows.firstIndex(where: { $0.source == .lfo1 && $0.destination == .cutoff }) {
                rows[k].amount = (rows[k].amount < 0 ? -1 : 1) * max(abs(rows[k].amount), 0.34)
            } else if p.lfoEnabled && p.lfoTarget == .filter {
                p.lfoDepth = max(p.lfoDepth, 0.34)
            } else if rows.count < 16 {
                rows.append(mod(.lfo1, .cutoff, 0.34))
            }
        }

        // Pads / strings: slow LFO or MSEG ≥ 0.30 on cutoff, WT morph, or vowel.
        if c == .pad || c == .strings {
            let dest: ModDestination = formant ? .vowel : (p.osc1Waveform == .wavetable ? .wtMorph1 : .cutoff)
            let amount: Float = upper ? 0.42 : 0.32
            func slow(_ r: Float) -> Float { min(0.30, max(0.05, r)) }
            if let k = rows.firstIndex(where: { $0.source == .lfo2 && $0.destination == dest }) {
                rows[k].amount = (rows[k].amount < 0 ? -1 : 1) * max(abs(rows[k].amount), amount)
                p.lfo2TempoSync = false
                p.lfo2Rate = slow(p.lfo2Rate)
            } else if !p.lfoEnabled, let k = rows.firstIndex(where: { $0.source == .lfo1 && $0.destination == dest }) {
                rows[k].amount = (rows[k].amount < 0 ? -1 : 1) * max(abs(rows[k].amount), amount)
                p.lfoTempoSync = false
                p.lfoRate = slow(p.lfoRate)
            } else if rows.count < 16 {
                rows.append(mod(.lfo2, dest, amount))
                p.lfo2TempoSync = false
                p.lfo2Rate = slow(p.lfo2Rate)
            }
        }

        // Formant upper presets: the vowel carries the character.
        if formant && upper {
            if let k = rows.firstIndex(where: { $0.destination == .vowel && liveSources.contains($0.source) }) {
                rows[k].amount = (rows[k].amount < 0 ? -1 : 1) * max(abs(rows[k].amount), 0.42)
            } else if rows.count < 16 {
                rows.append(mod(.lfo2, .vowel, 0.42))
            }
            p.reverbMix = max(p.reverbMix, 0.27)
            p.dspReverbEnabled = true
        }

        // Keys: velocity into amp and cutoff.
        if c == .keys {
            p.velocityToCutoff = max(p.velocityToCutoff, upper ? 0.40 : 0.30)
            if !rows.contains(where: { $0.source == .velocity && $0.destination == .amp }) && rows.count < 16 {
                rows.append(mod(.velocity, .amp, 0.22))
            }
        }
        if c == .pluck {
            p.sustain = min(p.sustain, 0.25)
            p.velocityToCutoff = max(p.velocityToCutoff, 0.42)
        }

        p.modMatrix = rows
        // Every preset: ≥1 live modulator ≥ 0.30.
        if strongestMotion(p) < 0.30 {
            let bumpable = p.modMatrix.indices.filter { k in
                let e = p.modMatrix[k]
                return liveSources.contains(e.source) && !pitchDestinations.contains(e.destination)
                    && e.destination != .fm && !isFormantDeadRow(e, p)
                    && !(e.source == .mseg && p.mseg.points.isEmpty) && !(e.source == .mseg2 && p.mseg2.points.isEmpty)
            }
            if let k = bumpable.max(by: { abs(p.modMatrix[$0].amount) < abs(p.modMatrix[$1].amount) }) {
                p.modMatrix[k].amount = (p.modMatrix[k].amount < 0 ? -1 : 1) * 0.30
            } else if p.modMatrix.count < 16 {
                if formant {
                    p.modMatrix.append(mod(.lfo2, .vowel, 0.35))
                } else if p.osc1Waveform == .wavetable {
                    p.modMatrix.append(mod(.lfo2, .wtMorph1, 0.32))
                } else {
                    p.modMatrix.append(mod(.velocity, .cutoff, 0.30))
                }
            }
        }
        if upper && strongestMotion(p) < 0.40 {
            if let k = p.modMatrix.firstIndex(where: {
                ($0.source == .lfo1 || $0.source == .lfo2 || $0.source == .velocity)
                    && ($0.destination == .cutoff || $0.destination == .wtMorph1 || $0.destination == .vowel)
                    && !isFormantDeadRow($0, p)
            }) {
                p.modMatrix[k].amount = (p.modMatrix[k].amount < 0 ? -1 : 1) * max(abs(p.modMatrix[k].amount), 0.40)
            }
        }

        // D — FX.
        let everydayCap: Float = 0.22
        if c == .lead || c == .arp || (c == .pluck && p.delayMix > 0) {
            if p.delayMix < 0.12 {
                if p.delayMix == 0 { p.delayFeedback = max(p.delayFeedback, 0.20) }
                p.delayMix = upper ? 0.18 : 0.14
            }
            if c == .lead && !p.delayTempoSync {
                p.delayTempoSync = true
                p.delaySyncDivision = .eighth
            }
            p.delayMix = min(c == .fx ? 0.30 : everydayCap, p.delayMix)
        }
        if c == .pad || c == .strings || c == .keys {
            p.chorusMix = min(everydayCap, max(p.chorusMix, upper ? 0.20 : 0.15))
        }
        if c == .pad || c == .strings {
            p.reverbMix = min(0.30, max(p.reverbMix, upper ? 0.27 : 0.21))
            p.dspReverbEnabled = true
        }
        if c == .fx && max(p.reverbMix, p.delayMix, p.chorusMix) < 0.30 {
            p.reverbMix = max(p.reverbMix, 0.32)
            p.dspReverbEnabled = true
        }
        if c == .arp {
            p.arpGateLength = min(0.6, max(0.3, p.arpGateLength))
        }
        if p.reverbMix > 0 && (p.fxOrder != FXSlotID.defaultOrder || p.modMatrix.contains { $0.destination == .reverbMix }) {
            p.dspReverbEnabled = true
        }

        // E — voices, width, FM.
        // Unison stays off chord categories (pad/strings): the engine collapses it on the second key.
        if (c == .bass || c == .lead) && i % 2 == 0 && p.unisonVoices < 2 && !p.phaserEnabled {
            p.unisonVoices = 2
            p.unisonDetune = c == .bass ? 6 : 8
            p.unisonSpread = c == .bass ? 0.20 : 0.36
        }
        if (c == .keys || p.name.localizedCaseInsensitiveContains("bell")) && p.fmAmount > 0 {
            p.fmAmount = max(p.fmAmount, 0.15)
        }
        let band = widthBand(c)
        let frac = (Double(i + salt + 1) * 0.618_033_988_75).truncatingRemainder(dividingBy: 1)
        p.stereoEnabled = true
        p.stereoWidth = ((band.lo + (band.hi - band.lo) * Float(frac)) * 100).rounded() / 100
        if c == .bass && p.stereoMonoBassHz == 0 {
            // SYNT_46: staggered 80–150 Hz instead of flat 120.
            p.stereoMonoBassHz = monoBassSteps[(i + salt) % monoBassSteps.count]
        }

        // SYNT_33+ — the name decides the sound. Ordered pass list (order is load-bearing).
        let ctx = PassContext(index: i, salt: salt, upper: upper, acid: acid)
        for pass in passes { pass.apply(&p, ctx) }
        // Final carry caps after every pass, so late stagger passes cannot skip them.
        engineLimits(&p)
    }
}

// MARK: - SYNT_33 identity pass

/// Name keywords pull a preset toward what its name promises (docs/PRESET_TASTE.md,
/// "SYNT_33 identity"). Runs after the SYNT_32 floors; it never goes below them.
extension FactoryAuthoring {
    static let softWords = ["soft", "velvet", "warm", "whisper", "silk", "round", "mellow"]
    static let darkWords = ["dark", "noir", "muted"]
    static let brightWords = ["bright", "crystal", "glass", "air"]
    static let wideWords = ["wide", "super", "cloud", "horizon"]
    static let hardWords = ["hard", "growl", "screamer", "grit", "dirty", "overdrive"]
    static let motionWords = ["drift", "motion", "morph", "wobble"]

    static func has(_ p: SynthPreset, _ words: [String]) -> Bool {
        let n = p.name.lowercased()
        return words.contains { n.contains($0) }
    }

    static func isDirtCategory(_ c: PresetCategory) -> Bool { c == .bass || c == .lead || c == .brass }

    static func identity(_ p: inout SynthPreset, index i: Int, salt: Int, acid: Bool) {
        let c = p.category
        let formant = p.filterType == .formant
        let band = resonanceBand(c)
        let mid = (band.lo + band.hi) / 2
        let width = widthBand(c)
        let frac = Float((Double(i + salt + 1) * 0.618_033_988_75).truncatingRemainder(dividingBy: 1))

        if has(p, softWords) {
            if p.distortionEnabled {
                p.distortionMix = min(p.distortionMix, 0.22)
                p.distortionDrive = min(p.distortionDrive, 0.22)
            }
            if !formant && !acid {
                p.filterResonance = min(p.filterResonance, ((mid - 0.01) * 100).rounded() / 100)
            }
            let wMid = (width.lo + width.hi) / 2
            p.stereoWidth = ((width.lo + (wMid - width.lo) * frac) * 100).rounded() / 100
        }
        if has(p, darkWords) && !formant {
            p.filterCutoff = min(p.filterCutoff, 1400)
        }
        if has(p, brightWords) && !formant && c != .bass {
            p.filterCutoff = max(p.filterCutoff, 2200)
            p.filterResonance = min(band.hi, max(p.filterResonance, ((mid + 0.01) * 100).rounded() / 100))
        }
        if has(p, wideWords) {
            let lo = width.lo + (width.hi - width.lo) * 2 / 3
            p.stereoWidth = ((lo + 0.01 + (width.hi - lo - 0.01) * frac) * 100).rounded() / 100
        }
        if has(p, hardWords) {
            if isDirtCategory(c) {
                p.distortionEnabled = true
                p.distortionMix = min(0.35, max(p.distortionMix, 0.30))
                p.distortionDrive = min(0.28, max(p.distortionDrive, 0.26))
            } else if p.distortionEnabled {
                // SYNT_47: was max(drive, 0.30) — out of the tasty band.
                p.distortionDrive = min(0.28, max(p.distortionDrive, 0.26))
            }
        }
        if has(p, motionWords) && strongestMotion(p) < 0.40 {
            if let k = p.modMatrix.indices.filter({ k in
                let e = p.modMatrix[k]
                return liveSources.contains(e.source) && !pitchDestinations.contains(e.destination)
                    && e.destination != .fm && !isDeadRow(e) && !isFormantDeadRow(e, p)
                    && !(e.source == .mseg && p.mseg.points.isEmpty) && !(e.source == .mseg2 && p.mseg2.points.isEmpty)
            }).max(by: { abs(p.modMatrix[$0].amount) < abs(p.modMatrix[$1].amount) }) {
                p.modMatrix[k].amount = (p.modMatrix[k].amount < 0 ? -1 : 1) * 0.40
            }
        }
    }
}

// MARK: - SYNT_33 category weak spots

extension FactoryAuthoring {
    static func weakSpots(_ p: inout SynthPreset, index i: Int, upper: Bool) {
        switch p.category {
        // Brass unison dropped: chord-safety rule (unison only bass/lead/fx).
        case .arp:
            // Bite on the lower-band arps: light dirt the upper ones get from filter env.
            if !upper && !p.distortionEnabled {
                p.distortionEnabled = true
                p.distortionMix = 0.16
                p.distortionDrive = max(p.distortionDrive, 0.20)
            }
        case .pluck:
            // Dry plucks get a short room so they don't sit in a vacuum.
            if p.delayMix <= 0.05 && p.reverbMix < 0.15 {
                p.reverbMix = 0.16
            }
        default:
            break
        }
    }
}

// MARK: - SYNT_33 contrast

/// SYNT_32 put every preset on one of two floor values per band, so neighbours
/// in a category came out as clones. Stagger res, filter env and dirt by index
/// inside the same sub-band (lower or upper third), never below the floors.
extension FactoryAuthoring {
    static func stagger(_ i: Int, _ salt: Int, _ k: Double) -> Float {
        Float((Double(i + salt + 1) * k).truncatingRemainder(dividingBy: 1))
    }

    static func contrast(_ p: inout SynthPreset, index i: Int, salt: Int, upper: Bool, acid: Bool) {
        let c = p.category
        guard !acid else { return }
        func r2(_ x: Float) -> Float { (x * 100).rounded() / 100 }
        if p.filterType != .formant {
            let band = resonanceBand(c)
            let upperFloor = band.lo + (band.hi - band.lo) * 2 / 3
            let floor = band.lo + (band.hi - band.lo) * 0.35
            let (lo, hi) = upper ? (upperFloor + 0.01, band.hi - 0.02) : (floor, upperFloor - 0.02)
            if p.filterResonance >= lo - 0.001 && p.filterResonance <= hi + 0.04 {
                p.filterResonance = r2(lo + (hi - lo) * stagger(i, salt, 0.414_213_562))
            }
            if p.filterEnvelopeAmount > 0 {
                let envLo = max(p.filterEnvelopeAmount, 0)
                let envHi: Float = upper ? 0.68 : 0.49
                if envHi > envLo {
                    p.filterEnvelopeAmount = r2(envLo + (envHi - envLo) * stagger(i, salt, 0.732_050_808))
                }
            }
        }
        // Space: spread wet amounts across the allowed band instead of two fixed values.
        let w = stagger(i, salt, 0.302_775_638)
        switch c {
        case .pad, .strings:
            p.reverbMix = r2(0.20 + 0.10 * w)
            p.chorusMix = r2(0.14 + 0.08 * stagger(i, salt, 0.561_552_813))
        case .keys:
            p.chorusMix = r2(0.14 + 0.08 * w)
        case .lead, .arp:
            p.delayMix = r2(0.12 + 0.10 * w)
        case .pluck where p.delayMix > 0.05:
            p.delayMix = r2(0.12 + 0.10 * w)
        case .fx where p.reverbMix >= 0.30:
            p.reverbMix = r2(0.30 + 0.05 * w)
        default:
            break
        }
        if isDirtCategory(c) && p.distortionEnabled && p.distortionMix >= 0.18 {
            let (lo, hi): (Float, Float) = p.distortionMix >= 0.29 ? (0.29, 0.35) : (0.18, 0.28)
            p.distortionMix = r2(lo + (hi - lo) * stagger(i, salt, 0.236_067_977))
        }
    }
}

// MARK: - SYNT_35 velocity floors

extension FactoryAuthoring {
    static let velocitySoftWords = ["soft", "velvet", "whisper"]

    /// Soft vs hard must read: adds velocity→cutoff / →amp only where a preset has none.
    /// Runs after `identity`; never lowers an existing amount and adds no dirt.
    static func velocity(_ p: inout SynthPreset, index i: Int, salt: Int) {
        let c = p.category
        let formant = p.filterType == .formant
        func r2(_ x: Float) -> Float { (x * 100).rounded() / 100 }
        let soft = has(p, velocitySoftWords)
        let t = stagger(i, salt, 0.381_966_011) * (soft ? 0.5 : 1)
        func ampRow() -> Float {
            p.modMatrix.filter { $0.source == .velocity && $0.destination == .amp }.map { abs($0.amount) }.max() ?? 0
        }
        func cutRow() -> Float {
            p.modMatrix.filter { $0.source == .velocity && $0.destination == .cutoff }.map { abs($0.amount) }.max() ?? 0
        }
        func addAmp(_ lo: Float, _ hi: Float) {
            guard p.modMatrix.count < 16 else { return }
            p.modMatrix.append(mod(.velocity, .amp, r2(lo + (hi - lo) * t)))
        }
        switch c {
        case .bass, .lead:
            let cut = formant ? 0 : max(p.velocityToCutoff, cutRow())
            guard max(cut, ampRow()) < 0.15 else { return }
            if formant { addAmp(0.20, 0.45) } else { p.velocityToCutoff = r2(0.18 + 0.22 * t) }
        case .keys, .pluck:
            if ampRow() < 0.15 { addAmp(0.25, 0.50) }
            if !formant && max(p.velocityToCutoff, cutRow()) < 0.12 { p.velocityToCutoff = r2(0.12 + 0.18 * t) }
        case .pad, .strings:
            if ampRow() < 0.10 { addAmp(0.15, 0.28) }
        default:
            break
        }
    }
}

// MARK: - SYNT_36 loudness hierarchy

extension FactoryAuthoring {
    /// PRESET_TASTE master bands. SYNT_37 S3: brass / arp 0.40–0.55.
    static func loudnessBand(_ c: PresetCategory) -> (lo: Float, hi: Float)? {
        switch c {
        case .bass: return (0.58, 0.65)
        case .lead: return (0.52, 0.62)
        case .keys, .pluck: return (0.45, 0.55)
        case .pad, .strings: return (0.32, 0.40)
        case .fx: return (0.30, 0.55)
        case .brass, .arp: return (0.40, 0.55)
        }
    }

    static let loudnessSoftWords = ["soft", "velvet", "whisper", "silk", "round"]

    static func isLoudnessSoft(_ p: SynthPreset) -> Bool { has(p, loudnessSoftWords) }

    /// SYNT_36: runs after `velocity`. Nudges masterVolume into the category band (soft names in
    /// the lower half, cap 0.75); on non-FX trims the loudest wet mix by ≤0.05 when the wet sum
    /// exceeds 0.45, never below the SYNT_32 FX floors. Never touches dirt / res / cutoff.
    static func loudness(_ p: inout SynthPreset) {
        guard !["Init", "Default", "Template"].contains(p.name) else { return }
        func r2(_ x: Float) -> Float { (x * 100).rounded() / 100 }
        var m = min(p.masterVolume, 0.75)
        if let band = loudnessBand(p.category) {
            var hi = band.hi
            if isLoudnessSoft(p) { hi = ((band.lo + band.hi) / 2 * 100).rounded(.down) / 100 }
            m = min(hi, max(band.lo, m))
        }
        p.masterVolume = r2(m)

        guard p.category != .fx else { return }
        let over = p.reverbMix + p.delayMix + p.chorusMix - 0.45
        guard over > 1e-4 else { return }
        let c = p.category
        let padLike = c == .pad || c == .strings
        let revFloor: Float = padLike ? 0.20 : 0.12
        let choFloor: Float = (padLike || c == .keys) ? 0.14 : 0.12
        let dlyFloor: Float = 0.12
        let cut = min(0.05, over)
        if p.reverbMix >= p.chorusMix && p.reverbMix >= p.delayMix {
            p.reverbMix = r2(max(revFloor, p.reverbMix - cut))
        } else if p.chorusMix >= p.delayMix {
            p.chorusMix = r2(max(choFloor, p.chorusMix - cut))
        } else {
            p.delayMix = r2(max(dlyFloor, p.delayMix - cut))
        }
    }
}

// MARK: - SYNT_37 category gesture

extension FactoryAuthoring {
    /// SYNT_37: runs after `loudness`. Fills missing category must-haves (docs/PRESET_TASTE.md):
    /// bass mono+sub, lead fast, pad/strings slow and clean, keys short, pluck short.
    /// Only moves a value that misses its rule; never touches unison, master, res or cutoff.
    /// Pizzicato strings keep their plucked gesture.
    static func categoryGesture(_ p: inout SynthPreset) {
        guard !["Init", "Default", "Template"].contains(p.name) else { return }
        func r3(_ x: Float) -> Float { (x * 1000).rounded() / 1000 }
        let soft = has(p, softWords)
        switch p.category {
        case .bass:
            if p.voiceMode == .poly { p.voiceMode = .mono }
            if !has(p, ["slap", "pluck"]) && !(0.02...0.12).contains(p.portamento) {
                p.portamento = min(0.12, max(0.02, p.portamento))
            }
            if p.subOscVolume < 0.08 && p.osc1Octave > -1 && p.osc2Octave > -1 { p.subOscVolume = 0.10 }
        case .lead:
            if p.attack > 0.08 && !(0.02...0.15).contains(p.portamento) {
                p.attack = soft ? 0.08 : 0.05
            }
            if p.attack > 0.25 && p.portamento > 0.20 { p.portamento = 0.15 }
        case .pad, .strings:
            if has(p, ["pizz"]) { return }
            if p.attack < 0.15 { p.attack = 0.15 }
            if p.release < 0.60 { p.release = 0.60 }
            if p.distortionEnabled && p.distortionMix > 0.10 { p.distortionEnabled = false }
        case .keys:
            if p.attack > 0.05 { p.attack = 0.05 }
            p.release = r3(min(0.55, max(0.15, p.release)))
            if p.sustain > 0.75 { p.sustain = 0.75 }
        case .pluck:
            if p.attack > 0.01 { p.attack = 0.01 }
            if p.sustain > 0.25 { p.sustain = 0.25 }
            if p.release > 0.55 { p.release = 0.55 }
        case .brass:
            // SYNT_38: dirt cap (no unison force — chord-safety).
            let cap: Float = has(p, ["soft", "velvet"]) ? 0.22 : 0.30
            if p.distortionEnabled && p.distortionMix > cap { p.distortionMix = cap }
            if !(p.attack <= 0.12 || p.filterEnvelopeAmount >= 0.40) { p.attack = soft ? 0.12 : 0.08 }
        case .arp:
            if p.attack > 0.08 { p.attack = 0.08 }
            if p.sustain > 0.55 { p.sustain = 0.55 }
        case .fx:
            // SYNT_38: pad-like FX (slow attack + long tail) → shorter tail unless the name is a drone/shimmer bed.
            if p.attack >= 0.15 && p.release >= 0.60 && !has(p, ["shimmer", "drone"]) { p.release = 0.55 }
        }
    }
}

// MARK: - SYNT_41 anti-dull / lead vibrato

extension FactoryAuthoring {
    /// SYNT_41: runs after `categoryGesture`. Leads without pitch vibrato get a gentle
    /// free-running sine LFO → pitch (depth 0.10–0.12, ~5 Hz) on a free LFO slot.
    /// Never touches unison, dirt, res, width or master. Soft names stay at 0.10.
    static func antiDull(_ p: inout SynthPreset) {
        guard !["Init", "Default", "Template"].contains(p.name), p.category == .lead else { return }
        let lfoPitch = p.modMatrix.contains { ($0.source == .lfo1 || $0.source == .lfo2)
            && pitchDestinations.contains($0.destination) && abs($0.amount) >= 0.10 }
        if lfoPitch { return }
        if (p.lfoEnabled && p.lfoTarget == .pitch && p.lfoDepth >= 0.10)
            || (p.lfo2Enabled && p.lfo2Target == .pitch && p.lfo2Depth >= 0.10) { return }
        let depth: Float = has(p, softWords) ? 0.10 : 0.12
        let lfo1Used = p.modMatrix.contains { $0.source == .lfo1 }
        let lfo2Used = p.modMatrix.contains { $0.source == .lfo2 }
        if !lfo1Used && (!p.lfoEnabled || p.lfoTarget == .none || p.lfoTarget == .pitch) {
            p.lfoEnabled = true
            p.lfoTarget = .pitch
            p.lfoTempoSync = false
            p.lfoWaveform = .sine
            p.lfoRate = 5.2
            p.lfoDepth = max(depth, p.lfoTarget == .pitch ? min(p.lfoDepth, 0.14) : depth)
        } else if !lfo2Used && (!p.lfo2Enabled || p.lfo2Target == .none || p.lfo2Target == .pitch) {
            p.lfo2Enabled = true
            p.lfo2Target = .pitch
            p.lfo2TempoSync = false
            p.lfo2Waveform = .sine
            p.lfo2Rate = 5.2
            p.lfo2Depth = depth
        }
    }
}

// MARK: - SYNT_43 periodic motion

extension FactoryAuthoring {
    static let periodicSources: Set<ModSource> = [.lfo1, .lfo2, .mseg, .mseg2, .smoothRandom]

    /// LFO/MSEG/smoothRandom ≥0.30 on a non-pitch, live destination (velocity/env/key do not count).
    static func hasPeriodicMotion(_ p: SynthPreset) -> Bool {
        for e in p.modMatrix where periodicSources.contains(e.source) && abs(e.amount) >= 0.30 {
            if isDeadRow(e) || isFormantDeadRow(e, p) || pitchDestinations.contains(e.destination) { continue }
            if (e.source == .mseg && p.mseg.points.isEmpty) || (e.source == .mseg2 && p.mseg2.points.isEmpty) { continue }
            return true
        }
        func direct(_ on: Bool, _ t: LFOTarget, _ d: Float) -> Bool {
            on && t != .none && t != .pitch && d >= 0.30 && !(p.filterType == .formant && t == .filter)
        }
        return direct(p.lfoEnabled, p.lfoTarget, p.lfoDepth) || direct(p.lfo2Enabled, p.lfo2Target, p.lfo2Depth)
    }

    /// SYNT_43: runs after `antiDull`. Misses get a free LFO (LFO2 first, so lead vibrato on LFO1 stays)
    /// moving timbre: formant → vowel, wavetable → WT morph 1, keys alternate cutoff / tremolo, else cutoff.
    /// Pad/strings are already covered by the slow pad motion; never touches unison, dirt, res, width.
    static func periodicMotion(_ p: inout SynthPreset, index i: Int) {
        guard !["Init", "Default", "Template"].contains(p.name) else { return }
        let c = p.category
        guard c != .pad && c != .strings && c != .fx, !hasPeriodicMotion(p) else { return }
        let depth: Float = 0.32
        let formant = p.filterType == .formant
        let wavetable = p.osc1Waveform == .wavetable
        let tremolo = c == .keys && i % 2 == 1 && !formant
        let rate: Float = tremolo ? 3.5 : (c == .brass ? 0.5 : [0.6, 0.9, 1.3, 1.8][i % 4])
        let matrixDest: ModDestination? = formant ? .vowel : (wavetable ? .wtMorph1 : nil)
        let target: LFOTarget = matrixDest != nil ? .none : (tremolo ? .amplitude : .filter)
        let lfo2Free = !p.modMatrix.contains { $0.source == .lfo2 } && (!p.lfo2Enabled || p.lfo2Target == .none)
        let lfo1Free = !p.modMatrix.contains { $0.source == .lfo1 } && (!p.lfoEnabled || p.lfoTarget == .none)
        var source: ModSource?
        if lfo2Free {
            p.lfo2Enabled = true; p.lfo2Target = target; p.lfo2TempoSync = false
            p.lfo2Waveform = .sine; p.lfo2Rate = rate; p.lfo2Depth = depth
            source = .lfo2
        } else if lfo1Free {
            p.lfoEnabled = true; p.lfoTarget = target; p.lfoTempoSync = false
            p.lfoWaveform = .sine; p.lfoRate = rate; p.lfoDepth = depth
            source = .lfo1
        } else if p.modMatrix.count < 16 {
            p.modMatrix.append(mod(.lfo2, matrixDest ?? .cutoff, depth))
            return
        }
        if let d = matrixDest, let s = source, p.modMatrix.count < 16 {
            p.modMatrix.append(mod(s, d, depth))
        }
    }
}

// MARK: - SYNT_44 warm + analog drift pass

extension FactoryAuthoring {
    static let driftRange: ClosedRange<Float> = 0.05...0.20
    static let driftSteps: [Float] = [0.08, 0.10, 0.12, 0.14, 0.16]

    /// SYNT_44 + Studio air/bright balance: runs after `periodicMotion`.
    /// Preserves `.warm >= 50%` on Pad and `>= 40%` on Bass while freeing bright/modern Pads,
    /// Basses, Leads, Keys, Plucks, Strings, Brass, Arp, and FX from the 7 kHz `.warm` blanket
    /// onto crisp `.bright` and silky `.air` contours.
    static func warmDrift(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name) else { return }
        let c = p.category
        if p.analogDrift > driftRange.upperBound { p.analogDrift = driftRange.upperBound }

        let preferWarm = has(p, softWords) || has(p, darkWords) || has(p, ["analog", "tape", "vhs", "vinyl", "lo-fi", "lofi", "cello", "tuba", "viola", "ocean", "whale"])
        let preferAir = has(p, airCharacterWords) || has(p, ["aurora", "interstellar", "celestial", "solar", "tidal", "horizon", "vocal", "soprano", "heaven", "dream", "halo", "plucked"])

        switch c {
        case .pad:
            if !preferWarm && !has(p, ["choir", "throat", "bed", "swell", "brass"]) && (preferAir || (i + salt) % 2 == 1) {
                p.character = preferAir || has(p, ["crystal", "glass", "shimmer", "cathedral", "star", "aurora"]) ? .air : .bright
            } else if p.character == .off {
                p.character = has(p, brightWords) ? .bright : .warm
            }
        case .bass:
            let modernBass = has(p, ["acid", "303", "fm", "sync", "reese", "cyber", "techno", "metallic", "serial", "growl", "grit", "slap", "snap", "pluck"])
            if modernBass && !preferWarm {
                p.character = has(p, ["glass", "serial", "fm", "crystal"]) ? .air : .bright
            } else if p.character == .off && !has(p, hardWords) {
                p.character = (i + salt) % 3 == 0 ? .bright : .warm
            }
        case .lead:
            if preferWarm {
                p.character = .warm
            } else if !has(p, hardWords) {
                p.character = preferAir || has(p, ["lead"]) && has(p, brightWords) ? .air : .bright
            } else if p.character == .off {
                p.character = .bright
            }
        case .keys, .pluck, .strings, .brass, .arp, .fx:
            if preferWarm {
                p.character = .warm
            } else if p.character == .off || (p.character == .warm && !has(p, softWords)) {
                p.character = (preferAir || c == .strings || c == .fx) ? .air : .bright
            }
        }

        guard c == .pad || c == .bass || c == .lead else { return }
        if !driftRange.contains(p.analogDrift) && p.filterType != .formant {
            p.analogDrift = driftSteps[(i + salt) % driftSteps.count]
        }
    }
}

extension FactoryAuthoring {
    /// SYNT_45 filter-body cutoff bands (Hz) per category.
    static func cutoffBand(_ c: PresetCategory) -> ClosedRange<Float>? {
        switch c {
        case .bass: return 400...1400
        case .lead: return 800...3200
        case .pad, .strings: return 1000...5000
        case .keys: return 900...4000
        case .pluck: return 800...3500
        default: return nil
        }
    }

    /// Curated comb (resonator) slots: metallic / flanged / cathedral / acoustic plucked names. FX, Keys, Pad, Pluck.
    static let combNames: Set<String> = [
        "Jet Flanger", "Gamelan Gong", "Alien Transmission",
        "Tubular Cathedral", "Ice Temple Bell",
        "Phase Cathedral", "Pulse Sweep Pad",
        "Flange Harp", "Steel Spark",
    ]

    /// SYNT_45 + Open Clarity Lift: lifts dark/muffled non-exempt cutoffs into the vibrant upper
    /// region of each category band (respecting dark/sub/comb/formant/bandPass identities)
    /// before enforcing the SYNT_45 category bands and comb slots.
    static func filterBody(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name) else { return }
        let frac = Float((Double(i + salt + 1) * 0.618_033_988_75).truncatingRemainder(dividingBy: 1))
        let exempt = p.filterType == .formant || has(p, darkWords) || has(p, brightWords)
        let keepLowOrFixed = p.filterType == .formant || p.filterType == .comb || combNames.contains(p.name)
            || p.filterType == .bandPass || has(p, darkWords)
            || has(p, ["808", "sub", "tuba", "oceanwhale", "dystopia"])

        if !keepLowOrFixed {
            switch p.category {
            case .lead:
                if has(p, brightWords + ["hyper", "screamer", "supersaw", "soprano", "whistle", "cyber", "fifth"]) && p.filterCutoff < 3350 {
                    p.filterCutoff = (3350 + 1100 * frac).rounded()
                } else if p.filterCutoff < 2450 {
                    p.filterCutoff = (2450 + 700 * frac).rounded()
                }
            case .pad:
                if p.filterCutoff < 2350 {
                    p.filterCutoff = (2350 + 1650 * frac).rounded()
                }
            case .strings:
                if has(p, ["cello"]) {
                    if p.filterCutoff < 1400 { p.filterCutoff = (1400 + 350 * frac).rounded() }
                } else if p.filterCutoff < 2450 {
                    p.filterCutoff = (2450 + 1750 * frac).rounded()
                }
            case .keys:
                if has(p, ["lo-fi", "lofi", "warm", "mellow", "velvet"]) {
                    if p.filterCutoff < 2100 { p.filterCutoff = (2100 + 480 * frac).rounded() }
                } else if has(p, brightWords + ["bell", "harpsi", "toy", "music box"]) && p.filterCutoff < 3800 {
                    p.filterCutoff = (3800 + 950 * frac).rounded()
                } else if p.filterCutoff < 2750 {
                    p.filterCutoff = (2750 + 1150 * frac).rounded()
                }
            case .pluck:
                if has(p, brightWords) && p.filterCutoff < 3600 {
                    p.filterCutoff = (3600 + 850 * frac).rounded()
                } else if p.filterCutoff < 2550 {
                    p.filterCutoff = (2550 + 900 * frac).rounded()
                }
            case .brass:
                if has(p, ["soft", "warm"]) {
                    if p.filterCutoff < 1650 { p.filterCutoff = (1650 + 380 * frac).rounded() }
                } else if p.filterCutoff < 2150 {
                    p.filterCutoff = (2150 + 850 * frac).rounded()
                }
            case .arp:
                if has(p, ["bass"]) {
                    if p.filterCutoff < 1200 { p.filterCutoff = (1200 + 350 * frac).rounded() }
                } else if p.filterCutoff < 2750 {
                    p.filterCutoff = (2750 + 1150 * frac).rounded()
                }
            case .bass:
                if !has(p, ["acid", "303"]) && p.filterCutoff < 820 {
                    p.filterCutoff = (820 + 500 * frac).rounded()
                }
            case .fx:
                if p.filterCutoff < 2400 {
                    p.filterCutoff = (2400 + 1400 * frac).rounded()
                }
            }
        }

        if !exempt, let b = cutoffBand(p.category), !b.contains(p.filterCutoff) {
            let span = b.upperBound - b.lowerBound
            let off = (span * 0.04 + span * 0.08 * frac).rounded()
            p.filterCutoff = p.filterCutoff < b.lowerBound ? b.lowerBound + off : b.upperBound - off
        }
        if combNames.contains(p.name) && p.filterType != .formant {
            p.filterType = .comb
        }
    }
}

extension FactoryAuthoring {
    /// SYNT_46 bass mono-below Hz stagger (all inside 80–150).
    static let monoBassSteps: [Float] = [90, 105, 120, 135, 145]

    /// SYNT_46: runs after `filterBody`. Values only — existing helper orders only.
    /// Pad/Strings/Keys/Pluck had zero non-default fxOrder; every 9th slot (index 4, 13, 22)
    /// on the default order gets a category helper (Pluck: every 5th — index 4, 9, 14). Bass/Lead/FX stay as authored.
    static func fxOrderFill(_ p: inout SynthPreset, index i: Int) {
        guard !["Init", "Default", "Template"].contains(p.name),
              p.fxOrder == FXSlotID.defaultOrder,
              i % (p.category == .pluck ? 5 : 9) == 4 else { return }
        switch p.category {
        case .pad, .strings: p.fxOrder = orderVerbEarly
        case .keys: p.fxOrder = (i / 9) % 2 == 0 ? orderVerbEarly : orderDelayFirst
        case .pluck: p.fxOrder = orderDelayFirst
        default: break
        }
    }
}

extension FactoryAuthoring {
    /// SYNT_46: Bass flat-120 (authored or zero-filled) and out-of-band mono-below Hz move to a
    /// salted 80–150 step so the bank spreads over ≥3 10 Hz buckets. Non-bass untouched.
    static func monoBassStagger(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard p.category == .bass, !["Init", "Default", "Template"].contains(p.name) else { return }
        if p.stereoMonoBassHz == 120 || !(80...150).contains(p.stereoMonoBassHz) {
            p.stereoMonoBassHz = monoBassSteps[(i + salt) % monoBassSteps.count]
        }
    }
}

extension FactoryAuthoring {
    /// SYNT_47: runs after `monoBassStagger`. Values only. Dirt-on (enabled && mix ≥ 0.12) drive
    /// lands in the tasty band [0.10, 0.28]; Soft-named ≤ 0.22; Hard-named dirt cats [0.22, 0.28];
    /// pads/strings [0.10, 0.18]. Misses get a salted 0.02-step stagger inside their band.
    static func dirtDrive(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name),
              p.distortionEnabled, p.distortionMix >= 0.12 else { return }
        var lo: Float = 0.10, hi: Float = 0.28
        if p.category == .pad || p.category == .strings { hi = 0.18 }
        if has(p, softWords) { hi = min(hi, 0.22) }
        else if has(p, hardWords) && isDirtCategory(p.category) { lo = 0.22 }
        guard !(lo...hi).contains(p.distortionDrive) else { return }
        let steps = Int(((hi - lo) / 0.02).rounded())
        let k = steps > 0 ? (i + salt) % (min(steps, 3) + 1) : 0
        p.distortionDrive = p.distortionDrive < lo ? lo + Float(k) * 0.02 : hi - Float(k) * 0.02
    }
}

extension FactoryAuthoring {
    static let midSideSteps: [Float] = [0.14, 0.18, 0.22, 0.26, 0.30, 0.34, 0.38]
    static let haasSteps: [Float] = [2.5, 3.0, 3.5, 4.5, 5.0, 5.5, 6.0]

    /// SYNT_48: runs after `dirtDrive`. Values only. Bass |ms| ≤ 0.05, no Haas added.
    /// Pad/Keys/Strings: every other preset MidSide-on in [0.14, 0.38] (Wide upper half, Soft ≤ 0.26).
    /// Lead: every third MidSide-on in [0.12, 0.30]. Pad+Strings Haas-on moves off the 4.0 ms
    /// monoculture into salted 0.5 ms steps inside [2.0, 8.0]; Soft Haas ≤ 5.0.
    static func haasMidSide(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name) else { return }
        let c = p.category
        let soft = has(p, softWords)
        if c == .bass {
            p.stereoMidSide = max(-0.05, min(0.05, p.stereoMidSide))
            return
        }
        let chord = c == .pad || c == .keys || c == .strings
        if abs(p.stereoMidSide) < 0.12 {
            if chord && i % 2 == 0 {
                var steps = midSideSteps
                if soft { steps = steps.filter { $0 <= 0.26 } } else if has(p, wideWords) { steps = steps.filter { $0 >= 0.30 } }
                p.stereoMidSide = steps[(i / 2 + salt) % steps.count]
                p.stereoEnabled = true
            } else if c == .lead && i % 3 == 0 {
                let steps: [Float] = [0.12, 0.18, 0.24, 0.30]
                p.stereoMidSide = steps[(i / 3 + salt) % steps.count]
                p.stereoEnabled = true
            }
        }
        if soft { p.stereoMidSide = max(-0.28, min(0.28, p.stereoMidSide)) }
        if (c == .pad || c == .strings) && p.stereoHaasMs >= 1.5 {
            var steps = haasSteps
            if soft { steps = steps.filter { $0 <= 5.0 } }
            if abs(p.stereoHaasMs - 4.0) <= 0.25 && i % 3 != 0 || !(2.0...8.0).contains(p.stereoHaasMs) {
                p.stereoHaasMs = steps[(i + salt) % steps.count]
            }
            if soft { p.stereoHaasMs = min(p.stereoHaasMs, 5.0) }
            p.stereoEnabled = true
        }
    }
}

extension FactoryAuthoring {
    /// SYNT_49: runs after `haasMidSide`. Values only. SYNT_47 left a 0.22 monoculture; dirt-on
    /// drives in 0.22±0.01 restagger to salted 0.02 steps inside their identity band
    /// (Soft [0.12, 0.22], Hard dirt cats [0.22, 0.28], pad/strings [0.12, 0.18], else [0.14, 0.28]).
    /// Already-diverse drives are left alone; dirt is never enabled here.
    static func dirtDriveSpread(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name),
              p.distortionEnabled, p.distortionMix >= 0.12,
              abs(p.distortionDrive - 0.22) <= 0.011 else { return }
        let steps: [Float]
        if p.category == .pad || p.category == .strings { steps = [0.12, 0.14, 0.16, 0.18] }
        else if has(p, softWords) { steps = [0.12, 0.14, 0.16, 0.18, 0.20, 0.22] }
        else if has(p, hardWords) && isDirtCategory(p.category) { steps = [0.22, 0.24, 0.26, 0.28] }
        else { steps = [0.14, 0.16, 0.18, 0.20, 0.22, 0.24, 0.26, 0.28] }
        p.distortionDrive = steps[(i * 5 + salt) % steps.count]
    }
}

extension FactoryAuthoring {
    /// SYNT_50: runs after `dirtDriveSpread`. Values only. Character A left Lead/Pluck/Keys at the
    /// `i % 5 < 2` upper share (~40%); slot `i % 5 == 2` now also lifts into a salted 0.05-step
    /// stagger inside [0.50, 0.65]. Soft-named upper envs settle in [0.50, 0.58]; Acid stays ≥0.55.
    /// Formant, negative (closing) envs and Init/Default/Template are untouched.
    static func filterEnvCategory(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name),
              p.filterType != .formant, p.filterEnvelopeAmount >= 0 else { return }
        let soft = has(p, softWords)
        let acid = p.name.localizedCaseInsensitiveContains("acid")
        let liftCats: [PresetCategory] = [.lead, .pluck, .keys]
        if liftCats.contains(p.category) && i % 5 == 2 && p.filterEnvelopeAmount < 0.50 {
            let steps: [Float] = soft ? [0.58, 0.54, 0.50] : [0.50, 0.55, 0.60, 0.65]
            p.filterEnvelopeAmount = steps[(i / 5 + salt) % steps.count]
        }
        if soft && !acid && p.filterEnvelopeAmount > 0.58 {
            let steps: [Float] = [0.52, 0.55, 0.58]
            p.filterEnvelopeAmount = steps[(i + salt) % steps.count]
        }
    }
}

extension FactoryAuthoring {
    /// SYNT_51: runs last (after `filterEnvCategory` and the engine carry limits). Values only.
    /// Any non-Init preset that carries `reverbMix > 0` routes it through the DSP reverb, so the
    /// tail is not lost in fxOrder / matrix paths. Flag only — `reverbMix` is never raised.
    static func dspReverbEnable(_ p: inout SynthPreset) {
        guard !["Init", "Default", "Template"].contains(p.name), p.reverbMix > 0 else { return }
        p.dspReverbEnabled = true
    }
}

extension FactoryAuthoring {
    /// SYNT_52: runs after `dspReverbEnable`. Values only. Pluck presets that already carry
    /// `delayMix >= 0.12` tempo-sync the delay (Character D, like Lead). Flag only — `delayMix` is never raised.
    static func pluckDelayTempoSync(_ p: inout SynthPreset) {
        guard !["Init", "Default", "Template"].contains(p.name), p.category == .pluck, p.delayMix >= 0.12 else { return }
        p.delayTempoSync = true
    }
}

extension FactoryAuthoring {
    /// SYNT_53: runs after `pluckDelayTempoSync`. Values only. Arp presets that already carry
    /// `delayMix >= 0.12` tempo-sync the delay (Character D, like Lead/Pluck). Flag only — `delayMix` is never raised.
    static func arpDelayTempoSync(_ p: inout SynthPreset) {
        guard !["Init", "Default", "Template"].contains(p.name), p.category == .arp, p.delayMix >= 0.12 else { return }
        p.delayTempoSync = true
    }
}

extension FactoryAuthoring {
    /// SYNT_54: runs after `arpDelayTempoSync`. Values only — touches `filterResonance` alone.
    /// Lead / Strings non-Soft, non-formant presets sitting just under the category upper third
    /// (within 0.05) are lifted into it with an index stagger (Lead 0.54–0.66, Strings 0.34–0.43),
    /// so the upper-third share reaches ≥45% without lifting Soft identity or raising ceilings.
    static func resonanceUpperLift(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name), p.filterType != .formant,
              !has(p, softWords) else { return }
        let (threshold, lo, hi): (Float, Float, Float)
        switch p.category {
        case .lead: (threshold, lo, hi) = (0.53, 0.54, 0.66)
        case .strings: (threshold, lo, hi) = (0.33, 0.34, 0.43)
        default: return
        }
        guard p.filterResonance < threshold, p.filterResonance >= threshold - 0.05 - 0.001 else { return }
        let cents = Int((p.filterResonance * 100).rounded())
        let v = lo + (hi - lo) * stagger(i + cents, salt, 0.381_966_011)
        p.filterResonance = (v * 100).rounded() / 100
    }
}

extension FactoryAuthoring {
    /// SYNT_55: runs after `resonanceUpperLift`. Values only — rewrites only the rate of the modulator
    /// that already carries Pad slow motion (same order as the Character `slowPadMotion` check), onto a
    /// deterministic ladder in 0.08…0.28 so no 0.01 bucket owns the category. Depth/targets/matrix untouched.
    static let padLfoRateLadder: [Float] = [0.08, 0.10, 0.12, 0.14, 0.16, 0.18, 0.20, 0.24, 0.28]
    static func padLfoRateStagger(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name), p.category == .pad else { return }
        func slow(_ r: Float) -> Bool { (0.05...0.30).contains(r) }
        let n = padLfoRateLadder.count
        let v = padLfoRateLadder[min(n - 1, Int(stagger(i, salt, 0.618_033_988) * Float(n)))]
        if p.lfoEnabled && p.lfoTarget == .filter && p.filterType != .formant && p.lfoDepth >= 0.30 && slow(p.lfoRate) {
            p.lfoRate = v; return
        }
        if p.lfo2Enabled && p.lfo2Target == .filter && p.filterType != .formant && p.lfo2Depth >= 0.30 && slow(p.lfo2Rate) {
            p.lfo2Rate = v; return
        }
        let dests: Set<ModDestination> = p.filterType == .formant ? [.vowel] : [.cutoff, .wtMorph1, .wtMorph2, .vowel]
        for e in p.modMatrix where dests.contains(e.destination) && abs(e.amount) >= 0.30 {
            switch e.source {
            case .lfo1 where !p.lfoTempoSync && slow(p.lfoRate): p.lfoRate = v; return
            case .lfo2 where !p.lfo2TempoSync && slow(p.lfo2Rate): p.lfo2Rate = v; return
            case .mseg where !p.mseg.points.isEmpty && slow(p.mseg.rateHz): p.mseg.rateHz = v; return
            case .mseg2 where !p.mseg2.points.isEmpty && slow(p.mseg2.rateHz): p.mseg2.rateHz = v; return
            default: continue
            }
        }
    }
}

extension FactoryAuthoring {
    /// SYNT_56: runs after `padLfoRateStagger`. Values only — same carrier walk as Pad, Strings only;
    /// rewrites only the rate of the slow-motion carrier onto a ladder in 0.07…0.27. Pad untouched.
    static let stringsLfoRateLadder: [Float] = [0.07, 0.09, 0.11, 0.13, 0.17, 0.19, 0.22, 0.27]
    static func stringsLfoRateStagger(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name), p.category == .strings else { return }
        func slow(_ r: Float) -> Bool { (0.05...0.30).contains(r) }
        let n = stringsLfoRateLadder.count
        let v = stringsLfoRateLadder[min(n - 1, Int(stagger(i, salt, 0.414_213_562) * Float(n)))]
        if p.lfoEnabled && p.lfoTarget == .filter && p.filterType != .formant && p.lfoDepth >= 0.30 && slow(p.lfoRate) {
            p.lfoRate = v; return
        }
        if p.lfo2Enabled && p.lfo2Target == .filter && p.filterType != .formant && p.lfo2Depth >= 0.30 && slow(p.lfo2Rate) {
            p.lfo2Rate = v; return
        }
        let dests: Set<ModDestination> = p.filterType == .formant ? [.vowel] : [.cutoff, .wtMorph1, .wtMorph2, .vowel]
        for e in p.modMatrix where dests.contains(e.destination) && abs(e.amount) >= 0.30 {
            switch e.source {
            case .lfo1 where !p.lfoTempoSync && slow(p.lfoRate): p.lfoRate = v; return
            case .lfo2 where !p.lfo2TempoSync && slow(p.lfo2Rate): p.lfo2Rate = v; return
            case .mseg where !p.mseg.points.isEmpty && slow(p.mseg.rateHz): p.mseg.rateHz = v; return
            case .mseg2 where !p.mseg2.points.isEmpty && slow(p.mseg2.rateHz): p.mseg2.rateHz = v; return
            default: continue
            }
        }
    }
}

extension FactoryAuthoring {
    /// SYNT_57: runs after `stringsLfoRateStagger`. Values only — Keys/Pluck `masterVolume` only,
    /// staggered inside the loudness band 0.45…0.55 (Soft names ≤ 0.50). Other categories untouched.
    static let keysPluckMasterLadder: [Float] = [0.45, 0.46, 0.47, 0.48, 0.49, 0.50, 0.51, 0.52, 0.53]
    static let keysPluckMasterSoftLadder: [Float] = [0.45, 0.46, 0.47, 0.48, 0.49, 0.50]
    static func keysPluckMasterStagger(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name), p.category == .keys || p.category == .pluck else { return }
        let ladder = isLoudnessSoft(p) ? keysPluckMasterSoftLadder : keysPluckMasterLadder
        let n = ladder.count
        p.masterVolume = ladder[min(n - 1, Int(stagger(i, salt, 0.732_050_808) * Float(n)))]
    }
}

extension FactoryAuthoring {
    /// SYNT_58: runs after `keysPluckMasterStagger`. Values only — Bass/Lead `masterVolume` only,
    /// staggered inside loudness bands (Bass 0.58…0.65, Soft ≤ 0.61; Lead 0.52…0.62, Soft ≤ 0.57).
    static let bassMasterLadder: [Float] = [0.58, 0.59, 0.60, 0.61, 0.62, 0.63, 0.64, 0.65]
    static let bassMasterSoftLadder: [Float] = [0.58, 0.59, 0.60, 0.61]
    static let leadMasterLadder: [Float] = [0.52, 0.53, 0.54, 0.55, 0.56, 0.57, 0.58, 0.59, 0.60, 0.61, 0.62]
    static let leadMasterSoftLadder: [Float] = [0.52, 0.53, 0.54, 0.55, 0.56, 0.57]
    static func bassLeadMasterStagger(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name), p.category == .bass || p.category == .lead else { return }
        let soft = isLoudnessSoft(p)
        let ladder = p.category == .bass ? (soft ? bassMasterSoftLadder : bassMasterLadder)
                                         : (soft ? leadMasterSoftLadder : leadMasterLadder)
        let n = ladder.count
        p.masterVolume = ladder[min(n - 1, Int(stagger(i, salt, 0.414_213_562) * Float(n)))]
    }
}

extension FactoryAuthoring {
    /// SYNT_59: runs after `bassLeadMasterStagger`. Values only — Keys/Pluck periodic motion
    /// depths sitting at ~0.32 (direct LFO depth on a live non-pitch target, or periodic matrix rows)
    /// are moved onto a 0.30…0.42 ladder. Rate/target/source/destination never change; sign kept.
    static let motionDepthLadder: [Float] = [0.30, 0.32, 0.34, 0.36, 0.38, 0.40, 0.42]
    static func keysPluckMotionDepthStagger(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name), p.category == .keys || p.category == .pluck else { return }
        let n = motionDepthLadder.count
        let d = motionDepthLadder[min(n - 1, Int(stagger(i, salt, 0.236_067_977) * Float(n)))]
        func near(_ x: Float) -> Bool { abs(abs(x) - 0.32) < 0.005 }
        func live(_ t: LFOTarget) -> Bool { t != .none && t != .pitch && !(p.filterType == .formant && t == .filter) }
        if p.lfoEnabled && live(p.lfoTarget) && near(p.lfoDepth) { p.lfoDepth = d }
        if p.lfo2Enabled && live(p.lfo2Target) && near(p.lfo2Depth) { p.lfo2Depth = d }
        for k in p.modMatrix.indices {
            let e = p.modMatrix[k]
            guard periodicSources.contains(e.source), !pitchDestinations.contains(e.destination), near(e.amount) else { continue }
            p.modMatrix[k].amount = e.amount < 0 ? -d : d
        }
    }
}

extension FactoryAuthoring {
    /// SYNT_60: runs after `keysPluckMotionDepthStagger`. Values only — Bass/Lead periodic motion
    /// depths at ~0.32 move onto the 0.30…0.42 ladder. Rate/target/source/destination unchanged; sign kept.
    static func bassLeadMotionDepthStagger(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name), p.category == .bass || p.category == .lead else { return }
        let n = motionDepthLadder.count
        let d = motionDepthLadder[min(n - 1, Int(stagger(i, salt, 0.732_050_808) * Float(n)))]
        func near(_ x: Float) -> Bool { abs(abs(x) - 0.32) < 0.005 }
        func live(_ t: LFOTarget) -> Bool { t != .none && t != .pitch && !(p.filterType == .formant && t == .filter) }
        if p.lfoEnabled && live(p.lfoTarget) && near(p.lfoDepth) { p.lfoDepth = d }
        if p.lfo2Enabled && live(p.lfo2Target) && near(p.lfo2Depth) { p.lfo2Depth = d }
        for k in p.modMatrix.indices {
            let e = p.modMatrix[k]
            guard periodicSources.contains(e.source), !pitchDestinations.contains(e.destination), near(e.amount) else { continue }
            p.modMatrix[k].amount = e.amount < 0 ? -d : d
        }
    }
}

// MARK: - SYNT_66 factory dynamics

extension FactoryAuthoring {
    /// SYNT_66: runs last. Values only — decibel velocity, drive / cutoff / attack.
    /// Init is not in these banks. FX stays on the legacy curve so its goldens can stay put.
    ///
    /// `envelopeTimeScale` is `exp2(−velToAttack · (velocity − 0.5) · 4)`.
    /// Positive shortens a harder hit. The plan's "Vel → Attack −0.2" is that intent.
    static func dynamics(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name), p.category != .fx else { return }
        func r2(_ x: Float) -> Float { (x * 100).rounded() / 100 }
        func r3(_ x: Float) -> Float { (x * 1000).rounded() / 1000 }
        func spread(_ lo: Float, _ hi: Float, _ k: Double) -> Float {
            r2(lo + (hi - lo) * stagger(i, salt, k))
        }
        func rowAmount(_ source: ModSource, _ destination: ModDestination) -> Float {
            p.modMatrix.filter { $0.source == source && $0.destination == destination }.map { abs($0.amount) }.max() ?? 0
        }
        func ensureRow(_ source: ModSource, _ destination: ModDestination, _ lo: Float, _ hi: Float, _ k: Double) {
            let want = max(0.15, spread(lo, hi, k))
            if let idx = p.modMatrix.firstIndex(where: { $0.source == source && $0.destination == destination }) {
                if abs(p.modMatrix[idx].amount) < 0.15 { p.modMatrix[idx].amount = want }
                return
            }
            guard p.modMatrix.count < 16 else { return }
            p.modMatrix.append(mod(source, destination, want))
        }
        /// MIDI 1 is 1/127, so a labelled 12 dB range measures about 11.9 dB. Pads start at 13.
        func decibel(_ lo: Float, _ hi: Float, _ k: Double) {
            p.velocityCurve = .decibel
            p.velocityCurveShape = 0
            p.velocityRangeDb = spread(lo, hi, k)
            if p.velocityToVolume < 1 { p.velocityToVolume = 1 }
        }
        /// Overwrite a row. `ensureRow` leaves anything already ≥ 0.15, which is too small here.
        func putRow(_ source: ModSource, _ destination: ModDestination, _ amount: Float) {
            let rounded = r2(amount)
            let signed: Float = abs(rounded) < 0.15 ? (rounded < 0 ? -0.15 : 0.15) : max(-0.85, min(0.85, rounded))
            if let idx = p.modMatrix.firstIndex(where: { $0.source == source && $0.destination == destination }) {
                p.modMatrix[idx].amount = signed
                return
            }
            guard p.modMatrix.count < 16 else { return }
            p.modMatrix.append(mod(source, destination, signed))
        }
        func raiseRow(_ source: ModSource, _ destination: ModDestination, _ want: Float) {
            if let idx = p.modMatrix.firstIndex(where: { $0.source == source && $0.destination == destination }) {
                if abs(p.modMatrix[idx].amount) < want { p.modMatrix[idx].amount = want }
                return
            }
            guard p.modMatrix.count < 16 else { return }
            p.modMatrix.append(mod(source, destination, want))
        }
        /// Velocity 1 lands near vowel index 1.2. Index 2 collapsed the centroid
        /// (Vowel Ah, 1730 Hz → 655 Hz). The noise row is what the probe hears as brightness.
        func aimVowelAtBrightBand() {
            // Index ~0.85 and the clamp at 0 both dip formant gain (Air Choir).
            // A slot that starts that low is moved to 1.0 so a +0.15 row stays in 1.0…1.6.
            if p.filterVowel < 0.35 {
                p.filterVowel = 1.00
                putRow(.velocity, .vowel, 0.15)
                return
            }
            if p.filterVowel < 0.50 {
                putRow(.velocity, .vowel, max(0.15, (1.20 - p.filterVowel) / 4))
                return
            }
            if p.filterVowel < 0.75 {
                putRow(.velocity, .vowel, -0.15)
                return
            }
            var amount = (1.20 - p.filterVowel) / 4
            if abs(amount) < 0.15 { amount = amount < 0 ? -0.15 : 0.15 }
            putRow(.velocity, .vowel, amount)
        }
        /// A higher partial, or a saw / square / wavetable, can lift the centroid. A same-octave triangle cannot.
        func brighterSecondOsc() -> Bool {
            guard p.osc2Enabled else { return false }
            if p.osc2Octave > p.osc1Octave { return true }
            switch p.osc2Waveform {
            case .sawtooth, .square, .wavetable: return true
            default: return false
            }
        }
        func ensureBright(lo: Float, hi: Float, k: Double) {
            if p.filterType == .formant {
                // A formant (and a parallel lowpass under it) swallows cutoff and vowel.
                // Noise is pre-filter and flat, so a harder hit reads as a higher centroid.
                aimVowelAtBrightBand()
                // Above ~0.36 the formant clamps and vel 127 drops about 1 dB (Air Choir).
                raiseRow(.velocity, .noiseLevel, spread(0.22, 0.34, k + 0.17))
                if p.filter2Routing != .off && p.filter2Balance > 0.15 {
                    p.filter2Balance = 0.15
                }
                return
            }
            if p.filterType == .comb {
                // Raising comb frequency dropped VelBright. A harder hit tunes the comb down
                // about one octave, and a little noise gives the centroid something to rise on.
                // Deeper than this inverted Flange Harp.
                putRow(.velocity, .cutoff, -spread(0.24, 0.36, k))
                raiseRow(.velocity, .noiseLevel, spread(0.16, 0.22, k + 0.17))
                if p.fmAmount >= 0.05 {
                    raiseRow(.velocity, .fm, spread(0.45, 0.65, k + 0.41))
                }
                if brighterSecondOsc() {
                    raiseRow(.velocity, .osc2Level, spread(0.40, 0.60, k + 0.31))
                }
                return
            }
            if max(p.velocityToCutoff, rowAmount(.velocity, .cutoff)) < lo {
                p.velocityToCutoff = spread(lo, hi, k)
            } else if p.velocityToCutoff > hi && !has(p, ["acid", "303"]) {
                p.velocityToCutoff = spread(lo, hi, k)
            }
            if p.filterEnvelopeAmount >= 0.25 && p.velocityToEnvAmount < 0.32 {
                p.velocityToEnvAmount = spread(0.32, 0.52, k + 0.13)
            }
            if p.filterKeyTracking == 0 && p.filterType != .comb && p.filter2Type != .comb && !p.osc2FixedFrequency {
                switch p.category {
                case .lead, .keys, .pluck, .arp: p.filterKeyTracking = spread(0.45, 0.65, 0.381_966_011)
                case .strings, .brass: p.filterKeyTracking = spread(0.38, 0.55, 0.381_966_011)
                case .pad: p.filterKeyTracking = spread(0.28, 0.45, 0.381_966_011)
                case .bass: p.filterKeyTracking = spread(0.18, 0.32, 0.381_966_011)
                case .fx: break
                }
            }
            let thin: Bool
            switch p.osc1Waveform {
            case .sine, .triangle: thin = true
            default: thin = p.fmAmount >= 0.05
            }
            guard thin else { return }
            // A sine into an open lowpass does not move centroid. FM has to.
            raiseRow(.velocity, .fm, spread(0.55, 0.75, k + 0.17))
            if p.osc2Enabled && p.osc2Octave >= p.osc1Octave {
                raiseRow(.velocity, .osc2Level, spread(0.40, 0.60, k + 0.31))
            }
        }

        switch p.category {
        case .keys, .pluck, .bass, .lead:
            decibel(24, 36, 0.414_213_562)
            p.velToAttack = 0.20
            p.filterDecayCurve = -0.35
            p.filterReleaseCurve = -0.25
            ensureRow(.velocity, .drive, 0.15, 0.35, 0.236_067_977)
            ensureBright(lo: 0.32, hi: 0.44, k: 0.381_966_011)
            switch p.category {
            case .pluck:
                p.envelopeModel = .digital
                p.shortAttackEnabled = p.attack <= 0.010
                p.envKeyTrack = spread(0.20, 0.40, 0.561_552_813)
                p.velToDecay = -spread(0.08, 0.16, 0.302_775_638)
                p.releaseVelToRelease = spread(0.20, 0.35, 0.618_033_989)
                if p.filterEnvHold < 0.004 {
                    p.filterEnvHold = r3(0.004 + 0.004 * stagger(i, salt, 0.414_213_562))
                }
            case .keys:
                let digitalKeys = p.fmAmount > 0 || p.osc1Waveform == .wavetable || has(p, ["digital", "bell", "harpsi", "toy", "clav"])
                p.envelopeModel = digitalKeys ? .digital : .analog
                p.shortAttackEnabled = p.attack <= 0.010
                p.envKeyTrack = spread(0.15, 0.30, 0.561_552_813)
                p.velToDecay = -spread(0.08, 0.16, 0.302_775_638)
                p.releaseVelToRelease = spread(0.20, 0.35, 0.618_033_989)
            case .bass:
                p.envelopeModel = p.osc1Waveform == .wavetable ? .digital : .analog
                p.shortAttackEnabled = p.attack <= 0.008
                p.envKeyTrack = spread(0.10, 0.22, 0.561_552_813)
                p.velToDecay = -spread(0.08, 0.16, 0.302_775_638)
                p.releaseVelToRelease = spread(0.15, 0.25, 0.618_033_989)
                if has(p, ["808", "sub", "slap", "snap"]) && p.filterEnvHold < 0.008 {
                    p.filterEnvHold = r3(0.008 + 0.008 * stagger(i, salt, 0.707_106_781))
                }
            case .lead:
                p.envelopeModel = p.osc1Waveform == .wavetable ? .digital : .analog
                p.shortAttackEnabled = p.attack <= 0.008
                p.envKeyTrack = spread(0.10, 0.20, 0.561_552_813)
                p.velToDecay = -spread(0.08, 0.16, 0.302_775_638)
                p.releaseVelToRelease = spread(0.15, 0.28, 0.618_033_989)
            default:
                break
            }
        case .pad, .strings:
            decibel(13, 18, 0.732_050_808)
            p.velToAttack = 0.15
            p.respondToExpressionCC = true
            p.envelopeModel = (p.osc1Waveform == .wavetable || p.transientEnabled) ? .digital : .analog
            p.filterAttackCurve = 0.25
            p.filterReleaseCurve = -0.20
            p.envKeyTrack = spread(0.08, 0.16, 0.561_552_813)
            p.releaseVelToRelease = spread(0.18, 0.30, 0.618_033_989)
            if p.attack >= 0.15 && p.filterEnvDelay < 0.012 && p.filterEnvelopeAmount > 0.15 {
                p.filterEnvDelay = r3(0.012 + 0.018 * stagger(i, salt, 0.414_213_562))
            }
            ensureBright(lo: 0.30, hi: 0.40, k: 0.302_775_638)
        case .brass:
            decibel(24, 36, 0.618_033_989)
            p.velToAttack = spread(0.24, 0.34, 0.381_966_011)
            p.envelopeModel = .analog
            p.filterAttackCurve = 0.25
            p.filterDecayCurve = -0.25
            p.filterReleaseCurve = -0.20
            p.envKeyTrack = spread(0.12, 0.22, 0.561_552_813)
            p.velToDecay = -spread(0.06, 0.12, 0.302_775_638)
            p.releaseVelToRelease = spread(0.15, 0.25, 0.618_033_989)
            let hold = r3(0.020 + 0.020 * stagger(i, salt, 0.707_106_781))
            if p.ampHold < 0.020 { p.ampHold = hold }
            if p.filterEnvHold < 0.020 { p.filterEnvHold = hold }
            if p.velocityToEnvAmount < 0.55 { p.velocityToEnvAmount = spread(0.55, 0.85, 0.236_067_977) }
            ensureBright(lo: 0.32, hi: 0.44, k: 0.414_213_562)
        case .arp:
            decibel(20, 32, 0.236_067_977)
            p.envelopeModel = .digital
            p.shortAttackEnabled = !p.transientEnabled && p.attack <= 0.010
            p.velToAttack = 0.18
            p.velToDecay = -spread(0.06, 0.12, 0.302_775_638)
            p.envKeyTrack = spread(0.15, 0.28, 0.561_552_813)
            p.releaseVelToRelease = spread(0.18, 0.30, 0.618_033_989)
            p.filterDecayCurve = -0.30
            p.filterReleaseCurve = -0.25
            ensureRow(.velocity, .drive, 0.15, 0.35, 0.561_552_813)
            if p.filterType != .formant {
                ensureRow(.velocity, .cutoff, 0.20, 0.35, 0.302_775_638)
            }
            ensureBright(lo: 0.32, hi: 0.42, k: 0.414_213_562)
        default:
            break
        }

        // Playability, voice allocation, and expression dynamics across all non-FX categories:
        p.respondToExpressionCC = true
        p.aftertouchCurve = spread(0.25, 0.40, 0.302_775_638)
        p.aftertouchDeadzone = r2(0.04 + 0.02 * stagger(i, salt, 0.561_552_813))
        if p.unisonVoices > 1 {
            p.keepUnisonThroughTails = true
        }
        if p.voiceMode == .legato || p.voiceMode == .mono {
            p.legatoUpdatesVelocity = true
            p.globalVoiceSourcePolicy = .lastPlayed
            if p.voiceMode == .legato {
                p.ampRetriggerMode = .legatoNoRetrigger
            }
        } else {
            switch p.category {
            case .lead, .keys, .pluck, .arp, .brass:
                p.globalVoiceSourcePolicy = .highest
            case .pad, .strings:
                p.globalVoiceSourcePolicy = (i + salt) % 2 == 0 ? .lastPlayed : .highest
            default:
                break
            }
        }
        if p.arpMode != .off { p.arpUsesInputVelocity = true }
        // With shortAttackEnabled + faster velToAttack + filterEnvHold on fast plucks/keys/bass,
        // the post-CleanBus differential transient shaper sees a steeper 3-note chord edge;
        // scale transientOutput to 0.72 so 3-note chords stay well below the 0.60 / 0.90 ceilings.
        if p.transientEnabled && p.transientAttack > 0 {
            p.transientOutput = min(p.transientOutput, 0.72)
        }

        // Shape progressive drive bite via negative curveShape (concave, exponent > 1) on velocity -> drive rows,
        // and add expressive aftertouch / releaseVelocity / viaSource matrix modulation where slots permit.
        let driveCurve = -spread(0.15, 0.28, 0.414_213_562)
        for idx in p.modMatrix.indices {
            if p.modMatrix[idx].source == .velocity && p.modMatrix[idx].destination == .drive && p.modMatrix[idx].curveShape == 0 {
                p.modMatrix[idx].curveShape = driveCurve
            }
        }
        // Selective release velocity damper shaping in matrix for Keys, Pluck, Strings, Pad (non-MPE; MPE adds .ampRelease below)
        if !p.mpeEnabled,
           (i + salt) % 4 == 0,
           [.keys, .pluck, .strings, .pad].contains(p.category),
           !p.modMatrix.contains(where: { $0.source == .releaseVelocity }),
           p.modMatrix.count < 15 {
            let relDest: ModDestination = (p.category == .pluck || p.category == .keys) ? .ampRelease : .filterRelease
            let relAmt = -max(0.18, spread(0.18, 0.32, 0.707_106_781))
            p.modMatrix.append(mod(.releaseVelocity, relDest, relAmt, curveShape: -0.20))
        }
        // Selective aftertouch expressive routing (via velocity) where a slot is open
        if !p.mpeEnabled,
           (i + salt) % 4 == 1,
           !p.modMatrix.contains(where: { $0.source == .aftertouch }),
           p.modMatrix.count < 16 {
            let atAmt = max(0.18, spread(0.18, 0.32, 0.236_067_977))
            let atDest: ModDestination
            let viaSrc: ModSource?
            if p.filterType == .formant {
                atDest = .vowel
                viaSrc = .velocity
            } else if p.unisonVoices > 1 && (p.category == .lead || p.category == .brass || p.category == .bass) {
                atDest = .unisonDetune
                viaSrc = .velocity
            } else if p.filterEnvelopeAmount >= 0.35 && (p.category == .pluck || p.category == .keys || p.category == .arp) {
                atDest = .filterEnvAmount
                viaSrc = .velocity
            } else {
                atDest = .cutoff
                viaSrc = .velocity
            }
            p.modMatrix.append(mod(.aftertouch, atDest, atAmt, curveShape: -0.20, via: viaSrc))
        }

        guard p.mpeEnabled else { return }
        ensureRow(.mpePressure, .amp, 0.22, 0.35, 0.414_213_562)
        if p.filterType == .formant {
            ensureRow(.mpePressure, .vowel, 0.22, 0.40, 0.236_067_977)
        } else {
            ensureRow(.mpePressure, .cutoff, 0.22, 0.40, 0.236_067_977)
        }
        if p.modMatrix.contains(where: { $0.source == .releaseVelocity && ($0.destination == .ampRelease || $0.destination == .filterRelease) }) {
            return
        }
        guard p.modMatrix.count < 16 else { return }
        let release = -max(0.25, spread(0.25, 0.45, 0.732_050_808))
        p.modMatrix.append(mod(.releaseVelocity, .ampRelease, release))
    }
}

// MARK: - Ordered character pass list

extension FactoryAuthoring {
    struct PassContext {
        let index: Int
        let salt: Int
        let upper: Bool
        let acid: Bool
    }

    struct Pass {
        let name: String
        let apply: (inout SynthPreset, PassContext) -> Void
    }

    /// Runs in this exact order after the inline SYNT_32 floors in `character`.
    static let passes: [Pass] = [
        Pass(name: "contrast") { contrast(&$0, index: $1.index, salt: $1.salt, upper: $1.upper, acid: $1.acid) },
        Pass(name: "weakSpots") { weakSpots(&$0, index: $1.index, upper: $1.upper) },
        Pass(name: "identity") { identity(&$0, index: $1.index, salt: $1.salt, acid: $1.acid) },
        Pass(name: "velocity") { velocity(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "loudness") { p, _ in loudness(&p) },
        Pass(name: "categoryGesture") { p, _ in categoryGesture(&p) },
        Pass(name: "antiDull") { p, _ in antiDull(&p) },
        Pass(name: "periodicMotion") { periodicMotion(&$0, index: $1.index) },
        Pass(name: "warmDrift") { warmDrift(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "filterBody") { filterBody(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "fxOrderFill") { fxOrderFill(&$0, index: $1.index) },
        Pass(name: "monoBassStagger") { monoBassStagger(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "dirtDrive") { dirtDrive(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "haasMidSide") { haasMidSide(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "dirtDriveSpread") { dirtDriveSpread(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "filterEnvCategory") { filterEnvCategory(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "engineLimits") { p, _ in engineLimits(&p) },
        Pass(name: "dspReverbEnable") { p, _ in dspReverbEnable(&p) },
        Pass(name: "pluckDelayTempoSync") { p, _ in pluckDelayTempoSync(&p) },
        Pass(name: "arpDelayTempoSync") { p, _ in arpDelayTempoSync(&p) },
        Pass(name: "resonanceUpperLift") { resonanceUpperLift(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "padLfoRateStagger") { padLfoRateStagger(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "stringsLfoRateStagger") { stringsLfoRateStagger(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "keysPluckMasterStagger") { keysPluckMasterStagger(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "bassLeadMasterStagger") { bassLeadMasterStagger(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "keysPluckMotionDepthStagger") { keysPluckMotionDepthStagger(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "bassLeadMotionDepthStagger") { bassLeadMotionDepthStagger(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "dynamics") { dynamics(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "enginePolish") { enginePolish(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "studioQualityUpgrade") { studioQualityUpgrade(&$0, index: $1.index, salt: $1.salt) },
        Pass(name: "macroSeeding") { macroSeeding(&$0, index: $1.index, salt: $1.salt) },
    ]

    /// Post-dynamics engine polish: per-voice cutoff/morph, comb tracking, distortion oversampling, and selective bus glue.
    static func enginePolish(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name) else { return }
        p.perVoiceCutoffSources = true
        if p.filterType == .comb || p.filter2Type == .comb {
            p.combUsesVoiceCutoff = true
        }
        if p.distortionEnabled {
            switch p.distortionType {
            case .hardClip, .wavefolder, .bitcrusher:
                p.distortionOversampling = true
            case .tubeSaturation:
                if p.distortionDrive >= 0.24 {
                    p.distortionOversampling = true
                }
            case .softClip, .tapeSaturation:
                break
            }
        }
        if (p.category == .bass || p.category == .brass || p.category == .keys)
            && !has(p, softWords) && p.attack <= 0.030 && (i + salt) % 4 == 0 {
            p.busGlueEnabled = true
        }
    }

    private static let airCharacterWords: [String] = [
        "crystal", "glass", "air", "shimmer", "bell", "choir", "glimmer",
        "spark", "harp", "vibes", "harpsi", "flute", "whistle",
        "high ensemble", "breathing", "cathedral", "star", "celestial", "ice"
    ]

    /// Upgrades factory presets to leverage ladder bass compensation, studio reverb pre-delay/modulation,
    /// tape delay modulation, stereo LFO spread, harmonic osc2 presence, pre-CleanBus clarity EQ,
    /// and silky `.air` contours while respecting soft caps & chord ceilings.
    static func studioQualityUpgrade(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name) else { return }
        func r2(_ x: Float) -> Float { (x * 100).rounded() / 100 }
        let s1 = stagger(i, salt, 0.414_213_562)

        // 1. Ensure oscillator 2 contributes real harmonic weight rather than vanishing.
        if p.osc2Enabled && !p.osc2FixedFrequency && p.osc2Waveform != .noise && p.osc2Volume < 0.24 {
            p.osc2Volume = (p.category == .pad || p.category == .strings || p.category == .lead) ? 0.28 : 0.24
        }

        // 2. Stereo LFO animation on non-bass patches so modulation opens wide across L/R.
        if p.category != .bass {
            let phaseLadder: [Float] = [95, 110, 125, 140, 155, 170]
            if p.lfoEnabled && p.lfoStereoPhase == 0 {
                p.lfoStereoPhase = phaseLadder[(i + salt) % phaseLadder.count]
            }
            if p.lfo2Enabled && p.lfo2StereoPhase == 0 {
                p.lfo2StereoPhase = phaseLadder[(i + salt + 3) % phaseLadder.count]
            }
        }

        // 3. Ladder bass weight compensation at higher resonance.
        let usesLadder = p.filterType == .ladder || (p.filter2Routing != .off && p.filter2Type == .ladder)
        if usesLadder && p.filterResonance >= 0.15 && p.filterResonanceComp < 0.36 {
            switch p.category {
            case .bass: p.filterResonanceComp = r2(0.46 + 0.12 * s1)
            case .lead, .brass: p.filterResonanceComp = r2(0.38 + 0.12 * s1)
            case .pad, .strings, .keys, .pluck, .arp: p.filterResonanceComp = r2(0.34 + 0.10 * s1)
            case .fx: p.filterResonanceComp = 0.28
            }
        }

        // 4. Studio DSP Reverb pre-delay, tail modulation & subtle shimmer halo.
        if p.dspReverbEnabled && p.reverbMix > 0.02 {
            if p.reverbModulation < 0.30 {
                switch p.category {
                case .pad, .strings: p.reverbModulation = r2(0.52 + 0.16 * s1)
                case .keys, .pluck: p.reverbModulation = r2(0.38 + 0.14 * s1)
                case .lead, .brass: p.reverbModulation = r2(0.32 + 0.12 * s1)
                case .arp: p.reverbModulation = 0.28
                case .fx: p.reverbModulation = 0.62
                case .bass: p.reverbModulation = 0.18
                }
            }
            if p.reverbPreDelayMs == 0 {
                switch p.category {
                case .pluck, .keys: p.reverbPreDelayMs = (18 + 10 * s1).rounded()
                case .lead, .brass: p.reverbPreDelayMs = (22 + 10 * s1).rounded()
                case .arp: p.reverbPreDelayMs = 16
                case .pad, .strings: p.reverbPreDelayMs = (26 + 12 * s1).rounded()
                case .fx: p.reverbPreDelayMs = 34
                case .bass: break
                }
            }
            // Subtle warm octave shimmer on atmospheric pads/strings (conservative for chord headroom).
            if (p.category == .pad || p.category == .strings) && p.reverbShimmer == 0 && !has(p, darkWords) {
                p.reverbShimmer = p.sendA > 0 ? 0.05 : 0.08
            }
        }

        // 5. Analog tape modulation on ping-pong delays.
        if p.delayMix >= 0.05 && p.delayModulation == 0 {
            switch p.category {
            case .pad, .strings: p.delayModulation = 0.42
            case .keys, .pluck, .lead, .brass: p.delayModulation = r2(0.28 + 0.12 * s1)
            case .arp: p.delayModulation = 0.24
            case .fx: p.delayModulation = 0.48
            case .bass: break
            }
        }

        // 6. Pre-CleanBus studio clarity & air EQ (EQ runs before CleanBus when fxOrder.first == .eq).
        if !p.eqEnabled && !has(p, darkWords) && p.filterType != .comb && p.fxOrder.first == .eq {
            p.eqEnabled = true
            switch p.category {
            case .bass:
                p.eqLowFreq = 88; p.eqLowGain = 1.6
                p.eqMidFreq = 350; p.eqMidGain = -1.8; p.eqMidQ = 1.2
                p.eqHighFreq = 3800; p.eqHighGain = 2.4
            case .lead, .brass, .arp:
                p.eqLowFreq = 110; p.eqLowGain = 0.5
                p.eqMidFreq = 380; p.eqMidGain = -1.8; p.eqMidQ = 1.15
                p.eqHighFreq = 5600; p.eqHighGain = 3.0
            case .keys, .pluck:
                p.eqLowFreq = 105; p.eqLowGain = 0.5
                p.eqMidFreq = 390; p.eqMidGain = -1.6; p.eqMidQ = 1.1
                p.eqHighFreq = 6400; p.eqHighGain = 3.2
            case .pad, .strings, .fx:
                p.eqLowFreq = 120; p.eqLowGain = 0.0
                p.eqMidFreq = 350; p.eqMidGain = -2.0; p.eqMidQ = 1.1
                p.eqHighFreq = 6800; p.eqHighGain = 3.0
            }
        }

        if p.character != .warm,
           [.keys, .pluck, .strings, .pad, .lead, .arp].contains(p.category),
           has(p, airCharacterWords) {
            p.character = .air
        }
    }

    /// Post-dynamics macro seeding: wires Macro 1 & Macro 2 (and Macro 3/4 where slots permit)
    /// into live, preset-appropriate destinations so the XY Macro Pad is expressive on every preset.
    static func macroSeeding(_ p: inout SynthPreset, index i: Int, salt: Int) {
        guard !["Init", "Default", "Template"].contains(p.name) else { return }
        let c = p.category
        let formant = p.filterType == .formant
        let comb = p.filterType == .comb

        func addMacro(_ src: ModSource, _ dst: ModDestination, _ amt: Float, shape: Float = 0) {
            guard p.modMatrix.count < 15 else { return }
            guard abs(amt) >= 0.15 else { return }
            guard !p.modMatrix.contains(where: { $0.source == src }) else { return }
            guard !p.modMatrix.contains(where: { $0.source == src && $0.destination == dst }) else { return }
            p.modMatrix.append(mod(src, dst, amt, curveShape: shape))
        }

        // Macro 1 (XY Pad X): Primary timbre / brightness
        let m1Pair: (ModDestination, Float, Float)
        if formant {
            m1Pair = (.vowel, 0.38, 0)
        } else if p.osc1Waveform == .wavetable && !comb && (i + salt) % 2 == 0 {
            m1Pair = (.wtMorph1, 0.42, 0)
        } else if p.fmAmount >= 0.15 && (c == .keys || c == .pluck) && (i + salt) % 2 == 1 {
            m1Pair = (.fm, 0.40, -0.15)
        } else if comb {
            m1Pair = (.cutoff, 0.28, 0)
        } else {
            let amt: Float = (c == .bass || c == .lead || c == .brass) ? 0.42 : 0.36
            m1Pair = (.cutoff, amt, -0.15)
        }
        addMacro(.macro1, m1Pair.0, m1Pair.1, shape: m1Pair.2)

        // Build candidate list of live secondary destinations for Macro 2 / 3 / 4
        var secondary: [(ModDestination, Float)] = []
        if !formant && !comb {
            secondary.append((.resonance, 0.24))
            secondary.append((.drive, 0.28))
        }
        if p.dspReverbEnabled {
            secondary.append((.reverbMix, 0.22))
        }
        if p.delayPingPong {
            secondary.append((.delayMix, 0.18))
        }
        if p.lfoEnabled && (p.lfoTarget != .none || p.lfoRowsFollowDepth) {
            secondary.append((.lfoDepth, 0.34))
        }
        if p.lfoEnabled || p.modMatrix.contains(where: { $0.source == .lfo1 }) {
            secondary.append((.lfoRate, 0.32))
        }
        if p.fmAmount > 0 && m1Pair.0 != .fm {
            secondary.append((.fm, 0.32))
        }
        if p.unisonVoices > 1 {
            secondary.append((.unisonDetune, 0.34))
        }
        if p.osc2Enabled && p.osc2Waveform == .wavetable {
            secondary.append((.wtMorph2, 0.38))
        } else if p.osc1Waveform == .wavetable && m1Pair.0 != .wtMorph1 {
            secondary.append((.wtMorph1, 0.38))
        }
        if p.chorusMix > 0.05 {
            secondary.append((.chorusMix, 0.18))
        }
        if !formant && !comb {
            secondary.append((.filterEnvAmount, 0.28))
        }
        if p.osc2Enabled {
            secondary.append((.osc2Level, 0.28))
        }
        if secondary.isEmpty {
            secondary.append((.pan, 0.30))
        }

        let m2Candidates = secondary.filter { $0.0 != m1Pair.0 }
        let m2Choice = m2Candidates.isEmpty ? (.pan, Float(0.30)) : m2Candidates[(i + salt) % m2Candidates.count]
        addMacro(.macro2, m2Choice.0, m2Choice.1)
    }

    /// Engine carry limits: delay feedback ≤ 0.22, at most two wet FX after the clipper.
    static func engineLimits(_ p: inout SynthPreset) {
        if p.delayMix > 0.001 { p.delayFeedback = min(p.delayFeedback, 0.22) }
        func wetCount(_ p: SynthPreset) -> Int {
            (p.reverbMix > 0.05 ? 1 : 0) + (p.chorusMix > 0.05 ? 1 : 0)
                + (p.delayMix > 0.05 ? 1 : 0) + (p.phaserEnabled ? 1 : 0)
        }
        if wetCount(p) > 2 {
            switch p.category {
            case .pad, .strings, .keys: if p.delayMix > 0.05 { p.delayMix = 0 }
            default: if p.chorusMix > 0.05 { p.chorusMix = 0 }
            }
        }
        if wetCount(p) > 2 && p.phaserEnabled { p.phaserEnabled = false }
    }
}
