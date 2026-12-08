//
//  StepSequencer.swift
//  Synt_swiftUI
//
//  16-step sequencer engine.
//

import Foundation
import Synchronization

/// Fixed-size step used by the audio-thread sequencer snapshot.
public struct SequencerStepRT {
    public var isActive: Bool = false
    public var noteOffset: Int16 = 0
    public var octave: Int8 = 0
    public var velocity: Float = 0.8
    public var tie: Bool = false
    public var gate: Float = 0.8
    public var ratchet: UInt8 = 1
    public var probability: Float = 1.0
}

/// UI → audio pattern snapshot. One seqlock, no allocation on the audio thread.
/// The UI thread is the only writer. The audio thread copies into its own mirror.
public final class SequencerTransport: @unchecked Sendable {
    public static let stepCount = 16
    public static let defaultGate: Float = 0.5

    public struct Mirror {
        var playing: Bool = false
        var swing: Float = 0
        var bpm: Float = 120
        var rootNote: Int = 60
        var length: Int = 16
        var gate: Float = SequencerTransport.defaultGate
        var generation: UInt32 = 0
        var steps: [SequencerStepRT]
        var scratch: [SequencerStepRT]
        var seenRevision: UInt64 = 0
        var stepIndex: Int = 0
        var phase: Double = 0
        var heldNote: Int = -1
        var gateSamplesLeft: Int = 0
        var armed: Bool = false
        var stepSkipped: Bool = false
        var ratchetIndex: Int = 0
        var prngState: UInt32 = 0x12345678

        init() {
            steps = Array(repeating: SequencerStepRT(), count: SequencerTransport.stepCount)
            scratch = Array(repeating: SequencerStepRT(), count: SequencerTransport.stepCount)
        }
    }

    private static let bankCount = 3
    private static let hasNewDataFlag = 0x80

    private struct BankMeta {
        var playing: Bool = false
        var swing: Float = 0
        var bpm: Float = 120
        var rootNote: Int = 60
        var length: Int = 16
        var gate: Float = SequencerTransport.defaultGate
        var generation: UInt32 = 0
        var revision: UInt64 = 0
    }

    private let displayStep = Atomic<Int>(0)
    private let sharedBank = Atomic<Int>(2)
    private let writerLock = Mutex(())
    private var writeBank = 0
    private var readBank = 1
    private var writeRevision: UInt64 = 0

    private let metas: UnsafeMutablePointer<BankMeta>
    private let stepBanks: UnsafeMutablePointer<SequencerStepRT>

    public init() {
        metas = .allocate(capacity: Self.bankCount)
        metas.initialize(repeating: BankMeta(), count: Self.bankCount)
        stepBanks = .allocate(capacity: Self.bankCount * Self.stepCount)
        stepBanks.initialize(repeating: SequencerStepRT(), count: Self.bankCount * Self.stepCount)
    }

    deinit {
        metas.deinitialize(count: Self.bankCount)
        metas.deallocate()
        stepBanks.deinitialize(count: Self.bankCount * Self.stepCount)
        stepBanks.deallocate()
    }

    public var currentDisplayStep: Int {
        displayStep.load(ordering: .relaxed)
    }

    public func setDisplayStep(_ step: Int) {
        displayStep.store(step, ordering: .relaxed)
    }

    /// UI thread (writers serialized). Writes an idle triple-buffer bank and atomically swaps.
    public func publish(
        playing: Bool,
        swing: Float,
        bpm: Float,
        rootNote: Int,
        length: Int,
        generation: UInt32,
        gate: Float,
        patternSteps: [SequencerStep]
    ) {
        writerLock.withLock { _ in
            let bank = writeBank
            writeRevision &+= 1

            let safeSwing = swing.isFinite ? min(1, max(0, swing)) : 0
            let safeBpm = bpm.isFinite ? min(300, max(20, bpm)) : 120
            let safeGate = gate.isFinite ? min(1, max(0.05, gate)) : Self.defaultGate
            metas[bank] = BankMeta(
                playing: playing,
                swing: safeSwing,
                bpm: safeBpm,
                rootNote: max(0, min(127, rootNote)),
                length: max(1, min(Self.stepCount, length)),
                gate: safeGate,
                generation: generation,
                revision: writeRevision
            )

            let base = stepBanks + bank * Self.stepCount
            let n = min(Self.stepCount, patternSteps.count)
            for i in 0..<n {
                let s = patternSteps[i]
                base[i] = SequencerStepRT(
                    isActive: s.isActive,
                    noteOffset: Int16(max(-48, min(48, s.noteOffset))),
                    octave: Int8(max(-2, min(2, s.octave))),
                    velocity: s.velocity.isFinite ? min(1, max(0, s.velocity)) : 0.8,
                    tie: s.tie,
                    gate: s.gate.isFinite ? min(1, max(0.05, s.gate)) : Self.defaultGate,
                    ratchet: UInt8(max(1, min(4, s.ratchet))),
                    probability: s.probability.isFinite ? min(1.0, max(0.0, s.probability)) : 1.0
                )
            }
            for i in n..<Self.stepCount {
                base[i] = SequencerStepRT()
            }

            let previous = sharedBank.exchange(bank | Self.hasNewDataFlag, ordering: .acquiringAndReleasing)
            writeBank = previous & 0x03
        }
    }

