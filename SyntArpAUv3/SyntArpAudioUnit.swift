//
//  SyntArpAudioUnit.swift
//  SyntArpAUv3
//
//  Prototype MIDI FX. The synthesizer is not linked. Render emits note on/off
//  through the host MIDIOutputEventBlock and writes silence.
//

import AudioToolbox
import AVFoundation
import CoreAudioKit
import CoreMIDI
import Foundation
import Synchronization

private final class ArpHostBlocks: @unchecked Sendable {
    let output: AUMIDIOutputEventBlock?
    let musical: AUHostMusicalContextBlock?
    let transport: AUHostTransportStateBlock?
    let rateHz: Double

    init(
        output: AUMIDIOutputEventBlock?,
        musical: AUHostMusicalContextBlock?,
        transport: AUHostTransportStateBlock?,
        rateHz: Double
    ) {
        self.output = output
        self.musical = musical
        self.transport = transport
        self.rateHz = rateHz
    }
}

private struct ArpScheduledEvent {
    var time: AUEventSampleTime = 0
    var isParam: Bool = false
    var status: UInt8 = 0
    var d1: UInt8 = 0
    var d2: UInt8 = 0
    var length: UInt8 = 3
    var paramAddress: AUParameterAddress = 0
    var paramValue: AUValue = 0
}

final class ArpRenderState {
    private static let ringCapacity = 256
    private static let ringMask = 255
    private static let maxBlockEvents = 256

    let mode = Atomic<UInt32>(0)
    let rate = Atomic<UInt32>(2)
    let gateMilli = Atomic<UInt32>(800)
    let octaves = Atomic<UInt32>(1)
    let hold = Atomic<UInt32>(0)

    /// Atomic pointer to immutable `ArpHostBlocks` (2-slot keepalive on main prevents UAF on deallocate).
    private let hostBlocksPtr = Atomic<Int>(0)
    private var hostBlocksKeepAlive: [ArpHostBlocks?] = [nil, nil]
    private var hostBlocksKeepAliveIndex = 0

    private let ringBuffer: UnsafeMutablePointer<(time: AUEventSampleTime, status: UInt8, d1: UInt8, d2: UInt8, length: UInt8)>
    private let ringHead = Atomic<Int>(0)
    private let ringTail = Atomic<Int>(0)
    private let pendingReset = Atomic<Bool>(false)

    /// Preallocated scratch array for sample-accurate event sorting within a render block (RT-only).
    private let blockEvents: UnsafeMutablePointer<ArpScheduledEvent>
    private var blockEventCount = 0

    private var velocity = [UInt8](repeating: 0, count: 128)
    private var physical = [UInt8](repeating: 0, count: 128)
    private var baseNotes = [UInt8](repeating: 0, count: 128)
    private var pattern = [UInt8](repeating: 0, count: 512)
    private var patternVelocities = [UInt8](repeating: 100, count: 512)
    private var patternCount = 0
    private var prevPatternCount = 0
    private var patternDirty = true
    private var lastOctaves = 1
    private var lastHold: UInt32 = 0
    private var channel: UInt8 = 0
    private var lastVelocity: UInt8 = 100

    private var stepCursor = 0
    private var direction = 1
    private var rng: UInt32 = 0xA341_316C
    private var lastStepIndex: Int64 = .min
    private var noteIsOn = false
    private var sounding: UInt8 = 0
    private var offAt: AUEventSampleTime = -1
    private var scratch = (UInt8(0), UInt8(0), UInt8(0))

    private var lastHostBeat: Double?
    private var wasUsingHostBeat = false
    private var freeBeat: Double = 0
    private var lastRenderEnd: AUEventSampleTime?

    init() {
        ringBuffer = .allocate(capacity: Self.ringCapacity)
        ringBuffer.initialize(repeating: (AUEventSampleTimeImmediate, 0, 0, 0, 0), count: Self.ringCapacity)
        blockEvents = .allocate(capacity: Self.maxBlockEvents)
        blockEvents.initialize(repeating: ArpScheduledEvent(), count: Self.maxBlockEvents)
    }

    deinit {
        hostBlocksPtr.store(0, ordering: .releasing)
        hostBlocksKeepAlive = [nil, nil]
        ringBuffer.deinitialize(count: Self.ringCapacity)
        ringBuffer.deallocate()
        blockEvents.deinitialize(count: Self.maxBlockEvents)
        blockEvents.deallocate()
    }

