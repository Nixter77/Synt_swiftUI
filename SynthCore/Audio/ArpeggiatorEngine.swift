//
//  ArpeggiatorEngine.swift
//  Synt_swiftUI
//
//  RT-safe arpeggiator state machine. All mode decisions use cached fields only.
//

import Foundation

/// 128-bit set of MIDI keys. No heap, safe on the render thread.
public struct MIDIKeySet: Equatable {
    public var lo: UInt64 = 0
    public var hi: UInt64 = 0

    @inline(__always) public func contains(_ n: Int) -> Bool {
        guard n >= 0, n < 128 else { return false }
        return n < 64 ? (lo >> UInt64(n)) & 1 != 0 : (hi >> UInt64(n - 64)) & 1 != 0
    }
    @inline(__always) public mutating func insert(_ n: Int) {
        guard n >= 0, n < 128 else { return }
        if n < 64 { lo |= 1 << UInt64(n) } else { hi |= 1 << UInt64(n - 64) }
    }
    @inline(__always) public mutating func remove(_ n: Int) {
        guard n >= 0, n < 128 else { return }
        if n < 64 { lo &= ~(1 << UInt64(n)) } else { hi &= ~(1 << UInt64(n - 64)) }
    }
    public mutating func removeAll() { lo = 0; hi = 0 }
    public var isEmpty: Bool { lo == 0 && hi == 0 }
    public var count: Int { lo.nonzeroBitCount + hi.nonzeroBitCount }
}

/// Pure arpeggiator sequencer: holds sorted notes + mode cursor, no audio I/O.
public struct ArpeggiatorEngine {
    public var mode: ArpeggiatorMode = .off
    public var octaves: Int = 1
    public var latch: Bool = false
    /// Always stored ascending (low → high), or as-played if mode == .asPlayed.
    /// Capacity reserved once (384 = 128 * 3) so refills on the audio thread never allocate.
    public var sortedNotes: [Int] = {
        var a: [Int] = []
        a.reserveCapacity(384)
        return a
    }()
    public var noteIndex: Int = 0
    /// +1 = ascending, -1 = descending (used by upDown)
    public var direction: Int = 1
    public var currentNote: Int? = nil
    /// After setHeldKeys, first advanceTick should play index 0 (or last for down).
    private var needsPriming: Bool = true

    /// Test / UI convenience. The render thread uses the MIDIKeySet overload.
    public mutating func setHeldKeys(_ keys: Set<Int>, playedOrder: [Int]? = nil) {
        var set = MIDIKeySet()
        for k in keys { set.insert(k) }
        setHeldKeys(set, playedOrder: playedOrder)
    }

    /// Ascending by construction (bit order), or playedOrder when mode == .asPlayed.
    /// Preserves phrase position when adding/releasing notes mid-chord; only resets when starting from empty.
    public mutating func setHeldKeys(_ keys: MIDIKeySet, playedOrder: [Int]? = nil) {
        let wasEmpty = sortedNotes.isEmpty
        let previousCurrent = currentNote
        sortedNotes.removeAll(keepingCapacity: true)
        let octCount = max(1, min(3, octaves))
        if mode == .asPlayed, let order = playedOrder, !order.isEmpty {
            for o in 0..<octCount {
                let offset = o * 12
                for n in order where keys.contains(n) {
                    let note = n + offset
                    if note <= 127 && sortedNotes.count < 384 {
                        sortedNotes.append(note)
                    }
                }
            }
        } else {
            for o in 0..<octCount {
                let offset = o * 12
                for n in 0..<128 where keys.contains(n) {
                    let note = n + offset
                    if note <= 127 && sortedNotes.count < 384 {
                        sortedNotes.append(note)
                    }
                }
            }
        }
        if sortedNotes.isEmpty {
            noteIndex = 0
            direction = 1
            currentNote = nil
            needsPriming = true
        } else if wasEmpty || previousCurrent == nil {
            // Starting fresh from empty: emit the mode's starting note on the first tick.
            needsPriming = true
            switch mode {
            case .down:
                noteIndex = sortedNotes.count - 1
                direction = -1
            case .up, .upDown, .asPlayed, .random, .off:
                noteIndex = 0
                direction = 1
            }
        } else {
            // Mid-phrase chord edit: anchor noteIndex to the last played note (or nearest neighbor)
            // so the arpeggio continues smoothly instead of restarting from step 0.
            if let prev = previousCurrent {
                if let exact = sortedNotes.firstIndex(of: prev) {
                    noteIndex = exact
                } else if mode == .down {
                    var idx = sortedNotes.count - 1
                    for i in stride(from: sortedNotes.count - 1, through: 0, by: -1) {
                        if sortedNotes[i] < prev {
                            idx = i
                            break
                        }
                    }
                    noteIndex = min(sortedNotes.count - 1, idx + 1)
                } else {
                    var idx = 0
                    for i in 0..<sortedNotes.count {
                        if sortedNotes[i] > prev {
                            idx = i
                            break
                        }
                    }
                    noteIndex = max(0, idx - 1)
                }
            } else if noteIndex >= sortedNotes.count {
                noteIndex = sortedNotes.count - 1
            }
        }
    }

    /// Advance one tick and return the note to play (nil if idle).
    public mutating func advanceTick(randomSource: inout UInt32) -> Int? {
        guard mode != .off, !sortedNotes.isEmpty else {
            currentNote = nil
            return nil
        }

        if needsPriming {
            needsPriming = false
            // Emit current index first (start of sequence / restart after key change)
            switch mode {
            case .down:
                noteIndex = sortedNotes.count - 1
            case .random:
                randomSource = randomSource &* 1664525 &+ 1013904223
                noteIndex = Int(randomSource % UInt32(sortedNotes.count))
            case .up, .upDown, .asPlayed, .off:
                noteIndex = min(noteIndex, sortedNotes.count - 1)
            }
            let note = sortedNotes[noteIndex]
            currentNote = note
            return note
        }

        switch mode {
        case .off:
            currentNote = nil
            return nil

        case .up, .asPlayed:
            noteIndex = (noteIndex + 1) % sortedNotes.count

        case .down:
            if noteIndex <= 0 {
                noteIndex = sortedNotes.count - 1
            } else {
                noteIndex -= 1
            }

        case .upDown:
            if sortedNotes.count == 1 {
                noteIndex = 0
            } else {
                noteIndex += direction
                if noteIndex >= sortedNotes.count {
                    direction = -1
                    noteIndex = sortedNotes.count - 2
                } else if noteIndex < 0 {
                    direction = 1
                    noteIndex = min(1, sortedNotes.count - 1)
                }
            }

        case .random:
            // Deterministic LCG — no Foundation random (which can lock / allocate).
            randomSource = randomSource &* 1664525 &+ 1013904223
            noteIndex = Int(randomSource % UInt32(sortedNotes.count))
        }

        let note = sortedNotes[noteIndex]
        currentNote = note
        return note
    }

    public mutating func reset() {
        sortedNotes.removeAll(keepingCapacity: true)
        noteIndex = 0
        direction = 1
        currentNote = nil
        needsPriming = true
    }
}