    /// Audio thread (single reader). Wait-free triple-buffer pull; returns true when `generation` changed.
    public func pullIfChanged(into mirror: inout Mirror) -> Bool {
        if (sharedBank.load(ordering: .acquiring) & Self.hasNewDataFlag) != 0 {
            let previous = sharedBank.exchange(readBank, ordering: .acquiringAndReleasing)
            readBank = previous & 0x03
        }
        let meta = metas[readBank]
        if meta.revision == mirror.seenRevision { return false }

        let base = stepBanks + readBank * Self.stepCount
        for i in 0..<Self.stepCount {
            mirror.steps[i] = base[i]
        }
        let generationChanged = meta.generation != mirror.generation
        mirror.playing = meta.playing
        mirror.swing = meta.swing
        mirror.bpm = meta.bpm
        mirror.rootNote = meta.rootNote
        mirror.length = meta.length
        mirror.gate = meta.gate
        mirror.generation = meta.generation
        mirror.seenRevision = meta.revision
        return generationChanged
    }
}

/// Step Sequencer pattern containing 16 steps
public struct StepSequencerPattern: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var name: String = "Pattern 1"
    public var steps: [SequencerStep]
    public var length: Int = 16  // Number of active steps (1-16)
    
    public init(name: String = "Pattern 1", stepCount: Int = 16) {
        self.name = name
        self.steps = (0..<stepCount).map { _ in SequencerStep() }
        self.length = stepCount
    }
}

/// Playhead only. Observed by StepSequencerView alone, so a step tick
/// does not invalidate ContentView and every knob.
public final class PlayheadModel: ObservableObject {
    @Published public var step: Int = 0
    public init() {}
}

/// Step Sequencer engine
public final class StepSequencer: ObservableObject {
    public init() {}

    // MARK: - Published Properties
    
    @Published public var isPlaying: Bool = false
    public let playhead = PlayheadModel()
    /// Not @Published on purpose (see PlayheadModel).
    public var currentStep: Int {
        get { playhead.step }
        set { if playhead.step != newValue { playhead.step = newValue } }
    }
    @Published public var pattern: StepSequencerPattern = StepSequencerPattern()
    
    /// Swing amount 0.0 (straight) to 1.0 (max swing)
    @Published public var swing: Float = 0.0
    
    /// Root note (MIDI number)
    @Published public var rootNote: Int = 60  // C4

    /// Bumped on start / stop / reset so the audio thread restarts the clock.
    public private(set) var transportGeneration: UInt32 = 0

    // MARK: - Public Methods

    public func start() {
        transportGeneration &+= 1
        currentStep = 0
        isPlaying = true
    }

    public func stop() {
        transportGeneration &+= 1
        isPlaying = false
    }

    public func reset() {
        transportGeneration &+= 1
        currentStep = 0
    }
    
    // MARK: - Pattern Management
    
    public func setStep(_ index: Int, active: Bool) {
        guard index >= 0 && index < pattern.steps.count else { return }
        pattern.steps[index].isActive = active
    }
    
    public func setStepOffset(_ index: Int, offset: Int) {
        guard index >= 0 && index < pattern.steps.count else { return }
        pattern.steps[index].noteOffset = offset
    }
    
    public func setStepVelocity(_ index: Int, velocity: Float) {
        guard index >= 0 && index < pattern.steps.count else { return }
        pattern.steps[index].velocity = max(0.0, min(1.0, velocity))
    }
    
    public func setStepOctave(_ index: Int, octave: Int) {
        guard index >= 0 && index < pattern.steps.count else { return }
        pattern.steps[index].octave = max(-2, min(2, octave))
    }
    
    public func clearPattern() {
        pattern = StepSequencerPattern()
    }
    
    public func randomizePattern() {
        for i in 0..<pattern.steps.count {
            pattern.steps[i].isActive = Bool.random()
            pattern.steps[i].noteOffset = Int.random(in: -12...12)
            pattern.steps[i].velocity = Float.random(in: 0.5...1.0)
            pattern.steps[i].octave = Int.random(in: -1...1)
        }
    }
    
}