    /// Main/host allocation thread only. Atomically installs new immutable host callback block container.
    func installHostBlocks(
        output: AUMIDIOutputEventBlock?,
        musical: AUHostMusicalContextBlock?,
        transport: AUHostTransportStateBlock?,
        rateHz: Double
    ) {
        let box = ArpHostBlocks(
            output: output,
            musical: musical,
            transport: transport,
            rateHz: rateHz.isFinite && rateHz >= 8_000 ? rateHz : 44_100
        )
        hostBlocksKeepAlive[hostBlocksKeepAliveIndex] = box
        hostBlocksKeepAliveIndex = (hostBlocksKeepAliveIndex + 1) & 1
        hostBlocksPtr.store(Int(bitPattern: Unmanaged.passUnretained(box).toOpaque()), ordering: .releasing)
    }

    /// Main/host deallocation thread only. Clears pointer while keeping previous box alive across in-flight render.
    func clearHostBlocks() {
        hostBlocksPtr.store(0, ordering: .releasing)
    }

    @inline(__always)
    private func loadHostBlocks() -> ArpHostBlocks? {
        let raw = hostBlocksPtr.load(ordering: .acquiring)
        guard raw != 0, let ptr = UnsafeRawPointer(bitPattern: raw) else { return nil }
        return Unmanaged<ArpHostBlocks>.fromOpaque(ptr).takeUnretainedValue()
    }

    /// Producer (host MIDI thread via `scheduleMIDIEventBlock`). Lock-free SPSC push.
    func enqueueMIDI(_ bytes: UnsafePointer<UInt8>, length: Int, sampleTime: AUEventSampleTime) {
        guard length >= 2 else { return }
        let head = ringHead.load(ordering: .relaxed)
        let next = (head + 1) & Self.ringMask
        guard next != ringTail.load(ordering: .acquiring) else { return }
        let d2: UInt8 = length >= 3 ? bytes[2] : 0
        let msgLen: UInt8 = length >= 3 ? 3 : 2
        ringBuffer[head] = (sampleTime, bytes[0], bytes[1], d2, msgLen)
        ringHead.store(next, ordering: .releasing)
    }

    /// Non-RT reset request; handled safely on the render thread without racing the SPSC producer.
    func requestReset() {
        pendingReset.store(true, ordering: .releasing)
    }

    /// Non-RT state clear when rendering is guaranteed stopped (only safe when idle; never mutates `ringHead`).
    func clearStateWhenIdle() {
        pendingReset.store(true, ordering: .releasing)
        resetPlaybackState()
    }

    private func resetPlaybackState() {
        for i in 0..<128 {
            velocity[i] = 0
            physical[i] = 0
        }
        patternCount = 0
        prevPatternCount = 0
        patternDirty = true
        lastOctaves = Int(min(4, max(1, octaves.load(ordering: .relaxed))))
        lastHold = hold.load(ordering: .relaxed)
        stepCursor = 0
        direction = 1
        lastStepIndex = .min
        noteIsOn = false
        sounding = 0
        offAt = -1
        lastHostBeat = nil
        wasUsingHostBeat = false
        freeBeat = 0
        lastRenderEnd = nil
    }

    @inline(__always)
    private func appendBlockEvent(_ ev: ArpScheduledEvent) {
        guard blockEventCount < Self.maxBlockEvents else { return }
        blockEvents[blockEventCount] = ev
        blockEventCount += 1
    }

    private func drainMIDIRingIntoBlock(start: AUEventSampleTime, end: AUEventSampleTime, discard: Bool) {
        var tail = ringTail.load(ordering: .relaxed)
        let head = ringHead.load(ordering: .acquiring)
        while tail != head {
            if !discard {
                let msg = ringBuffer[tail]
                let eventTime: AUEventSampleTime
                if msg.time == AUEventSampleTimeImmediate || msg.time < start {
                    eventTime = start
                } else {
                    eventTime = min(end - 1, msg.time)
                }
                appendBlockEvent(ArpScheduledEvent(
                    time: eventTime,
                    isParam: false,
                    status: msg.status,
                    d1: msg.d1,
                    d2: msg.d2,
                    length: msg.length
                ))
            }
            tail = (tail + 1) & Self.ringMask
        }
        ringTail.store(tail, ordering: .releasing)
    }

