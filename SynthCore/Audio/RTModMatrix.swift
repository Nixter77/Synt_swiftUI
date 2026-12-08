//
//  RTModMatrix.swift
//  Synt_swiftUI
//
//  Fixed-capacity mod matrix the render thread can read without ARC.
//  Main writes the idle buffer, then flips an atomic index. No arrays,
//  no retain/release, no allocation on the audio side.
//

import Foundation
import Synchronization

public struct RTModSlot {
    public var source: ModSource
    public var destination: ModDestination
    public var amount: Float
    public var curve: ModCurve = .linear
    /// −1…1. Zero keeps a linear row off the lookup table.
    public var curveShape: Float = 0
    /// Nil skips the via multiply. The audio thread reads this with no allocation.
    public var viaSource: ModSource? = nil
    public var tableBank: Int = 0
}

/// Precomputed bitmasks and source flags populated off-render in `RTModMatrix.publish(_:)`.
public struct RTModBankMeta {
    public var wantsSmoothRandom: Bool = false
    public var wantsMSEG: Bool = false
    public var wantsMSEG2: Bool = false
    public var wantsLFO1: Bool = false
    public var wantsLFO2: Bool = false
    public var wantsModEnv: Bool = false
    public var globalWantsVoiceSource: Bool = false
    public var lfoSelfSlotMask: UInt32 = 0
    public var globalSlotMask: UInt32 = 0
    public var voiceSlotMask: UInt32 = 0
}

/// SYNT_26 P1-2: triple buffer. Each bank holds its slots, count and curve tables, so render
/// never sees a bank a writer is filling. Writers (main or a host thread) are serialized by
/// `writerLock`, which render never takes. Render owns `readBank` and swaps only in `snapshot()`.
public final class RTModMatrix: @unchecked Sendable {
    public static let capacity = 16
    public static let tableSize = 256
    static let bankCount = 3
    private static let hasNewDataFlag = 0x80

    private let buffers: UnsafeMutablePointer<RTModSlot>
    private let tables: UnsafeMutablePointer<Float>
    private let counts: UnsafeMutablePointer<Int>
    private let metas: UnsafeMutablePointer<RTModBankMeta>
    private let sharedBank = Atomic<Int>(2)
    private let writerLock = Mutex(())
    /// Writer-owned (under `writerLock`).
    private var writeBank = 0
    private let lastPublishedCount = Atomic<Int>(0)
    /// Render-owned.
    private var readBank = 1

    public init() {
        buffers = .allocate(capacity: Self.capacity * Self.bankCount)
        buffers.initialize(
            repeating: RTModSlot(source: .velocity, destination: .amp, amount: 0),
            count: Self.capacity * Self.bankCount
        )
        let tableCount = Self.bankCount * Self.capacity * Self.tableSize
        tables = .allocate(capacity: tableCount)
        tables.initialize(repeating: 0, count: tableCount)
        counts = .allocate(capacity: Self.bankCount)
        counts.initialize(repeating: 0, count: Self.bankCount)
        metas = .allocate(capacity: Self.bankCount)
        metas.initialize(repeating: RTModBankMeta(), count: Self.bankCount)
    }

    deinit {
        buffers.deinitialize(count: Self.capacity * Self.bankCount)
        buffers.deallocate()
        tables.deinitialize(count: Self.bankCount * Self.capacity * Self.tableSize)
        tables.deallocate()
        counts.deinitialize(count: Self.bankCount)
        counts.deallocate()
        metas.deinitialize(count: Self.bankCount)
        metas.deallocate()
    }

    /// Any non-render thread. Fills the writer's bank (slots + tables), then shares it.
    public func publish(_ entries: [ModMatrixEntry]) {
        writerLock.withLock { _ in
            let bank = writeBank
            let base = buffers + bank * Self.capacity
            let n = min(Self.capacity, entries.count)
            var meta = RTModBankMeta()
            for i in 0..<n {
                let entry = entries[i]
                let curve = entry.curve
                let rawShape = entry.curveShape.isFinite ? entry.curveShape : 0
                let shape = min(1, max(-1, rawShape))
                let safeAmount = entry.amount.isFinite ? entry.amount : 0
                if curve != .linear || shape != 0 {
                    fillTable(bank: bank, slot: i, curve: curve, shape: shape)
                }
                base[i] = RTModSlot(
                    source: entry.source,
                    destination: entry.destination,
                    amount: safeAmount,
                    curve: curve,
                    curveShape: shape,
                    viaSource: entry.viaSource,
                    tableBank: bank
                )
                let src = entry.source
                let via = entry.viaSource
                if src == .smoothRandom || via == .smoothRandom { meta.wantsSmoothRandom = true }
                if src == .mseg || via == .mseg { meta.wantsMSEG = true }
                if src == .mseg2 || via == .mseg2 { meta.wantsMSEG2 = true }
                if src == .lfo1 || via == .lfo1 || src == .sampleAndHold || via == .sampleAndHold { meta.wantsLFO1 = true }
                if src == .lfo2 || via == .lfo2 { meta.wantsLFO2 = true }
                if src == .modEnv || via == .modEnv { meta.wantsModEnv = true }

                let bit: UInt32 = UInt32(1) << UInt32(i)
                let isGlobalOrSelfDest: Bool
                switch entry.destination {
                case .lfoRate, .lfoDepth:
                    meta.lfoSelfSlotMask |= bit
                    isGlobalOrSelfDest = true
                case .resonance, .chorusMix, .delayMix, .reverbMix, .vowel:
                    meta.globalSlotMask |= bit
                    isGlobalOrSelfDest = true
                case .cutoff, .wtMorph1, .wtMorph2:
                    meta.globalSlotMask |= bit
                    meta.voiceSlotMask |= bit
                    isGlobalOrSelfDest = true
                case .pitch1, .pitch2, .amp, .pan, .pwm1, .pwm2, .mix, .finePitch, .fm, .drive, .osc1Level, .osc2Level, .subLevel, .noiseLevel, .filterEnvAmount, .unisonDetune:
                    meta.voiceSlotMask |= bit
                    isGlobalOrSelfDest = false
                case .ampAttack, .ampDecay, .ampRelease, .filterAttack, .filterDecay, .filterRelease:
                    isGlobalOrSelfDest = false
                }
                if isGlobalOrSelfDest {
                    func isVoiceSrc(_ s: ModSource?) -> Bool {
                        switch s {
                        case .velocity, .releaseVelocity, .keyTrack, .env1, .env2, .modEnv, .random,
                             .mpeTimbre, .mpePressure, .mpePitchBend, .aftertouch:
                            return true
                        default:
                            return false
                        }
                    }
                    if isVoiceSrc(src) || isVoiceSrc(via) {
                        meta.globalWantsVoiceSource = true
                    }
                }
            }
            counts[bank] = n
            metas[bank] = meta
            lastPublishedCount.store(n, ordering: .relaxed)
            let previous = sharedBank.exchange(bank | Self.hasNewDataFlag, ordering: .acquiringAndReleasing)
            writeBank = previous & 0x03
        }
    }

    /// Render thread. Linear rows do not call this.
    @inline(__always)
    public func lookup(bank: Int, slot: Int, source: Float) -> Float {
        guard source.isFinite else { return 0 }
        let b = bank < 0 ? 0 : min(bank, Self.bankCount - 1)
        let s = slot < 0 ? 0 : min(slot, Self.capacity - 1)
        var x = source
        if x < -1 { x = -1 }
        if x > 1 { x = 1 }
        let last = Float(Self.tableSize - 1)
        var scaled = (x + 1) * 0.5 * last
        if !scaled.isFinite || scaled < 0 { scaled = 0 }
        if scaled > last { scaled = last }
        let i0 = min(Self.tableSize - 1, max(0, Int(scaled)))
        let i1 = i0 >= Self.tableSize - 1 ? Self.tableSize - 1 : i0 + 1
        let frac = scaled - Float(i0)
        let base = (b * Self.capacity + s) * Self.tableSize
        let a = tables[base + i0]
        let c = tables[base + i1]
        return a + (c - a) * frac
    }

    /// Vital power curve. `shape == 0` is identity. Called from `publish` only.
    public static func powerShape(_ s: Float, shape: Float) -> Float {
        let mag = abs(s)
        if mag == 0 || !mag.isFinite { return 0 }
        let clamped = min(1, max(-1, shape))
        let sign: Float = s < 0 ? -1 : 1
        return sign * pow(mag, exp2(-3 * clamped))
    }

    private func fillTable(bank: Int, slot: Int, curve: ModCurve, shape: Float) {
        let base = (bank * Self.capacity + slot) * Self.tableSize
        let last = Float(Self.tableSize - 1)
        for i in 0..<Self.tableSize {
            let x = Float(i) / last * 2 - 1
            var y = curve.remap(x)
            if shape != 0 {
                y = Self.powerShape(y, shape: shape)
            }
            tables[base + i] = y
        }
    }

    /// SYNT_27 P2-1: when true (the engine's matrix), `snapshot()` never swaps on its own;
    /// render adopts a new bank only through `pullRT()`, with the rest of the preset set.
    public var pullsAsPublicationSet = false

    /// Render thread: true when a publish is waiting.
    @inline(__always)
    public var hasPendingRT: Bool { (sharedBank.load(ordering: .acquiring) & Self.hasNewDataFlag) != 0 }

    /// Render thread: adopt the newest published bank, if any.
    @inline(__always)
    public func pullRT() {
        if (sharedBank.load(ordering: .acquiring) & Self.hasNewDataFlag) != 0 {
            let previous = sharedBank.exchange(readBank, ordering: .acquiringAndReleasing)
            readBank = previous & 0x03
        }
    }

    /// Render thread (single reader). Adopts the newest bank, if any. The returned slots (and
    /// their `tableBank`) stay valid until render's next call.
    @inline(__always)
    public func snapshot() -> (UnsafeMutablePointer<RTModSlot>, Int) {
        if !pullsAsPublicationSet { pullRT() }
        return (buffers + readBank * Self.capacity, counts[readBank])
    }

    @inline(__always)
    public func snapshotWithMeta() -> (UnsafeMutablePointer<RTModSlot>, Int, RTModBankMeta) {
        if !pullsAsPublicationSet { pullRT() }
        return (buffers + readBank * Self.capacity, counts[readBank], metas[readBank])
    }

    /// Any thread: count of the latest publish (does not touch render's bank).
    public var publishedCount: Int { lastPublishedCount.load(ordering: .relaxed) }

    #if DEBUG
    var readBankForTesting: Int { readBank }
    var writeBankForTesting: Int { writerLock.withLock { _ in writeBank } }
    #endif
}