    private func collectRenderEvents(_ events: UnsafePointer<AURenderEvent>?, start: AUEventSampleTime, end: AUEventSampleTime) {
        var event = events
        while let current = event {
            let header = current.pointee.head
            let rawTime = header.eventSampleTime
            let eventTime: AUEventSampleTime
            if rawTime == AUEventSampleTimeImmediate || rawTime < start {
                eventTime = start
            } else {
                eventTime = min(max(start, end - 1), rawTime)
            }
            switch header.eventType {
            case .MIDI:
                let midi = current.pointee.MIDI
                let len = Int(midi.length)
                if len >= 2 {
                    var data = midi.data
                    withUnsafeBytes(of: &data) { raw in
                        if let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) {
                            appendBlockEvent(ArpScheduledEvent(
                                time: eventTime,
                                isParam: false,
                                status: base[0],
                                d1: base[1],
                                d2: len >= 3 ? base[2] : 0,
                                length: len >= 3 ? 3 : 2
                            ))
                        }
                    }
                }
            case .midiEventList:
                parseUMPEventList(current, eventTime: eventTime)
            case .parameter, .parameterRamp:
                let param = current.pointee.parameter
                appendBlockEvent(ArpScheduledEvent(
                    time: eventTime,
                    isParam: true,
                    paramAddress: param.parameterAddress,
                    paramValue: param.value
                ))
            default:
                break
            }
            event = UnsafePointer(header.next)
        }
    }

    private func sortBlockEvents() {
        guard blockEventCount > 1 else { return }
        var i = 1
        while i < blockEventCount {
            let key = blockEvents[i]
            var j = i - 1
            while j >= 0 && blockEvents[j].time > key.time {
                blockEvents[j + 1] = blockEvents[j]
                j -= 1
            }
            blockEvents[j + 1] = key
            i += 1
        }
    }

    private func parseUMPEventList(_ event: UnsafePointer<AURenderEvent>, eventTime: AUEventSampleTime) {
        let listOffset = MemoryLayout<AUMIDIEventList>.offset(of: \AUMIDIEventList.eventList) ?? 0
        let list = UnsafeRawPointer(event).advanced(by: listOffset)
        let numPacketsOffset = MemoryLayout<MIDIEventList>.offset(of: \MIDIEventList.numPackets) ?? 4
        let numPackets = list.loadUnaligned(fromByteOffset: numPacketsOffset, as: UInt32.self)
        let wordCountOffset = MemoryLayout<MIDIEventPacket>.offset(of: \MIDIEventPacket.wordCount) ?? 8
        let wordsOffset = MemoryLayout<MIDIEventPacket>.offset(of: \MIDIEventPacket.words) ?? 12
        var packet = list.advanced(by: MemoryLayout<MIDIEventList>.offset(of: \MIDIEventList.packet) ?? 8)
        for _ in 0..<min(Int(numPackets), 256) {
            let rawWordCount = Int(packet.loadUnaligned(fromByteOffset: wordCountOffset, as: UInt32.self))
            guard rawWordCount <= 64 else { break }
            let wordCount = rawWordCount
            let words = packet.advanced(by: wordsOffset)
            var w = 0
            while w < wordCount {
                let word = words.loadUnaligned(fromByteOffset: w * 4, as: UInt32.self)
                let messageType = Int((word >> 28) & 0xF)
                let wordSpan: Int
                switch messageType {
                case 0x0, 0x1, 0x2, 0x6, 0x7: wordSpan = 1
                case 0x3, 0x4, 0x8, 0x9, 0xA: wordSpan = 2
                case 0xB, 0xC: wordSpan = 3
                default: wordSpan = 4
                }
                if messageType == 0x2 {
                    let status = UInt8((word >> 16) & 0xFF)
                    let kind = status & 0xF0
                    let d1 = UInt8((word >> 8) & 0x7F)
                    let d2 = UInt8(word & 0x7F)
                    let msgLen: UInt8 = (kind == 0xC0 || kind == 0xD0) ? 2 : 3
                    appendBlockEvent(ArpScheduledEvent(
                        time: eventTime,
                        isParam: false,
                        status: status,
                        d1: d1,
                        d2: d2,
                        length: msgLen
                    ))
                } else if messageType == 0x4 && w + 1 < wordCount {
                    // MIDI 2.0 64-bit Channel Voice UMP
                    let word2 = words.loadUnaligned(fromByteOffset: (w + 1) * 4, as: UInt32.self)
                    let status = UInt8((word >> 16) & 0xFF)
                    let kind = status & 0xF0
                    switch kind {
                    case 0x90:
                        let note = UInt8((word >> 8) & 0x7F)
                        let vel16 = UInt16((word2 >> 16) & 0xFFFF)
                        let vel7: UInt8 = vel16 == 0 ? 0 : max(1, UInt8(vel16 >> 9))
                        appendBlockEvent(ArpScheduledEvent(time: eventTime, isParam: false, status: status, d1: note, d2: vel7, length: 3))
                    case 0x80:
                        let note = UInt8((word >> 8) & 0x7F)
                        let vel7 = UInt8((word2 >> 25) & 0x7F)
                        appendBlockEvent(ArpScheduledEvent(time: eventTime, isParam: false, status: status, d1: note, d2: vel7, length: 3))
                    case 0xB0:
                        let cc = UInt8((word >> 8) & 0x7F)
                        let val7 = UInt8((word2 >> 25) & 0x7F)
                        appendBlockEvent(ArpScheduledEvent(time: eventTime, isParam: false, status: status, d1: cc, d2: val7, length: 3))
                    case 0xA0:
                        let note = UInt8((word >> 8) & 0x7F)
                        let pres7 = UInt8((word2 >> 25) & 0x7F)
                        appendBlockEvent(ArpScheduledEvent(time: eventTime, isParam: false, status: status, d1: note, d2: pres7, length: 3))
                    case 0xC0:
                        let prog = UInt8((word2 >> 24) & 0x7F)
                        appendBlockEvent(ArpScheduledEvent(time: eventTime, isParam: false, status: status, d1: prog, d2: 0, length: 2))
                    case 0xD0:
                        let pres7 = UInt8((word2 >> 25) & 0x7F)
                        appendBlockEvent(ArpScheduledEvent(time: eventTime, isParam: false, status: status, d1: pres7, d2: 0, length: 2))
                    case 0xE0:
                        let bend14 = UInt16((word2 >> 18) & 0x3FFF)
                        let lsb = UInt8(bend14 & 0x7F)
                        let msb = UInt8((bend14 >> 7) & 0x7F)
                        appendBlockEvent(ArpScheduledEvent(time: eventTime, isParam: false, status: status, d1: lsb, d2: msb, length: 3))
                    default:
                        break
                    }
                }
                w += max(1, wordSpan)
            }
            packet = words.advanced(by: wordCount * 4)
        }
    }

    func applyParameter(address: AUParameterAddress, value: AUValue) {
        guard value.isFinite else { return }
        switch address {
        case 0: mode.store(UInt32(max(0, min(3, value.rounded()))), ordering: .relaxed)
        case 1: rate.store(UInt32(max(0, min(3, value.rounded()))), ordering: .relaxed)
        case 2: gateMilli.store(UInt32(max(50, min(1000, value * 1000))), ordering: .relaxed)
        case 3: octaves.store(UInt32(max(1, min(4, value.rounded()))), ordering: .relaxed)
        case 4: hold.store(value >= 0.5 ? 1 : 0, ordering: .relaxed)
        default: break
        }
    }

    private func applyMIDI(
        status: UInt8,
        d1: UInt8,
        d2: UInt8,
        length: UInt8,
        time: AUEventSampleTime,
        output: AUMIDIOutputEventBlock?
    ) {
        let kind = status & 0xF0
        if kind == 0xB0 {
            let cc = d1 & 0x7F
            if cc == 120 || cc == 123 {
                for i in 0..<128 {
                    physical[i] = 0
                    velocity[i] = 0
                }
                patternDirty = true
            }
            // Pass all CCs (mod wheel, sustain, expression, panic) straight through to the synth.
            emitRaw(status: status, d1: d1, d2: d2, length: 3, time: time, output: output)
            return
        }
        if kind == 0xA0 || kind == 0xC0 || kind == 0xD0 || kind == 0xE0 {
            // Forward poly pressure, program change, channel aftertouch, and pitch bend at exact timestamp.
            emitRaw(status: status, d1: d1, d2: d2, length: length, time: time, output: output)
            return
        }
        guard kind == 0x90 || kind == 0x80 else { return }
        channel = status & 0x0F
        let note = Int(d1 & 0x7F)
        let vel = d2 & 0x7F
        if kind == 0x90 && vel > 0 {
            if hold.load(ordering: .relaxed) != 0 && physicalDowns() == 0 {
                for i in 0..<128 { velocity[i] = 0 }
            }
            physical[note] = 1
            velocity[note] = vel
            lastVelocity = vel
            patternDirty = true
        } else {
            physical[note] = 0
            if hold.load(ordering: .relaxed) == 0 {
                velocity[note] = 0
                patternDirty = true
            }
        }
    }

    private func applyBlockEventsUpTo(_ limitTime: AUEventSampleTime, cursor: inout Int, output: AUMIDIOutputEventBlock?) {
        while cursor < blockEventCount && blockEvents[cursor].time <= limitTime {
            let ev = blockEvents[cursor]
            cursor += 1
            if ev.isParam {
                applyParameter(address: ev.paramAddress, value: ev.paramValue)
            } else {
                applyMIDI(status: ev.status, d1: ev.d1, d2: ev.d2, length: ev.length, time: ev.time, output: output)
            }
        }
        let currentHold = hold.load(ordering: .relaxed)
        if lastHold != currentHold {
            lastHold = currentHold
            if currentHold == 0 {
                for i in 0..<128 where physical[i] == 0 {
                    velocity[i] = 0
                }
                patternDirty = true
            }
        }
        rebuildPatternIfNeeded()
    }

    func render(timestamp: UnsafePointer<AudioTimeStamp>, frameCount: AUAudioFrameCount, events: UnsafePointer<AURenderEvent>?) {
        let hostBlocks = loadHostBlocks()
        let output = hostBlocks?.output
        let musical = hostBlocks?.musical
        let transport = hostBlocks?.transport
        let rateHz = hostBlocks?.rateHz ?? 44_100

        let rawSampleTime = timestamp.pointee.mSampleTime
        let safeSampleTime = rawSampleTime.isFinite ? max(-1e15, min(1e15, rawSampleTime)) : 0
        let start = AUEventSampleTime(safeSampleTime.rounded(.down))
        let end = start + AUEventSampleTime(frameCount)

        if pendingReset.exchange(false, ordering: .acquiringAndReleasing) {
            if noteIsOn {
                emit(status: 0x80 | channel, note: sounding, velocity: 0, time: start, output: output)
                noteIsOn = false
            }
            drainMIDIRingIntoBlock(start: start, end: end, discard: true)
            resetPlaybackState()
        }

        blockEventCount = 0
        drainMIDIRingIntoBlock(start: start, end: end, discard: false)
        collectRenderEvents(events, start: start, end: end)
        sortBlockEvents()

        var eventCursor = 0
        applyBlockEventsUpTo(start, cursor: &eventCursor, output: output)

        if let prevEnd = lastRenderEnd, start < prevEnd {
            if noteIsOn {
                emit(status: 0x80 | channel, note: sounding, velocity: 0, time: start, output: output)
                noteIsOn = false
            }
            lastStepIndex = .min
            freeBeat = 0
        }
        lastRenderEnd = end

        let tempo = hostTempo(musical: musical)
        let division = beatsPerStep()
        let samplesPerBeat = max(1.0, rateHz * 60.0 / tempo)
        let samplesPerStep = max(1.0, samplesPerBeat * division)
        let stepSamples = max(AUEventSampleTime(1), AUEventSampleTime(samplesPerStep.rounded(.down)))

        var hostIsMoving = true
        if let transport {
            var flags = AUHostTransportStateFlags()
            if transport(&flags, nil, nil, nil) {
                hostIsMoving = flags.contains(.moving)
            }
        }

        let currentBeat = hostBeat(musical: musical)
        let activeBeat: Double
        let usingFreeClock: Bool

        if let beat = currentBeat, hostIsMoving {
            if let prev = lastHostBeat {
                if abs(beat - prev) > 1e-9 {
                    wasUsingHostBeat = true
                    lastHostBeat = beat
                    activeBeat = beat
                    usingFreeClock = false
                } else {
                    if wasUsingHostBeat {
                        wasUsingHostBeat = false
                        freeBeat = (patternCount > 0 || noteIsOn) ? beat : 0
                    } else if patternCount > 0 && prevPatternCount == 0 {
                        freeBeat = 0
                        lastStepIndex = .min
                        stepCursor = 0
                        direction = 1
                    } else if patternCount == 0 && !noteIsOn {
                        freeBeat = 0
                        lastStepIndex = .min
                    }
                    lastHostBeat = beat
                    usingFreeClock = true
                    activeBeat = freeBeat
                }
            } else {
                lastHostBeat = beat
                freeBeat = (patternCount > 0 || noteIsOn) ? beat : 0
                activeBeat = beat
                usingFreeClock = true
            }
        } else {
            if wasUsingHostBeat {
                wasUsingHostBeat = false
                freeBeat = (patternCount > 0 || noteIsOn) ? (currentBeat ?? freeBeat) : 0
            } else if patternCount > 0 && prevPatternCount == 0 {
                freeBeat = 0
                lastStepIndex = .min
                stepCursor = 0
                direction = 1
            } else if patternCount == 0 && !noteIsOn {
                freeBeat = 0
                lastStepIndex = .min
            }
            if let beat = currentBeat {
                lastHostBeat = beat
            }
            usingFreeClock = true
            activeBeat = freeBeat
        }

        // If free-clock started with an empty pattern and a mid-buffer note-on arrives at time T,
        // advance straight to T and fire immediately at T (sample-accurate zero-latency attack).
        if usingFreeClock && patternCount == 0 && eventCursor < blockEventCount {
            var cursorTime = start
            while eventCursor < blockEventCount && patternCount == 0 {
                let nextEventTime = blockEvents[eventCursor].time
                releaseIfDue(from: cursorTime, until: min(end, nextEventTime), output: output)
                applyBlockEventsUpTo(nextEventTime, cursor: &eventCursor, output: output)
                cursorTime = nextEventTime
                if patternCount > 0 {
                    freeBeat = 0
                    lastStepIndex = .min
                    stepCursor = 0
                    direction = 1
                    var boundary = cursorTime
                    var stepIndex: Int64 = 0
                    var guardSteps = 0
                    while boundary < end && guardSteps < 32 {
                        applyBlockEventsUpTo(boundary, cursor: &eventCursor, output: output)
                        fire(at: boundary, samplesPerStep: samplesPerStep, output: output)
                        lastStepIndex = stepIndex
                        let next = boundary + stepSamples
                        releaseIfDue(from: boundary, until: min(end, next), output: output)
                        boundary = next
                        stepIndex += 1
                        guardSteps += 1
                    }
                    applyBlockEventsUpTo(end, cursor: &eventCursor, output: output)
                    prevPatternCount = patternCount
                    if patternCount > 0 || noteIsOn {
                        freeBeat = Double(max(0, end - cursorTime)) / samplesPerBeat
                    }
                    return
                }
            }
        }

        let rawStepPos = activeBeat / division
        let safeStepPos = rawStepPos.isFinite ? max(-1e15, min(1e15, rawStepPos)) : 0
        var stepIndex = Int64(safeStepPos.rounded(.down))
        let into = safeStepPos - Double(stepIndex)
        var boundary = start
        if into > 0.000_001 {
            let skip = AUEventSampleTime(((1.0 - into) * samplesPerStep).rounded(.down))
            boundary = start + skip
            stepIndex += 1
        }
        releaseIfDue(from: start, until: min(end, boundary), output: output)
        var guardSteps = 0
        while boundary < end && guardSteps < 32 {
            applyBlockEventsUpTo(boundary, cursor: &eventCursor, output: output)
            if stepIndex != lastStepIndex {
                fire(at: boundary, samplesPerStep: samplesPerStep, output: output)
                lastStepIndex = stepIndex
            }
            let next = boundary + stepSamples
            releaseIfDue(from: boundary, until: min(end, next), output: output)
            boundary = next
            stepIndex += 1
            guardSteps += 1
        }
        // Flush any remaining mid-buffer events (e.g. note-offs or pass-through CCs after the last step).
        applyBlockEventsUpTo(end, cursor: &eventCursor, output: output)
        prevPatternCount = patternCount

        if usingFreeClock && (patternCount > 0 || noteIsOn) {
            freeBeat += Double(frameCount) / samplesPerBeat
        }
    }

    private func fire(at time: AUEventSampleTime, samplesPerStep: Double, output: AUMIDIOutputEventBlock?) {
        if noteIsOn {
            emit(status: 0x80 | channel, note: sounding, velocity: 0, time: time, output: output)
            noteIsOn = false
        }
        guard patternCount > 0 else { return }
        let (note, noteVel) = nextNote()
        let vel = noteVel > 0 ? noteVel : lastVelocity
        emit(status: 0x90 | channel, note: note, velocity: vel, time: time, output: output)
        noteIsOn = true
        sounding = note
        let gate = min(0.99, max(0.05, Double(gateMilli.load(ordering: .relaxed)) / 1000.0))
        offAt = time + AUEventSampleTime(max(1, (samplesPerStep * gate).rounded(.down)))
    }

    private func releaseIfDue(from start: AUEventSampleTime, until end: AUEventSampleTime, output: AUMIDIOutputEventBlock?) {
        guard noteIsOn, offAt < end else { return }
        emit(status: 0x80 | channel, note: sounding, velocity: 0, time: max(start, offAt), output: output)
        noteIsOn = false
    }

    private func nextNote() -> (note: UInt8, velocity: UInt8) {
        let count = patternCount
        guard count > 0 else { return (60, lastVelocity) }
        stepCursor = max(0, min(count - 1, stepCursor))
        switch mode.load(ordering: .relaxed) {
        case 1:
            let idx = stepCursor
            stepCursor = (stepCursor - 1 + count) % count
            return (pattern[idx], patternVelocities[idx])
        case 2:
            if count == 1 { return (pattern[0], patternVelocities[0]) }
            if stepCursor <= 0 { direction = 1 }
            if stepCursor >= count - 1 { direction = -1 }
            let idx = stepCursor
            stepCursor += direction
            return (pattern[idx], patternVelocities[idx])
        case 3:
            rng = rng &* 1_664_525 &+ 1_013_904_223
            let idx = Int(rng % UInt32(count))
            return (pattern[idx], patternVelocities[idx])
        default:
            let idx = stepCursor
            stepCursor = (stepCursor + 1) % count
            return (pattern[idx], patternVelocities[idx])
        }
    }

    private func rebuildPatternIfNeeded() {
        let oct = Int(min(4, max(1, octaves.load(ordering: .relaxed))))
        if oct != lastOctaves {
            lastOctaves = oct
            patternDirty = true
        }
        guard patternDirty else { return }
        patternDirty = false
        var baseCount = 0
        for note in 0..<128 where velocity[note] > 0 && baseCount < baseNotes.count {
            baseNotes[baseCount] = UInt8(note)
            baseCount += 1
        }
        var count = 0
        for octave in 0..<oct {
            for index in 0..<baseCount {
                let baseNote = Int(baseNotes[index])
                let pitched = baseNote + octave * 12
                if pitched < 128 && count < pattern.count {
                    pattern[count] = UInt8(pitched)
                    let perNoteVel = velocity[baseNote]
                    patternVelocities[count] = perNoteVel > 0 ? perNoteVel : lastVelocity
                    count += 1
                }
            }
        }
        patternCount = count
        if count == 0 || stepCursor >= count { stepCursor = 0 }
    }

    private func physicalDowns() -> Int {
        var n = 0
        for i in 0..<128 where physical[i] != 0 { n += 1 }
        return n
    }

    private func beatsPerStep() -> Double {
        switch rate.load(ordering: .relaxed) {
        case 0: return 1
        case 1: return 0.5
        case 3: return 0.125
        default: return 0.25
        }
    }

    private func hostTempo(musical: AUHostMusicalContextBlock?) -> Double {
        var tempo = 120.0
        guard let musical else { return tempo }
        let ok = musical(&tempo, nil, nil, nil, nil, nil)
        if !ok || !tempo.isFinite || tempo < 20 || tempo > 400 { return 120 }
        return tempo
    }

    private func hostBeat(musical: AUHostMusicalContextBlock?) -> Double? {
        var beat = 0.0
        guard let musical else { return nil }
        let ok = musical(nil, nil, nil, &beat, nil, nil)
        if !ok || !beat.isFinite { return nil }
        return beat
    }

    private func emit(status: UInt8, note: UInt8, velocity: UInt8, time: AUEventSampleTime, output: AUMIDIOutputEventBlock?) {
        emitRaw(status: status, d1: note, d2: velocity, length: 3, time: time, output: output)
    }

    private func emitRaw(status: UInt8, d1: UInt8, d2: UInt8, length: UInt8, time: AUEventSampleTime, output: AUMIDIOutputEventBlock?) {
        guard let output else { return }
        let count = Int(min(3, max(1, length)))
        scratch = (status, d1, d2)
        withUnsafeBytes(of: scratch) { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            _ = output(time, 0, count, base)
        }
    }
}

public final class SyntArpAudioUnit: AUAudioUnit {
    private let state = ArpRenderState()
    private let outputBus: AUAudioUnitBus
    private var outputBusArray: AUAudioUnitBusArray!
    private var inputBusArray: AUAudioUnitBusArray!
    private var midiBlock: AUScheduleMIDIEventBlock!

    public override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        outputBus = try AUAudioUnitBus(format: format)
        outputBus.maximumChannelCount = 2
        try super.init(componentDescription: componentDescription, options: options)
        outputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])
        inputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [])
        maximumFramesToRender = 2048
        let capturedState = state
        midiBlock = { sampleTime, _, length, bytes in
            capturedState.enqueueMIDI(bytes, length: length, sampleTime: sampleTime)
        }
        installTree()
    }

    public override var inputBusses: AUAudioUnitBusArray { inputBusArray }
    public override var outputBusses: AUAudioUnitBusArray { outputBusArray }
    public override var midiOutputNames: [String] { ["Arp"] }
    public override var scheduleMIDIEventBlock: AUScheduleMIDIEventBlock { midiBlock }

    public override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        let rate = outputBus.format.sampleRate
        state.installHostBlocks(
            output: midiOutputEventBlock,
            musical: musicalContextBlock,
            transport: transportStateBlock,
            rateHz: rate > 0 ? rate : 44_100
        )
        state.requestReset()
    }

    public override func deallocateRenderResources() {
        super.deallocateRenderResources()
        state.clearHostBlocks()
        state.clearStateWhenIdle()
    }

    public override func reset() {
        super.reset()
        if renderResourcesAllocated {
            state.requestReset()
        } else {
            state.clearStateWhenIdle()
        }
    }

    public override var internalRenderBlock: AUInternalRenderBlock {
        let capturedState = state
        return { _, timestamp, frameCount, _, outputData, events, _ in
            capturedState.render(timestamp: timestamp, frameCount: frameCount, events: events)
            let buffers = UnsafeMutableAudioBufferListPointer(outputData)
            for buffer in buffers {
                if let data = buffer.mData {
                    memset(data, 0, Int(buffer.mDataByteSize))
                }
            }
            return noErr
        }
    }

    private func installTree() {
        let readable = AudioUnitParameterOptions.flag_IsReadable
        let writable = AudioUnitParameterOptions.flag_IsWritable
        let plain: AudioUnitParameterOptions = [readable, writable]
        func param(
            _ address: AUParameterAddress,
            _ identifier: String,
            _ name: String,
            _ min: AUValue,
            _ max: AUValue,
            _ unit: AudioUnitParameterUnit,
            _ strings: [String]?
        ) -> AUParameter {
            AUParameterTree.createParameter(
                withIdentifier: identifier,
                name: name,
                address: address,
                min: min,
                max: max,
                unit: unit,
                unitName: nil,
                flags: strings == nil ? plain : [readable, writable, .flag_ValuesHaveStrings],
                valueStrings: strings,
                dependentParameters: nil
            )
        }
        let tree = AUParameterTree.createTree(withChildren: [
            param(0, "mode", "Mode", 0, 3, .indexed, ["Up", "Down", "Up-Down", "Random"]),
            param(1, "rate", "Rate", 0, 3, .indexed, ["1/4", "1/8", "1/16", "1/32"]),
            param(2, "gate", "Gate", 0.05, 1, .generic, nil),
            param(3, "octaves", "Octaves", 1, 4, .indexed, ["1", "2", "3", "4"]),
            param(4, "hold", "Hold", 0, 1, .boolean, nil),
        ])
        tree.implementorValueObserver = { [state] parameter, value in
            state.applyParameter(address: parameter.address, value: value)
        }
        tree.implementorValueProvider = { [state] parameter in
            switch parameter.address {
            case 0: return AUValue(state.mode.load(ordering: .relaxed))
            case 1: return AUValue(state.rate.load(ordering: .relaxed))
            case 2: return AUValue(state.gateMilli.load(ordering: .relaxed)) / 1000
            case 3: return AUValue(state.octaves.load(ordering: .relaxed))
            case 4: return state.hold.load(ordering: .relaxed) == 0 ? 0 : 1
            default: return 0
            }
        }
        parameterTree = tree
        tree.parameter(withAddress: 1)?.value = 2
        tree.parameter(withAddress: 2)?.value = 0.8
        tree.parameter(withAddress: 3)?.value = 1
    }
}
