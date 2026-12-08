//
//  WavetableOscillator.swift
//  Synt_swiftUI
//
//  Band-limited wavetable oscillator with mip-mapping for alias-free playback.
//  Stage 3:
//  - FFT band-limit filters the *source* frame (does not replace it with a saw).
//  - Output is peak-normalized raw samples; volume is applied once by Oscillator.
//  - Smooth morph: one-pole frame position + crossfade between mip octaves.
//

import Foundation
import Accelerate
import AVFoundation
import Synchronization
import os
import Compression

/// Errors during audio-file wavetable parsing
public enum WavetableError: LocalizedError, Equatable {
    case insufficientSamples(found: Int, required: Int)
    case bufferCreationFailed
    case unsupportedAudioFormat
    case fileTooLarge
    case decompressedSizeExceedsLimit(found: Int, max: Int)

    public var errorDescription: String? {
        switch self {
        case .insufficientSamples(let found, let required):
            return "Wavetable requires at least \(required) samples, but file has \(found)."
        case .bufferCreationFailed:
            return "Failed to allocate audio buffer."
        case .unsupportedAudioFormat:
            return "Unsupported audio format. Float32 or PCM WAV is required."
        case .fileTooLarge:
            return "Audio file exceeds maximum allowed length (> 2^32 frames)."
        case .decompressedSizeExceedsLimit(let found, let max):
            return "Decompressed wavetable size (\(found) bytes) exceeds safe limit (\(max) bytes)."
        }
    }
}


/// A single wavetable containing multiple frames
public struct Wavetable {
    public let name: String
    public let frames: [[Float]]  // [frameIndex][sampleIndex]
    public let frameCount: Int
    public let samplesPerFrame: Int

    /// Maximum frames stored in a wavetable preset.
    public static let maxFramesLimit: Int = 64
    /// Maximum samples per single wavetable frame.
    public static let maxSamplesPerFrameLimit: Int = 2048
    /// Maximum uncompressed serialized size in bytes (64 frames * 2048 samples * 4 bytes + 8 bytes header = 524,296 bytes, ~512 KB).
    public static let maxSerializedBytes: Int = 512 * 1024 + 8

    public init(name: String, frames: [[Float]]) {
        self.name = name
        self.frames = frames
        self.frameCount = frames.count
        self.samplesPerFrame = frames.first?.count ?? 2048
    }

    public func serializedData() -> Data {
        var data = Data()
        var fCount = Int32(frameCount)
        var sCount = Int32(samplesPerFrame)
        data.append(Data(bytes: &fCount, count: MemoryLayout<Int32>.size))
        data.append(Data(bytes: &sCount, count: MemoryLayout<Int32>.size))
        for frame in frames {
            frame.withUnsafeBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    data.append(Data(bytes: base, count: ptr.count * MemoryLayout<Float>.size))
                }
            }
        }
        return data
    }

    /// 4-byte header magic: "WTZ1"
    public static let compressedMagic: UInt32 = 0x57545A31

    /// Canonical content hash for wavetable cache lookups.
    public var contentHash: UInt64 {
        return serializedData().fnv1aHash()
    }

    /// Compresses serialized wavetable frames using zlib deflate with safety header for compact preset storage.
    /// Format: [magic 4B] + [uncompressedSize 4B] + [canonicalContentHash 8B] + [zlibCompressedPayload]
    public func compressedSerializedData() -> Data {
        let raw = serializedData()
        let hash = raw.fnv1aHash()
        guard let compressedPayload = try? (raw as NSData).compressed(using: .zlib) as Data else {
            return raw
        }
        var data = Data()
        var magic = Self.compressedMagic
        var uncompressedSize = Int32(raw.count)
        var canonicalHash = hash
        data.append(Data(bytes: &magic, count: 4))
        data.append(Data(bytes: &uncompressedSize, count: 4))
        data.append(Data(bytes: &canonicalHash, count: 8))
        data.append(compressedPayload)
        return data
    }

    /// Returns canonical content hash for raw or compressed wavetable data.
    /// R12-9: memo of stored-bytes fingerprint -> verified canonical hash.
    /// The WTZ1 header hash is never trusted; each distinct blob is decoded
    /// once, then later lookups only fingerprint the stored bytes.
    private static var canonicalHashMemo: [UInt64: UInt64] = [:]
    private static let canonicalHashMemoLock: os_unfair_lock_t = {
        let l = os_unfair_lock_t.allocate(capacity: 1)
        l.initialize(to: os_unfair_lock())
        return l
    }()
    public static let canonicalHashDecodeCountForTesting = Atomic<Int>(0)

    static func storedBytesFingerprint(_ data: Data) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325 ^ UInt64(data.count)
        data.withUnsafeBytes { raw in
            for b in raw.bindMemory(to: UInt8.self) {
                h = (h ^ UInt64(b)) &* 0x100000001b3
            }
        }
        return h
    }

    public static func canonicalContentHash(for data: Data) -> UInt64? {
        let fp = storedBytesFingerprint(data)
        os_unfair_lock_lock(canonicalHashMemoLock)
        let memo = canonicalHashMemo[fp]
        os_unfair_lock_unlock(canonicalHashMemoLock)
        if let memo { return memo }
        canonicalHashDecodeCountForTesting.wrappingAdd(1, ordering: .relaxed)
        guard let table = deserialize(from: data) else { return nil }
        let h = table.contentHash
        os_unfair_lock_lock(canonicalHashMemoLock)
        if canonicalHashMemo.count > 256 { canonicalHashMemo.removeAll() }
        canonicalHashMemo[fp] = h
        os_unfair_lock_unlock(canonicalHashMemoLock)
        return h
    }

    public static func deserializeOrThrow(from data: Data, name: String = "User") throws -> Wavetable {
        guard !data.isEmpty else { throw WavetableError.insufficientSamples(found: 0, required: 8) }

        // 1. Check for "WTZ1" magic header
        if data.count > 16 {
            let start = data.startIndex
            var magic: UInt32 = 0
            _ = withUnsafeMutableBytes(of: &magic) { data.copyBytes(to: $0, from: start..<(start + 4)) }
            if magic == compressedMagic {
                var declaredSize: Int32 = 0
                _ = withUnsafeMutableBytes(of: &declaredSize) { data.copyBytes(to: $0, from: (start + 4)..<(start + 8)) }
                // R11-5: Check decompressed size limit BEFORE inflating!
                guard declaredSize >= 8 && declaredSize <= Int32(maxSerializedBytes) else {
                    throw WavetableError.decompressedSizeExceedsLimit(found: Int(declaredSize), max: maxSerializedBytes)
                }
                let payload = data.subdata(in: (start + 16)..<data.endIndex)
                guard !payload.isEmpty else {
                    throw WavetableError.insufficientSamples(found: 0, required: 8)
                }
                var dest = [UInt8](repeating: 0, count: Int(declaredSize) + 1)
                let decoded: Int = payload.withUnsafeBytes { srcPtr in
                    dest.withUnsafeMutableBytes { dstPtr in
                        guard let srcBase = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                              let dstBase = dstPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                            return 0
                        }
                        return compression_decode_buffer(
                            dstBase,
                            dstPtr.count,
                            srcBase,
                            srcPtr.count,
                            nil,
                            COMPRESSION_ZLIB
                        )
                    }
                }
                guard decoded == Int(declaredSize) else {
                    throw WavetableError.decompressedSizeExceedsLimit(found: decoded, max: Int(declaredSize))
                }
                let uncompressed = Data(bytes: dest, count: decoded)
                return try parseRawSerialized(uncompressed, name: name)
            }
        } else if data.count == 16 {
            let start = data.startIndex
            var magic: UInt32 = 0
            _ = withUnsafeMutableBytes(of: &magic) { data.copyBytes(to: $0, from: start..<(start + 4)) }
            if magic == compressedMagic {
                throw WavetableError.insufficientSamples(found: 0, required: 8)
            }
        }

        // 2. Legacy zlib (without magic header) or zip-bomb payload
        // Inflate into a strictly bounded buffer of size maxSerializedBytes + 1
        var dest = [UInt8](repeating: 0, count: maxSerializedBytes + 1)
        let decoded: Int = data.withUnsafeBytes { srcPtr in
            dest.withUnsafeMutableBytes { dstPtr in
                guard let srcBase = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let dstBase = dstPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    return 0
                }
                return compression_decode_buffer(
                    dstBase,
                    dstPtr.count,
                    srcBase,
                    srcPtr.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        if decoded > maxSerializedBytes {
            // Zip-bomb detected! Refuse without large memory allocation!
            throw WavetableError.decompressedSizeExceedsLimit(found: decoded, max: maxSerializedBytes)
        } else if decoded >= 8 {
            let uncompressed = Data(bytes: dest, count: decoded)
            return try parseRawSerialized(uncompressed, name: name)
        } else {
            // Not zlib compressed: raw serialized data
            guard data.count <= maxSerializedBytes else {
                throw WavetableError.decompressedSizeExceedsLimit(found: data.count, max: maxSerializedBytes)
            }
            return try parseRawSerialized(data, name: name)
        }
    }

    public static func deserialize(from data: Data, name: String = "User") -> Wavetable? {
        return try? deserializeOrThrow(from: data, name: name)
    }

    private static func parseRawSerialized(_ uncompressedData: Data, name: String) throws -> Wavetable {
        guard uncompressedData.count >= 8, uncompressedData.count <= maxSerializedBytes else {
            throw WavetableError.decompressedSizeExceedsLimit(found: uncompressedData.count, max: maxSerializedBytes)
        }
        let start = uncompressedData.startIndex
        var fCount: Int32 = 0
        var sCount: Int32 = 0
        _ = withUnsafeMutableBytes(of: &fCount) { uncompressedData.copyBytes(to: $0, from: start..<(start + 4)) }
        _ = withUnsafeMutableBytes(of: &sCount) { uncompressedData.copyBytes(to: $0, from: (start + 4)..<(start + 8)) }
        guard fCount > 0, sCount > 0, fCount <= Int32(maxFramesLimit), sCount <= Int32(maxSamplesPerFrameLimit) else {
            throw WavetableError.unsupportedAudioFormat
        }
        let totalFloats = Int(fCount) * Int(sCount)
        guard uncompressedData.count >= 8 + totalFloats * MemoryLayout<Float>.size else {
            throw WavetableError.insufficientSamples(found: uncompressedData.count, required: 8 + totalFloats * MemoryLayout<Float>.size)
        }

        var frames: [[Float]] = []
        frames.reserveCapacity(Int(fCount))
        var offset = start + 8
        let byteSpan = Int(sCount) * 4
        for _ in 0..<fCount {
            var frame = [Float](repeating: 0, count: Int(sCount))
            frame.withUnsafeMutableBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    uncompressedData.copyBytes(to: UnsafeMutableBufferPointer(start: base, count: Int(sCount)), from: offset..<(offset + byteSpan))
                }
            }
            for i in 0..<frame.count {
                let s = frame[i]
                if !s.isFinite {
                    frame[i] = 0
                } else if s > 100 {
                    frame[i] = 100
                } else if s < -100 {
                    frame[i] = -100
                }
            }
            frames.append(frame)
            offset += byteSpan
        }
        return Wavetable(name: String(name.prefix(64)), frames: frames)
    }
}

extension Data {
    public func fnv1aHash() -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in self {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return hash
    }
}

public struct WavetableCacheKey: Hashable, Sendable {
    public let contentHash: UInt64
    public let sampleRateHz: Int

    public init(contentHash: UInt64, sampleRate: Double) {
        self.contentHash = contentHash
        self.sampleRateHz = Int(sampleRate.rounded())
    }
}

/// SYNT_27 R20-4: bump allocator for LFO shapes. Chunks are allocated once and never freed; every
/// carve starts at least `headerBytes` into a chunk, so a carved pointer is never a heap-block
/// start. Off the render thread only (takes a lock).
enum ShapeArena {
    static let chunkBytes = 256 * 1024
    static let headerBytes = 64
    private struct State { var base: UnsafeMutableRawPointer? = nil; var used = 0; var cap = 0 }
    private static let state = Mutex<State>(State())
    static func carve(byteCount: Int) -> UnsafeMutableRawPointer {
        let need = (byteCount + 15) & ~15
        return state.withLock { st in
            if st.base == nil || st.used + need > st.cap {
                let cap = max(chunkBytes, headerBytes + need)
                st.base = UnsafeMutableRawPointer.allocate(byteCount: cap, alignment: 16)  // never freed
                st.used = headerBytes; st.cap = cap
#if DEBUG
                let b = Int(bitPattern: st.base!)
                chunks.withLock { $0.append(b..<(b + cap)) }
#endif
            }
            let p = st.base! + st.used
            st.used += need
            return p
        }
    }
#if DEBUG
    private static let chunks = Mutex<[Range<Int>]>([])
    /// True when `p` lies inside an arena chunk past its header (i.e. not a heap-block start).
    static func ownsInteriorForTesting(_ p: UnsafeRawPointer) -> Bool {
        let a = Int(bitPattern: p)
        return chunks.withLock { $0.contains { $0.contains(a) && a >= $0.lowerBound + headerBytes } }
    }
#endif
}

/// SYNT_16 R13-4: one immutable, immortal LFO shape (middle frame of a table).
/// Read on the render thread through a raw pointer: no ARC, no allocation.
public struct LFOShapeTable {
    public let data: UnsafePointer<Float>
    public let count: Int

    /// Off the render thread. Never freed (a few KB per compiled table), so a raw pointer
    /// held by an LFO can never dangle when the oscillator swaps tables.
    public static func makeImmortal(_ frame: [Float]) -> UnsafePointer<LFOShapeTable> {
        allocateImmortal(frame)
    }

    /// SYNT_22 R14-4 / R18-1: interned immortal shape. Equal frames share one allocation, so the
    /// (now LRU-evicting) compile cache recompiling a table does not leak a new shape each time.
    /// Growth is bounded by distinct frames. Still never freed → an LFO pointer cannot dangle.
    /// Off the render thread only (takes a lock).
    public static func interned(_ frame: [Float]) -> UnsafePointer<LFOShapeTable> {
        // SYNT_23 R19-3: key by bit pattern — a frame with NaN never compared equal to itself as
        // [Float], so it re-allocated (leaked) a shape on every compile.
        let key = frame.map(\.bitPattern)
        if let hit = internTable.withLock({ $0[key] }) { return UnsafePointer(bitPattern: hit)! }
        let p = allocateImmortal(frame)
        return internTable.withLock { t in
            if let hit = t[key] { return UnsafePointer(bitPattern: hit)! }  // lost a race; tiny leak
            t[key] = Int(bitPattern: p)
            return p
        }
    }
    private static let internTable = Mutex<[[UInt32]: Int]>([:])
    public static var internedCountForTesting: Int { internTable.withLock { $0.count } }

#if DEBUG
    /// SYNT_23 R19-2: every shape ever allocated. There is deliberately NO free path for shapes;
    /// `CompiledMipData.deinit` asserts its shape is still registered. If anyone ever adds a free,
    /// they must unregister here, which trips that assert and the Stage23 guard test.
    private static let allocatedShapes = Mutex<Set<Int>>([])
    public static func isRegisteredForTesting(_ p: UnsafePointer<LFOShapeTable>) -> Bool {
        allocatedShapes.withLock { $0.contains(Int(bitPattern: p)) }
    }
    public static var allocatedCountForTesting: Int { allocatedShapes.withLock { $0.count } }
#endif

    private static func allocateImmortal(_ frame: [Float]) -> UnsafePointer<LFOShapeTable> {
        let n = max(1, frame.count)
        // SYNT_27 R20-4: carve header + samples out of a never-freed arena. Neither pointer is the
        // start of a heap block, so there is no owning allocation to `deallocate()`: a free path
        // is impossible by design, not by convention.
        let raw = ShapeArena.carve(byteCount: MemoryLayout<LFOShapeTable>.stride + n * MemoryLayout<Float>.stride)
        let d = (raw + MemoryLayout<LFOShapeTable>.stride).bindMemory(to: Float.self, capacity: n)
        if frame.isEmpty {
            d.initialize(to: 0)
        } else {
            var peak: Float = 0
            for i in 0..<frame.count {
                let s = frame[i].isFinite ? max(-100, min(100, frame[i])) : 0
                d.advanced(by: i).initialize(to: s)
                let a = abs(s)
                if a > peak { peak = a }
            }
            // SYNT_17 R14-5: normalize to peak 1 so a quiet user table still gives a full-depth LFO.
            if peak > 1e-6 && peak.isFinite {
                for i in 0..<frame.count { d[i] /= peak }
            }
        }
        let p = raw.bindMemory(to: LFOShapeTable.self, capacity: 1)
        p.initialize(to: LFOShapeTable(data: UnsafePointer(d), count: frame.isEmpty ? 1 : frame.count))
#if DEBUG
        _ = allocatedShapes.withLock { $0.insert(Int(bitPattern: p)) }
#endif
        return UnsafePointer(p)
    }

    /// Middle frame (frame 16 of 32 for the builtins, as the SYNT_15 fixed shape).
    public static func middleFrame(of table: Wavetable) -> [Float] {
        table.frames.isEmpty ? [] : table.frames[table.frames.count / 2]
    }
}

/// SYNT_18 R15-2: plain-old-data view of a compiled table's mips, laid out
/// `[octave][frame][sample]` in one raw buffer. Read on the render thread with no ARC.
public struct FlatMipView {
    public let base: UnsafePointer<Float>
    public let octaves: Int
    public let frames: Int
    public let samplesPerFrame: Int

    @inline(__always)
    public func frame(octave: Int, index: Int) -> UnsafePointer<Float> {
        base + (octave &* frames &+ index) &* samplesPerFrame
    }
}

/// Pre-compiled mipmapped wavetable ready for allocation-free render
public final class CompiledMipData: @unchecked Sendable {
    /// SYNT_18 R15-2: owned raw copy of `mipMaps` (+ its POD view). Allocated off render in init,
    /// freed in deinit; valid as long as this object is retained (the triple-buffer slot holds a retain).
    public let flatView: UnsafeMutablePointer<FlatMipView>
    private let flatData: UnsafeMutablePointer<Float>
    /// Test hook: counts deinit (proves a table is not freed on the render thread).
    // SYNT_21 R17-4: Debug-only test hooks (the test target is built in Debug only).
#if DEBUG
    public static let deinitCountForTesting = Atomic<Int>(0)
#endif
    /// SYNT_16 R13-4: shape the wavetable LFO reads when this table is the oscillator's table.
    public let lfoShape: UnsafePointer<LFOShapeTable>
    public let wavetable: Wavetable
    public let mipMaps: [[[Float]]]
    /// Harmonics kept per mip octave (Nyquist at the top of that octave).
    public let maxHarmonics: [Int]
    /// R12-6: sample rate the mips were built for (0 = unknown).
    public let sampleRate: Double
    public init(wavetable: Wavetable, mipMaps: [[[Float]]], maxHarmonics: [Int], sampleRate: Double = 0) {
        self.sampleRate = sampleRate
        self.wavetable = wavetable
        self.mipMaps = mipMaps
        self.maxHarmonics = maxHarmonics
        self.lfoShape = LFOShapeTable.interned(LFOShapeTable.middleFrame(of: wavetable))
        let octs = mipMaps.count
        let frms = mipMaps.first?.count ?? 0
        let spf = mipMaps.first?.first?.count ?? 0
        let total = max(1, octs * frms * spf)
        let d = UnsafeMutablePointer<Float>.allocate(capacity: total)
        d.initialize(repeating: 0, count: total)
        for o in 0..<octs {
            for f in 0..<min(frms, mipMaps[o].count) {
                let src = mipMaps[o][f]
                let n = min(spf, src.count)
                src.withUnsafeBufferPointer { b in
                    if let a = b.baseAddress { (d + (o * frms + f) * spf).update(from: a, count: n) }
                }
            }
        }
        self.flatData = d
        let v = UnsafeMutablePointer<FlatMipView>.allocate(capacity: 1)
        v.initialize(to: FlatMipView(base: UnsafePointer(d), octaves: (frms > 0 && spf > 0) ? octs : 0,
                                     frames: frms, samplesPerFrame: spf))
        self.flatView = v
    }

    /// SYNT_23 R19-2: must NOT free `lfoShape` — shapes are immortal and shared (interned); an
    /// LFO's raw `tablePtr`/`prevTablePtr` may still point at it after this table is gone.
    deinit {
#if DEBUG
        assert(LFOShapeTable.isRegisteredForTesting(lfoShape), "LFO shape must outlive its table")
        Self.deinitCountForTesting.wrappingAdd(1, ordering: .relaxed)
#endif
        #if DEBUG
        if let hook = CompiledMipData.onDeinitForTesting { hook() }
        #endif
        flatView.deinitialize(count: 1)
        flatView.deallocate()
        flatData.deallocate()
    }

    /// Test hook run inside deinit (e.g. records whether it ran on the simulated render thread).
    // SYNT_20 audit P3-10: test hooks exist only in Debug builds.
    #if DEBUG
    nonisolated(unsafe) public static var onDeinitForTesting: (() -> Void)?
    #endif
}

/// Band-limited wavetable oscillator with mip-mapping
public final class WavetableOscillator {

    // MARK: - Properties

    /// Morph position target 0…1 (UI / preset writes here).
    public var targetFramePosition: Float = 0.0 {
        didSet {
            targetFramePosition = max(0, min(1, targetFramePosition))
        }
    }

    /// Smoothed morph position used for rendering (audio thread advances this).
    private(set) var framePosition: Float = 0.0

    /// Kept for API compatibility; **not** applied in `generateSample` (avoid double volume).
    public var volume: Float = 1.0
    public var octave: Int = 0
    public var detune: Float = 0.0  // cents

    /// One-pole toward targetFramePosition per sample (~5 ms @ 44.1 kHz).
    public var morphSmoothingCoeff: Float = 0.002

    public private(set) var currentWavetable: Wavetable?
    public private(set) var currentBuiltinIndex: Int?
    public private(set) var activeCompiled: CompiledMipData?
    /// SYNT_16 R13-6: times loadBuiltin(5) saw a user table with no compiled mips.
    public var userTableWithoutMipsCountForTesting = 0
    /// SYNT_16 R13-4: bit pattern of `activeCompiled.lfoShape` (0 = none). One word, so a
    /// main-thread table swap is never seen torn by the render-side LFO snapshot.
    public let lfoShapeBits = Atomic<Int>(0)
    /// SYNT_17 R14-3: bit pattern of the immortal built-in set for `mipSampleRate`.
    /// Written on main (init / setSampleRate), read lock-free by `loadBuiltin` (may run on render).
    private let builtinSetBits = Atomic<Int>(0)

    // Triple buffer for RT lock-free handoff (Chen's wait-free 3-buffer algorithm)
    private static let hasNewDataFlag: Int = 0x80
    private let sharedBank = Atomic<Int>(0)
    private var writeBank: Int = 1
    private var readBank: Int = 2
    private let slots: UnsafeMutablePointer<Unmanaged<CompiledMipData>?>
    /// SYNT_18 R15-2: POD view per slot (same index as `slots`); the render path reads only this.
    private let viewSlots: UnsafeMutablePointer<UnsafePointer<FlatMipView>?>
    /// SYNT_20 P2-4: generation tag per bank, written under `writeLock` before the bank is shared.
    /// `Self.mainGeneration` = a main-originated load (always wins); otherwise the render generation
    /// of the `loadBuiltinRT` that `syncFromRenderMain` mirrors.
    private let bankGeneration: UnsafeMutablePointer<Int>
    static let mainGeneration = Int.max
    /// SYNT_20 P2-6: morph position captured at main publish time; render adopts it on pull
    /// (same value the old main-side `framePosition = targetFramePosition` wrote).
    private let bankResetFrame: UnsafeMutablePointer<Float>
    /// Render-owned: bumps on every `loadBuiltinRT`.
    private var rtLoadGeneration = 0
    private let writeLock: os_unfair_lock_t

    private let tableSize: Int = 2048
    private let numOctaves: Int = 11  // C0 to C10
    /// Mips are built for the live engine rate. Must match AudioEngine.
    private var mipSampleRate: Double = 44100.0

    // MARK: - Built-in Wavetables & Cache

    public static let compileCountForTesting = Atomic<Int>(0)

    private static let cacheLock: os_unfair_lock_t = {
        let lock = os_unfair_lock_t.allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        return lock
    }()
    /// SYNT_17 R14-3: counts every `cacheLock` acquisition (tests prove render paths never take it).
    public static let cacheLockCountForTesting = Atomic<Int>(0)
    @inline(__always) static func lockCache() {
        cacheLockCountForTesting.add(1, ordering: .relaxed)
        os_unfair_lock_lock(cacheLock)
    }
    /// Test hook: runs `body` while holding `cacheLock` (proves render paths do not wait on it).
    public static func withCacheLockHeldForTesting(_ body: () -> Void) {
        os_unfair_lock_lock(cacheLock)
        defer { os_unfair_lock_unlock(cacheLock) }
        body()
    }
    private static var compiledCache: [WavetableCacheKey: CompiledMipData] = [:]
    /// SYNT_21 R15-6/7: LRU order of `compiledCache` (oldest first); the cache is bounded.
    /// Eviction only drops the cache's own reference: the oscillator slots and the R16-1 retired
    /// list retain what render may still read, so an evicted table lives until those release it.
    private static var compiledCacheOrder: [WavetableCacheKey] = []
    public static let compiledCacheLimit = 16

    /// cacheLock held. Returns evicted entries so the caller releases them after unlocking.
    private static func insertCachedLocked(_ compiled: CompiledMipData, for key: WavetableCacheKey) -> [CompiledMipData] {
        compiledCache[key] = compiled
        touchCachedLocked(key)
        var evicted: [CompiledMipData] = []
        while compiledCacheOrder.count > compiledCacheLimit {
            let old = compiledCacheOrder.removeFirst()
            if let e = compiledCache.removeValue(forKey: old) { evicted.append(e) }
        }
        return evicted
    }
    private static func touchCachedLocked(_ key: WavetableCacheKey) {
        if let i = compiledCacheOrder.firstIndex(of: key) { compiledCacheOrder.remove(at: i) }
        compiledCacheOrder.append(key)
    }
    /// SYNT_17 R14-3: per sample rate, an immortal array of the 5 built-in tables (retained forever,
    /// never freed or mutated after publish). Main-thread built; render reads it lock-free.
    private static var builtinSets: [Int: UnsafeMutablePointer<Unmanaged<CompiledMipData>>] = [:]

    /// Main / setup thread only. Compiles (or reuses) all built-in tables for `sampleRate`.
    static func builtinSet(for sampleRate: Double) -> UnsafeMutablePointer<Unmanaged<CompiledMipData>> {
        let hz = Int(sampleRate.rounded())
        lockCache()
        if let set = builtinSets[hz] {
            // Keep the keyed cache view consistent after clearCacheForTesting.
            for i in 0..<basicWavetables.count {
                let key = BuiltinCacheKey(index: i, sampleRate: sampleRate)
                if precompiledBuiltins[key] == nil { precompiledBuiltins[key] = set[i].takeUnretainedValue() }
            }
            os_unfair_lock_unlock(cacheLock)
            return set
        }
        os_unfair_lock_unlock(cacheLock)
        let n = basicWavetables.count
        let set = UnsafeMutablePointer<Unmanaged<CompiledMipData>>.allocate(capacity: n)
        for i in 0..<n {
            let key = BuiltinCacheKey(index: i, sampleRate: sampleRate)
            lockCache()
            let existing = precompiledBuiltins[key]
            os_unfair_lock_unlock(cacheLock)
            let compiled = existing ?? compile(wavetable: basicWavetables[i], sampleRate: sampleRate)
            if existing == nil {
                lockCache()
                precompiledBuiltins[key] = compiled
                os_unfair_lock_unlock(cacheLock)
            }
            (set + i).initialize(to: Unmanaged.passRetained(compiled))
        }
        lockCache()
        defer { os_unfair_lock_unlock(cacheLock) }
        if let raced = builtinSets[hz] { return raced }   // leak the duplicate (immortal by design, rare)
        builtinSets[hz] = set
        return set
    }
    private static var inProgressKeys = Set<WavetableCacheKey>()

    public static func getCachedCompiled(for key: WavetableCacheKey) -> CompiledMipData? {
        lockCache()
        defer { os_unfair_lock_unlock(cacheLock) }
        if compiledCache[key] != nil { touchCachedLocked(key) }
        return compiledCache[key]
    }

    public static func setCachedCompiled(_ compiled: CompiledMipData, for key: WavetableCacheKey) {
        lockCache()
        let evicted = insertCachedLocked(compiled, for: key)
        inProgressKeys.remove(key)
        os_unfair_lock_unlock(cacheLock)
        withExtendedLifetime(evicted) {}   // released here, outside the lock
    }

    public static func compileUserWavetableAsyncIfNeeded(
        data: Data,
        name: String,
        sampleRate: Double,
        completion: (@Sendable (CompiledMipData) -> Void)? = nil
    ) -> CompiledMipData? {
        let contentHash = Wavetable.canonicalContentHash(for: data) ?? data.fnv1aHash()
        let key = WavetableCacheKey(contentHash: contentHash, sampleRate: sampleRate)
        lockCache()
        if let cached = compiledCache[key] {
            touchCachedLocked(key)
            os_unfair_lock_unlock(cacheLock)
            return cached
        }
        if inProgressKeys.contains(key) {
            os_unfair_lock_unlock(cacheLock)
            return nil
        }
        inProgressKeys.insert(key)
        os_unfair_lock_unlock(cacheLock)

        DispatchQueue.global(qos: .userInitiated).async {
            guard let table = Wavetable.deserialize(from: data, name: name) else {
                lockCache()
                inProgressKeys.remove(key)
                os_unfair_lock_unlock(cacheLock)
                return
            }
            let compiled = compile(wavetable: table, sampleRate: sampleRate)
            lockCache()
            let evicted = insertCachedLocked(compiled, for: key)
            inProgressKeys.remove(key)
            os_unfair_lock_unlock(cacheLock)
            withExtendedLifetime(evicted) {}
            completion?(compiled)
        }
        return nil
    }

    public static func clearCacheForTesting() {
        lockCache()
        defer { os_unfair_lock_unlock(cacheLock) }
        compiledCache.removeAll()
        compiledCacheOrder.removeAll()
        inProgressKeys.removeAll()
        precompiledBuiltins.removeAll()
    }

    public static var userWavetable: Wavetable?
    public static var userCompiledWavetable: CompiledMipData?
    public struct BuiltinCacheKey: Hashable, Sendable {
        public let index: Int
        public let sampleRateHz: Int
        public init(index: Int, sampleRate: Double) {
            self.index = index
            self.sampleRateHz = Int(sampleRate.rounded())
        }
    }
    public static var precompiledBuiltins: [BuiltinCacheKey: CompiledMipData] = [:]

    public static let basicWavetables: [Wavetable] = {
        var tables: [Wavetable] = []
        tables.append(generateBasicShapes())
        tables.append(generateAnalogWaves())
        tables.append(generateDigitalWaves())
        tables.append(generatePWMWaves())
        tables.append(generateFormantWaves())
        return tables
    }()

    // MARK: - Audio File Parsing & User Wavetables

    /// Robust conditioning for imported frames: NaN/Inf rejection, seamless loop crossfade, DC removal, and peak normalization.
    public static func cleanAndConditionFrame(_ raw: [Float], seamCrossfadeLength: Int = 32) -> [Float] {
        guard !raw.isEmpty else { return raw }
        var frame = [Float](repeating: 0, count: raw.count)

        // 1. Clean / reject NaN and Inf
        for i in 0..<raw.count {
            let s = raw[i]
            frame[i] = (s.isNaN || s.isInfinite) ? 0.0 : s
        }

        // 2. Loop seam smoothing: eliminate click at frame boundary (connect last sample smoothly to first)
        let count = frame.count
        let seamK = min(seamCrossfadeLength, count / 4)
        if seamK > 1 {
            let diff = frame[0] - frame[count - 1]
            for i in 0..<seamK {
                let idx = count - seamK + i
                // Half-cosine ramp from 0 to 1 over the last seamK samples
                let t = 0.5 * (1.0 - cos(Float.pi * Float(i + 1) / Float(seamK)))
                frame[idx] += diff * t
            }
        }

        // 3. DC removal (performed after seam smoothing so the final frame has exactly zero mean)
        var mean: Float = 0
        vDSP_meanv(frame, 1, &mean, vDSP_Length(frame.count))
        var negMean = -mean
        vDSP_vsadd(frame, 1, &negMean, &frame, 1, vDSP_Length(frame.count))

        // 4. Peak normalization
        return normalizePeak(frame)
    }

    /// Parses a standard PCM / Float32 WAV or AIFF file (Serum format: 2048 samples per frame, up to maxFrames).
    public static func parseAudioFile(url: URL, samplesPerFrame: Int = 2048, maxFrames: Int = 64) throws -> Wavetable {
        let safeSPF = max(1, min(Wavetable.maxSamplesPerFrameLimit, samplesPerFrame))
        let safeMaxFrames = max(1, min(Wavetable.maxFramesLimit, maxFrames))
        if let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) {
            if values.isRegularFile == false {
                throw WavetableError.unsupportedAudioFormat
            }
            if let fileSize = values.fileSize, fileSize > 64 * 1024 * 1024 {
                throw WavetableError.fileTooLarge
            }
        }
        let file = try AVAudioFile(forReading: url)
        let processingFormat = file.processingFormat
        let channelCount = Int(processingFormat.channelCount)
        guard channelCount >= 1 && channelCount <= 16 else {
            throw WavetableError.unsupportedAudioFormat
        }
        let length = file.length

        // Guard against negative or > 2^32 frames
        guard length > 0, length <= Int64(UInt32.max) else {
            throw WavetableError.fileTooLarge
        }
        guard length >= Int64(safeSPF) else {
            throw WavetableError.insufficientSamples(found: Int(length), required: safeSPF)
        }
        let framesToRead = min(AVAudioFrameCount(length), AVAudioFrameCount(safeSPF * safeMaxFrames))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: processingFormat, frameCapacity: framesToRead) else {
            throw WavetableError.bufferCreationFailed
        }
        try file.read(into: buffer, frameCount: framesToRead)
        guard let channelData = buffer.floatChannelData else {
            throw WavetableError.unsupportedAudioFormat
        }

        let totalRead = Int(buffer.frameLength)
        let numFrames = min(safeMaxFrames, totalRead / safeSPF)
        guard numFrames > 0 else {
            throw WavetableError.insufficientSamples(found: totalRead, required: safeSPF)
        }

        let invChannels = 1.0 / Float(channelCount)
        var frames: [[Float]] = []
        frames.reserveCapacity(numFrames)
        for f in 0..<numFrames {
            let offset = f * safeSPF
            var rawFrame = [Float](repeating: 0, count: safeSPF)
            if channelCount == 1 {
                let ch0 = channelData[0]
                for i in 0..<safeSPF {
                    let s = ch0[offset + i]
                    rawFrame[i] = (s.isNaN || s.isInfinite) ? 0.0 : s
                }
            } else {
                // Downmix all channels (handles stereo, quad, 5.1, >2 channels)
                for i in 0..<safeSPF {
                    var sum: Float = 0
                    for ch in 0..<channelCount {
                        let s = channelData[ch][offset + i]
                        if !s.isNaN && !s.isInfinite {
                            sum += s
                        }
                    }
                    rawFrame[i] = sum * invChannels
                }
            }
            frames.append(cleanAndConditionFrame(rawFrame))
        }
        let rawName = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = String(rawName.prefix(64))
        return Wavetable(name: baseName.isEmpty ? "User" : baseName, frames: frames)
    }

    /// Slices raw PCM buffer into N frames (default 2048 samples per frame, up to maxFrames), and normalizes each frame.
    public static func importAudioBuffer(
        samples: [Float],
        samplesPerFrame: Int = 2048,
        maxFrames: Int = 64,
        name: String = "Imported"
    ) throws -> Wavetable {
        let totalSamples = samples.count
        guard totalSamples >= samplesPerFrame else {
            throw WavetableError.insufficientSamples(found: totalSamples, required: samplesPerFrame)
        }
        let numFrames = min(maxFrames, totalSamples / samplesPerFrame)
        guard numFrames > 0 else {
            throw WavetableError.insufficientSamples(found: totalSamples, required: samplesPerFrame)
        }
        var frames: [[Float]] = []
        frames.reserveCapacity(numFrames)
        for f in 0..<numFrames {
            let offset = f * samplesPerFrame
            var rawFrame = [Float](repeating: 0, count: samplesPerFrame)
            for i in 0..<samplesPerFrame {
                rawFrame[i] = samples[offset + i]
            }
            frames.append(cleanAndConditionFrame(rawFrame))
        }
        return Wavetable(name: name, frames: frames)
    }

    /// Compiles a wavetable with all band-limited mipmaps outside of the render thread.
    public static func compile(wavetable: Wavetable, sampleRate: Double = 44100.0) -> CompiledMipData {
        compileCountForTesting.wrappingAdd(1, ordering: .relaxed)
        let maps = buildMipMaps(from: wavetable, sampleRate: sampleRate)
        return CompiledMipData(
            wavetable: wavetable,
            mipMaps: maps,
            maxHarmonics: mipMaxHarmonics(count: maps.count, sampleRate: sampleRate),
            sampleRate: sampleRate
        )
    }

    /// Nyquist at the TOP of octave i (f in [20·2^i, 20·2^{i+1})),
    /// so a note at the bright end cannot alias.
    public static func maxHarmonic(forOctave octave: Int, sampleRate: Double = 44100.0) -> Int {
        let nyquist = sampleRate * 0.5
        let fHigh = 20.0 * pow(2.0, Double(octave + 1))
        return max(1, Int(floor(nyquist / fHigh)))
    }

    /// Partials kept per mip octave: Nyquist at the TOP of octave i
    /// (f in [20·2^i, 20·2^{i+1})), so a note at the bright end cannot alias.
    public static func mipMaxHarmonics(count: Int = 11, sampleRate: Double = 44100.0) -> [Int] {
        return (0..<count).map { maxHarmonic(forOctave: $0, sampleRate: sampleRate) }
    }

    /// Precomputes mipmap tables for all 11 octave ranges.
    public static func buildMipMaps(from wavetable: Wavetable, sampleRate: Double = 44100.0) -> [[[Float]]] {
        var maps: [[[Float]]] = []
        let numOctaves = 11
        let harmonics = mipMaxHarmonics(count: numOctaves, sampleRate: sampleRate)
        for octave in 0..<numOctaves {
            let maxHarm = harmonics[octave]
            var octaveFrames: [[Float]] = []
            for frame in wavetable.frames {
                octaveFrames.append(applyFFTBandLimitStatic(frame, maxHarmonic: maxHarm))
            }
            maps.append(octaveFrames)
        }
        return maps
    }

    /// Instance-specific user wavetable (R11-4: isolated per oscillator / AU instance, not shared static)
    public var instanceUserWavetable: Wavetable?
    /// SYNT_20 P2-5: the user table and its retire list live behind one main-side lock (render
    /// never takes it — render reads only `userCompiledBits`/`rtUserAck`), so loads from a
    /// background import task cannot race the timer-driven drain.
    private struct UserTableState {
        var compiled: CompiledMipData?
        var retired: [CompiledMipData] = []
    }
    private let userTableState = Mutex(UserTableState())
    public var instanceUserCompiled: CompiledMipData? {
        get { userTableState.withLock { $0.compiled } }
        set {
            // SYNT_19 R16-1: publish the new table first, then retire the old one. A retired table
            // is released only once render's ack no longer names it — hazard-pointer protocol
            // with `rtUserAck` (both sides seq-cst), not "one swap".
            let dropped: [CompiledMipData] = userTableState.withLock { state in
                let old = state.compiled
                state.compiled = newValue
                userCompiledBits.store(newValue.map { Int(bitPattern: Unmanaged.passUnretained($0).toOpaque()) } ?? 0,
                                       ordering: .sequentiallyConsistent)
                if let old, old !== newValue { state.retired.append(old) }
                return Self.drainLocked(&state, ack: rtUserAck.load(ordering: .sequentiallyConsistent))
            }
            _ = dropped  // released here, outside the lock
        }
    }
    /// SYNT_19 R16-1: the user `CompiledMipData` as an unretained POD word for render.
    private let userCompiledBits = Atomic<Int>(0)
    /// SYNT_19 R16-1: render's ack — the user table `rtView` currently points into (0 = none).
    public let rtUserAck = Atomic<Int>(0)
#if DEBUG
    public var retiredUserTableCountForTesting: Int { userTableState.withLock { $0.retired.count } }
#endif

    /// SYNT_19 R16-1: releases retired user tables render is not using. Any non-render thread.
    public func drainRetiredUserTablesMain() {
        let dropped: [CompiledMipData] = userTableState.withLock { state in
            guard !state.retired.isEmpty else { return [] }
            return Self.drainLocked(&state, ack: rtUserAck.load(ordering: .sequentiallyConsistent))
        }
        _ = dropped
    }
    private static func drainLocked(_ state: inout UserTableState, ack: Int) -> [CompiledMipData] {
        var dropped: [CompiledMipData] = []
        state.retired.removeAll { table in
            let free = Int(bitPattern: Unmanaged.passUnretained(table).toOpaque()) != ack
            if free { dropped.append(table) }
            return free
        }
        return dropped
    }
    /// Render-owned override (set by `loadBuiltinRT`, cleared when main publishes again).
    private var rtView: UnsafePointer<FlatMipView>?
    /// Render switch main has not yet mirrored into `activeCompiled`: `(generation << 3) | (index + 1)`,
    /// 0 = none. One word, so main never pairs an index with another switch's generation.
    private let rtPending = Atomic<Int>(0)
    /// Index loaded on render that main has not yet mirrored (-1 = none).
    public var rtPendingIndex: PendingIndexProbe { PendingIndexProbe(owner: self) }
    public struct PendingIndexProbe {
        let owner: WavetableOscillator
        public func load(ordering: AtomicLoadOrdering) -> Int {
            (owner.rtPending.load(ordering: .acquiring) & 0x7) - 1
        }
    }
    /// Times `publishCompiled` took `writeLock` (test probe for "no lock on render").
    #if DEBUG
    public static let publishLockCountForTesting = Atomic<Int>(0)
    #endif

    /// Loads wavetable frames from an audio file, compiles mipmaps, and sets it as the active user table.
    public func loadFromAudioFile(url: URL) throws {
        let table = try Self.parseAudioFile(url: url)
        let key = WavetableCacheKey(contentHash: table.contentHash, sampleRate: mipSampleRate)
        let compiled: CompiledMipData
        if let cached = Self.getCachedCompiled(for: key) {
            compiled = cached
        } else {
            compiled = Self.compile(wavetable: table, sampleRate: mipSampleRate)
            Self.setCachedCompiled(compiled, for: key)
        }
        instanceUserWavetable = table
        instanceUserCompiled = compiled
        Self.userWavetable = table
        Self.userCompiledWavetable = compiled
        loadCompiledWavetable(compiled)
    }

    // MARK: - Initialization

    public init() {
        writeLock = .allocate(capacity: 1)
        writeLock.initialize(to: os_unfair_lock())
        slots = .allocate(capacity: 3)
        slots.initialize(repeating: nil, count: 3)
        viewSlots = .allocate(capacity: 3)
        viewSlots.initialize(repeating: nil, count: 3)
        bankGeneration = .allocate(capacity: 3)
        bankGeneration.initialize(repeating: Self.mainGeneration, count: 3)
        bankResetFrame = .allocate(capacity: 3)
        bankResetFrame.initialize(repeating: 0, count: 3)
        builtinSetBits.store(Int(bitPattern: Self.builtinSet(for: mipSampleRate)), ordering: .releasing)
        loadBuiltin(index: 0)
    }

    deinit {
        for i in 0..<3 {
            slots[i]?.release()
        }
        slots.deinitialize(count: 3)
        slots.deallocate()
        viewSlots.deinitialize(count: 3)
        viewSlots.deallocate()
        bankGeneration.deinitialize(count: 3)
        bankGeneration.deallocate()
        bankResetFrame.deinitialize(count: 3)
        bankResetFrame.deallocate()
        writeLock.deinitialize(count: 1)
        writeLock.deallocate()
    }

    // MARK: - Wavetable Loading

    public func loadCompiledWavetable(_ compiled: CompiledMipData) {
        loadCompiledWavetable(compiled, generation: Self.mainGeneration)
    }

    /// SYNT_20 P2-6: main never writes `framePosition`; render resets the morph when it adopts a
    /// main-originated publish. A mirror of a render switch (`generation` < main) leaves the
    /// LFO shape and morph to render, which already set them in `loadBuiltinRT`.
    private func loadCompiledWavetable(_ compiled: CompiledMipData, generation: Int) {
        currentWavetable = compiled.wavetable
        activeCompiled = compiled
        if generation == Self.mainGeneration {
            lfoShapeBits.store(Int(bitPattern: compiled.lfoShape), ordering: .releasing)
        }
        publishCompiled(compiled, generation: generation)
    }

    private func publishCompiled(_ compiled: CompiledMipData, generation: Int) {
        #if DEBUG
        Self.publishLockCountForTesting.add(1, ordering: .relaxed)
        #endif
        os_unfair_lock_lock(writeLock)
        let newRef = Unmanaged.passRetained(compiled)
        let oldRef = slots[writeBank]
        slots[writeBank] = newRef
        viewSlots[writeBank] = UnsafePointer(compiled.flatView)
        bankGeneration[writeBank] = generation
        bankResetFrame[writeBank] = targetFramePosition
        let previousShared = sharedBank.exchange(writeBank | Self.hasNewDataFlag, ordering: .acquiringAndReleasing)
        writeBank = previousShared & 0x03
        os_unfair_lock_unlock(writeLock)

        oldRef?.release()
    }

    /// SYNT_24 Stage 2: render-owned frame-split cache for `sampleMorphedFlat` (count -1 = empty).
    private var fmCachePosBits: UInt32 = 0
    private var fmCacheCount: Int = -1
    private var fmCacheIdx1 = 0
    private var fmCacheIdx2 = 0
    private var fmCacheFrac: Float = 0

    /// SYNT_25 R21-2: cached frame split (render-owned). Same arithmetic as the pre-SYNT_24 inline code.
    @inline(__always)
    private func frameSplit(_ position: Float, _ frameCount: Int) -> (Int, Int, Float) {
        let safePos: Float = position.isFinite ? max(0, min(1, position)) : 0
        if safePos.bitPattern != fmCachePosBits || frameCount != fmCacheCount {
            let framePos = safePos * Float(max(0, frameCount - 1))
            let i1 = max(0, min(frameCount - 1, Int(framePos)))
            fmCacheIdx1 = i1
            fmCacheIdx2 = min(i1 + 1, frameCount - 1)
            fmCacheFrac = framePos - Float(i1)
            fmCachePosBits = safePos.bitPattern
            fmCacheCount = frameCount
        }
        return (fmCacheIdx1, fmCacheIdx2, fmCacheFrac)
    }

    #if DEBUG
    func frameSplitForTesting(position: Float, frameCount: Int) -> (Int, Int, Float) {
        frameSplit(position, frameCount)
    }
    #endif

    // SYNT_25 R21-1: attribute back on the function (SYNT_24 had displaced it onto a stored var).
    @inline(__always)
    public func pullNewWavetableRT() {
        if (sharedBank.load(ordering: .acquiring) & Self.hasNewDataFlag) != 0 {
            let previousShared = sharedBank.exchange(readBank, ordering: .acquiringAndReleasing)
            readBank = previousShared & 0x03
            let generation = bankGeneration[readBank]
            // SYNT_20 P2-4: a mirror of an older render switch must not override a newer one.
            guard generation >= rtLoadGeneration else { return }
            rtView = nil
            rtUserAck.store(0, ordering: .releasing)  // per publish, not per sample
            if generation == Self.mainGeneration { framePosition = bankResetFrame[readBank] }
        }
    }

    /// SYNT_18 R15-1: render-thread table switch. No lock, no allocation, no retain/release:
    /// built-ins come from the immortal per-rate set, the user table from POD words kept alive
    /// on main. Main mirrors the choice into `activeCompiled` later via `syncFromRenderMain()`.
    public func loadBuiltinRT(index: Int) {
        pullNewWavetableRT()  // an older main publish must not override this newer choice
        var view: UnsafePointer<FlatMipView>?
        var lfoBits = 0
        var effective = index
        var userBits = 0
        if index == 5 {
            // SYNT_19 R16-1 hazard pointer: ack, then confirm main has not swapped meanwhile.
            userBits = userCompiledBits.load(ordering: .sequentiallyConsistent)
            while true {
                rtUserAck.store(userBits, ordering: .sequentiallyConsistent)
                let again = userCompiledBits.load(ordering: .sequentiallyConsistent)
                if again == userBits { break }
                userBits = again
            }
        } else {
            rtUserAck.store(0, ordering: .releasing)
        }
        if index == 5, let raw = UnsafeRawPointer(bitPattern: userBits) {
            Unmanaged<CompiledMipData>.fromOpaque(raw)._withUnsafeGuaranteedRef { c in
                view = UnsafePointer(c.flatView)
                lfoBits = Int(bitPattern: c.lfoShape)
            }
        } else {
            if index == 5 { effective = 0 }
            let i = max(0, min(Self.basicWavetables.count - 1, effective))
            guard let set = UnsafeMutablePointer<Unmanaged<CompiledMipData>>(bitPattern: builtinSetBits.load(ordering: .acquiring)) else { return }
            set[i]._withUnsafeGuaranteedRef { c in
                view = UnsafePointer(c.flatView)
                lfoBits = Int(bitPattern: c.lfoShape)
            }
        }
        rtView = view
        lfoShapeBits.store(lfoBits, ordering: .releasing)
        framePosition = targetFramePosition
        rtLoadGeneration &+= 1
        let clampedIndex = max(0, min(5, index))
        rtPending.store((rtLoadGeneration << 3) | (clampedIndex + 1), ordering: .releasing)
    }

    /// SYNT_18 R15-1: main-thread follow-up for a render-side `loadBuiltinRT`. Takes over the
    /// retain/release (and the lock) off the render thread.
    public func syncFromRenderMain() {
        defer { drainRetiredUserTablesMain() }
        let packed = rtPending.exchange(0, ordering: .acquiringAndReleasing)
        guard packed != 0 else { return }
#if DEBUG
        afterTakeForTesting?()
#endif
        loadBuiltin(index: (packed & 0x7) - 1, generation: packed >> 3)
    }
    /// Test probe: runs between taking the pending render switch and publishing its mirror.
#if DEBUG
    var afterTakeForTesting: (() -> Void)?
#endif

    public func loadWavetable(_ wavetable: Wavetable) {
        currentWavetable = wavetable
        currentBuiltinIndex = nil
        instanceUserWavetable = wavetable
        let key = WavetableCacheKey(contentHash: wavetable.contentHash, sampleRate: mipSampleRate)
        let compiled: CompiledMipData
        if let cached = Self.getCachedCompiled(for: key) {
            compiled = cached
        } else {
            compiled = Self.compile(wavetable: wavetable, sampleRate: mipSampleRate)
            Self.setCachedCompiled(compiled, for: key)
        }
        instanceUserCompiled = compiled
        loadCompiledWavetable(compiled)
    }

    /// Rebuild mip tables for a new Nyquist. Not safe on the render thread.
    public func setSampleRate(_ rate: Double) {
        // SYNT_19 R16-2: adopt a render-side table switch first, so the rebuild below uses the
        // table render is actually playing, not a stale `currentBuiltinIndex`.
        syncFromRenderMain()
        let rate = max(8_000, rate)
        let changed = abs(rate - mipSampleRate) > 0.5
        mipSampleRate = rate
        morphSmoothingCoeff = Float(88.2 / rate)
        guard changed else { return }
        // SYNT_17 R14-3: all built-ins for the new rate are ready before anything can look them up.
        builtinSetBits.store(Int(bitPattern: Self.builtinSet(for: rate)), ordering: .releasing)
        if currentBuiltinIndex == 5, let userTable = instanceUserWavetable ?? instanceUserCompiled?.wavetable {
            // R12-6: user table must be rebuilt for the new Nyquist (cache keyed by SR).
            loadWavetable(userTable)
            currentBuiltinIndex = 5
        } else if let idx = currentBuiltinIndex {
            loadBuiltin(index: idx)
        } else if let currentWavetable {
            loadWavetable(currentWavetable)
        }
    }

    public func loadBuiltin(index: Int) {
        loadBuiltin(index: index, generation: Self.mainGeneration)
    }

    private func loadBuiltin(index: Int, generation: Int) {
        currentBuiltinIndex = index
        if index == 5 {
            // R12-7: per-instance only; the statics are UI-display mirrors and
            // must never feed another engine's audio.
            if let userCompiled = instanceUserCompiled {
                currentWavetable = userCompiled.wavetable
                loadCompiledWavetable(userCompiled, generation: generation)
            } else {
                // SYNT_16 R13-6: never compile mips here (reachable from render via
                // applyPresetDSP). `loadWavetable` always sets `instanceUserCompiled`, so a
                // table without compiled mips cannot exist; fall back to builtin 0 instead.
                if instanceUserWavetable != nil { userTableWithoutMipsCountForTesting += 1 }
                loadBuiltin(index: 0, generation: generation)
            }
            return
        }
        let i = max(0, min(Self.basicWavetables.count - 1, index))
        let table = Self.basicWavetables[i]
        currentWavetable = table
        // SYNT_17 R14-3: lock-free lookup in the immortal set prepared on main for this rate.
        // Never takes `cacheLock`, never compiles (also the R13-6 fallback from index 5).
        let bits = builtinSetBits.load(ordering: .acquiring)
        guard let set = UnsafeMutablePointer<Unmanaged<CompiledMipData>>(bitPattern: bits) else { return }
        loadCompiledWavetable(set[i].takeUnretainedValue(), generation: generation)
    }


    public func applyFFTBandLimit(_ source: [Float], maxHarmonic: Int) -> [Float] {
        Self.applyFFTBandLimitStatic(source, maxHarmonic: maxHarmonic)
    }

    /// Zero spectral bins above `maxHarmonic` on the **existing** frame, then IFFT.
    /// Does **not** resynthesize a generic saw series.
    public static func applyFFTBandLimitStatic(_ source: [Float], maxHarmonic: Int) -> [Float] {
        let n = source.count
        guard n > 2 else { return source }

        let nyquistBin = n / 2
        let maxH = max(1, min(maxHarmonic, nyquistBin - 1))

        // Already full-band enough — only normalize.
        if maxH >= nyquistBin - 1 {
            return Self.normalizePeak(source)
        }

        // Power-of-two complex FFT (clear bin layout, load-time only).
        if n > 0 && (n & (n - 1)) == 0 {
            return bandLimitWithComplexFFTStatic(source, maxHarmonic: maxH)
        }

        return bandLimitWithDFTStatic(source, maxHarmonic: maxH)
    }

    /// Full complex FFT band-limit: keep bins 0...maxH and conjugate mirrors, zero the rest.
    private static func bandLimitWithComplexFFTStatic(_ source: [Float], maxHarmonic: Int) -> [Float] {
        let n = source.count
        let log2n = vDSP_Length(log2(Double(n)))
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return bandLimitWithDFTStatic(source, maxHarmonic: maxHarmonic)
        }
        defer { vDSP_destroy_fftsetup(setup) }

        var real = source
        var imag = [Float](repeating: 0, count: n)

        real.withUnsafeMutableBufferPointer { rBuf in
            imag.withUnsafeMutableBufferPointer { iBuf in
                var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                vDSP_fft_zip(setup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))

                // Keep DC..maxH and n-maxH..n-1 (conjugate side); zero middle bins.
                let lo = maxHarmonic + 1
                let hi = n - maxHarmonic // exclusive end of zero region start.. 
                if lo < hi {
                    for k in lo..<hi {
                        rBuf[k] = 0
                        iBuf[k] = 0
                    }
                }

                vDSP_fft_zip(setup, &split, 1, log2n, FFTDirection(kFFTDirection_Inverse))
            }
        }

        var scale = 1.0 / Float(n)
        vDSP_vsmul(real, 1, &scale, &real, 1, vDSP_Length(n))
        return Self.normalizePeak(real)
    }

    /// Portable DFT band-limit (non power-of-two fallback).
    private static func bandLimitWithDFTStatic(_ source: [Float], maxHarmonic: Int) -> [Float] {
        let n = source.count
        let maxH = max(1, min(maxHarmonic, n / 2 - 1))
        let twoPiOverN = 2.0 * Double.pi / Double(n)

        var cosCoeff = [Double](repeating: 0, count: maxH + 1)
        var sinCoeff = [Double](repeating: 0, count: maxH + 1)

        for h in 0...maxH {
            var a = 0.0
            var b = 0.0
            for i in 0..<n {
                let angle = twoPiOverN * Double(h) * Double(i)
                let x = Double(source[i])
                a += x * cos(angle)
                b += x * sin(angle)
            }
            cosCoeff[h] = a
            sinCoeff[h] = b
        }

        var result = [Float](repeating: 0, count: n)
        let invN = 1.0 / Double(n)
        for i in 0..<n {
            var sample = cosCoeff[0] * invN
            for h in 1...maxH {
                let angle = twoPiOverN * Double(h) * Double(i)
                sample += 2.0 * invN * (cosCoeff[h] * cos(angle) + sinCoeff[h] * sin(angle))
            }
            result[i] = Float(sample)
        }

        return Self.normalizePeak(result)
    }

    public static func normalizePeak(_ data: [Float]) -> [Float] {
        var result = data
        var maxVal: Float = 0
        vDSP_maxmgv(result, 1, &maxVal, vDSP_Length(result.count))
        guard maxVal > 0.0001 else { return result }
        var scale = 1.0 / maxVal
        vDSP_vsmul(result, 1, &scale, &result, 1, vDSP_Length(result.count))
        return result
    }

    // MARK: - Sample Generation

    public func frequencyWithModifiers(_ baseFrequency: Double) -> Double {
        let octaveMultiplier = pow(2.0, Double(octave))
        let detuneMultiplier = pow(2.0, Double(detune) / 1200.0)
        return baseFrequency * octaveMultiplier * detuneMultiplier
    }

    /// Advance morph smoother **once per audio sample** (not once per voice).
    /// Call from the render path before iterating voices.
    @inline(__always)
    public func advanceMorph() {
        // SYNT_20 P2-6: adopt a main publish (and its morph reset) before smoothing, so the
        // reset lands where main's old direct write did.
        pullNewWavetableRT()
        let morphErr = targetFramePosition - framePosition
        framePosition += morphErr * morphSmoothingCoeff
    }

    /// Raw wavetable sample in ≈[-1, 1]. **Does not** multiply by `volume`
    /// (Oscillator applies volume once to avoid double gain / clipping).
    /// Does not advance morph — call `advanceMorph()` once per sample from the engine.
    @inline(__always)
    public func generateSample(
        phase: Double,
        phaseIncrement: Double,
        sampleRate: Double = 44100.0,
        frameOffset: Float = 0
    ) -> Float {
        pullNewWavetableRT()
        return generateSampleNoPull(phase: phase, phaseIncrement: phaseIncrement, sampleRate: sampleRate, frameOffset: frameOffset)
    }

    /// SYNT_24 Stage 2: render path. The caller guarantees `pullNewWavetableRT()` already ran this
    /// sample (AudioEngine: `advanceMorph()` before the voice loop, `renderBlock` at block start),
    /// so the per-voice atomic load is skipped. Same output as `generateSample`.
    @inline(__always)
    public func generateSampleNoPull(
        phase: Double,
        phaseIncrement: Double,
        sampleRate: Double = 44100.0,
        frameOffset: Float = 0
    ) -> Float {
        // SYNT_18 R15-2: POD view only (no class, no Swift array → no retain/release per sample).
        guard let view = rtView ?? viewSlots[readBank] else {
            return 0.0
        }
        guard view.pointee.octaves > 0 else { return 0.0 }

        let frequency = phaseIncrement * sampleRate / (2.0 * Double.pi)
        // One mip, the table built for this octave range. Crossfading two
        // mips doubled Hermite work per voice and still used the hotter
        // (under-limited) table — 4 notes of that was the crunch.
        let oct = max(0, min(numOctaves - 1, Self.mipOctave(forFrequency: frequency)))
        return sampleMorphedFlat(view, mipOctave: oct, phase: phase, frameOffset: frameOffset)
    }

    /// SYNT_18 R15-2: `Int(log2(max(20, f) / 20))` without `log2`: for x ≥ 1 the binary exponent
    /// is floor(log2 x). (Non-finite x keeps the old clamp behaviour via the caller's min/max.)
    @inline(__always)
    public static func mipOctave(forFrequency frequency: Double) -> Int {
        let x = max(20.0, frequency) / 20.0
        guard x.isFinite else { return Int.max }
        // libm log2 rounds up to the next integer when the significand is within a few ulps of 2;
        // that edge (practically never hit) keeps the exact old result via log2 itself.
        if x.significand >= 1.999_999_999 { return Int(log2(x)) }
        return Int(x.exponent)
    }

    @inline(__always)
    private func sampleMorphedFlat(
        _ viewPtr: UnsafePointer<FlatMipView>,
        mipOctave: Int,
        phase: Double,
        frameOffset: Float = 0
    ) -> Float {
        let view = viewPtr.pointee
        guard mipOctave >= 0, mipOctave < view.octaves else { return 0 }
        let frameCount = view.frames
        guard frameCount > 0 else { return 0 }

        // SYNT_24 Stage 2: the frame split depends only on (framePosition, frameCount), which change
        // at most once per sample — recompute only then, not per voice call. Same arithmetic.
        let frameIndex1: Int
        let frameIndex2: Int
        let frameFrac: Float
        if frameOffset == 0 {
            (frameIndex1, frameIndex2, frameFrac) = frameSplit(framePosition, frameCount)
        } else {
            let basePos = framePosition.isFinite ? framePosition : 0
            let rawPos = basePos + (frameOffset.isFinite ? frameOffset : 0)
            let effPos = max(Float(0), min(Float(1), rawPos))
            let framePos = effPos * Float(max(0, frameCount - 1))
            let i1 = max(0, min(frameCount - 1, Int(framePos)))
            frameIndex1 = i1
            frameIndex2 = min(i1 + 1, frameCount - 1)
            frameFrac = framePos - Float(i1)
        }

        let n = view.samplesPerFrame
        let sample1 = sampleFromRaw(view.frame(octave: mipOctave, index: frameIndex1), count: n, phase: phase)
        if frameIndex1 == frameIndex2 || frameFrac < 0.0001 {
            return sample1
        }
        let sample2 = sampleFromRaw(view.frame(octave: mipOctave, index: frameIndex2), count: n, phase: phase)
        return sample1 + (sample2 - sample1) * frameFrac
    }

    /// SYNT_18 R15-2 test hook: the pre-SYNT_18 array path (class + nested Swift arrays + log2),
    /// kept only to prove the flat path is bit-identical.
    public func generateSampleArrayPathForTesting(phase: Double, phaseIncrement: Double, sampleRate: Double = 44100.0) -> Float {
        guard let compiled = activeCompiled else { return 0 }
        let maps = compiled.mipMaps
        guard !maps.isEmpty else { return 0.0 }
        let frequency = phaseIncrement * sampleRate / (2.0 * Double.pi)
        let exactOctave = log2(max(20.0, frequency) / 20.0)
        let oct = max(0, min(numOctaves - 1, Int(exactOctave)))
        return sampleMorphed(compiled: compiled, mipOctave: oct, phase: phase)
    }

    @inline(__always)
    private func sampleMorphed(compiled: CompiledMipData, mipOctave: Int, phase: Double) -> Float {
        let maps = compiled.mipMaps
        guard mipOctave >= 0, mipOctave < maps.count else { return 0 }
        let frames = maps[mipOctave]
        let frameCount = frames.count
        guard frameCount > 0 else { return 0 }

        // Smooth frame morph between adjacent wavetable frames
        let framePos = framePosition * Float(max(0, frameCount - 1))
        let frameIndex1 = max(0, min(frameCount - 1, Int(framePos)))
        let frameIndex2 = min(frameIndex1 + 1, frameCount - 1)
        let frameFrac = framePos - Float(frameIndex1)

        let sample1 = sampleFromTable(frames[frameIndex1], phase: phase)
        if frameIndex1 == frameIndex2 || frameFrac < 0.0001 {
            return sample1
        }
        let sample2 = sampleFromTable(frames[frameIndex2], phase: phase)
        return sample1 + (sample2 - sample1) * frameFrac
    }

    @inline(__always)
    private func sampleFromTable(_ table: [Float], phase: Double) -> Float {
        table.withUnsafeBufferPointer { b in
            guard let a = b.baseAddress else { return 0.0 }
            return sampleFromRaw(a, count: b.count, phase: phase)
        }
    }

    @inline(__always)
    private func sampleFromRaw(_ table: UnsafePointer<Float>, count tableSize: Int, phase: Double) -> Float {
        guard tableSize > 0, phase.isFinite else { return 0.0 }

        var normalizedPhase = phase * (1.0 / (2.0 * Double.pi))
        normalizedPhase -= floor(normalizedPhase)
        if !normalizedPhase.isFinite || normalizedPhase < 0 || normalizedPhase >= 1.0 {
            normalizedPhase = 0
        }

        let pos = normalizedPhase * Double(tableSize)
        let i0 = min(tableSize - 1, max(0, Int(pos)))
        let frac = Float(pos - Double(i0))

        // Short tables: linear. Power-of-two frames: Hermite + cheap wrap.
        if tableSize < 4 {
            let i1 = (i0 + 1) % tableSize
            let y = table[i0] + (table[i1] - table[i0]) * frac
            return y.isFinite ? y : 0
        }

        let y: Float
        if tableSize & (tableSize - 1) == 0 {
            let mask = tableSize - 1
            let i = i0 & mask
            y = Self.hermite4(
                ym1: table[(i &- 1) & mask],
                y0: table[i],
                y1: table[(i &+ 1) & mask],
                y2: table[(i &+ 2) & mask],
                t: frac
            )
        } else {
            y = Self.hermite4(
                ym1: table[(i0 - 1 + tableSize) % tableSize],
                y0: table[i0 % tableSize],
                y1: table[(i0 + 1) % tableSize],
                y2: table[(i0 + 2) % tableSize],
                t: frac
            )
        }
        return max(-1.15, min(1.15, y))
    }

    /// Catmull-Rom / cubic Hermite. `t == 0` returns `y0` exactly.
    @inline(__always)
    public static func hermite4(ym1: Float, y0: Float, y1: Float, y2: Float, t: Float) -> Float {
        let c1 = 0.5 * (y1 - ym1)
        let c2 = ym1 - 2.5 * y0 + 2.0 * y1 - 0.5 * y2
        let c3 = 0.5 * (y2 - ym1) + 1.5 * (y0 - y1)
        return ((c3 * t + c2) * t + c1) * t + y0
    }

    public func reset() {
        // Phase is owned by ActiveNote; only reset morph smoother.
        framePosition = targetFramePosition
    }

    // MARK: - Test helpers

    /// Expose band-limit for unit tests without going through full mip chain.
    public func bandLimitForTesting(_ source: [Float], maxHarmonic: Int) -> [Float] {
        applyFFTBandLimit(source, maxHarmonic: maxHarmonic)
    }

    public func sampleFromTableForTesting(_ table: [Float], phase: Double) -> Float {
        sampleFromTable(table, phase: phase)
    }

    public var mipOctaveCountForTesting: Int { activeCompiled?.mipMaps.count ?? 0 }
    public var currentFrameCountForTesting: Int { activeCompiled?.mipMaps.first?.count ?? 0 }

    public func mipMaxHarmonicForTesting(_ octave: Int) -> Int {
        guard let harmonics = activeCompiled?.maxHarmonics, octave >= 0, octave < harmonics.count else { return 0 }
        return harmonics[octave]
    }

    // MARK: - Static Wavetable Generators

    private static func generateBasicShapes() -> Wavetable {
        let tableSize = 2048
        var frames: [[Float]] = []
        let numFrames = 32

        for f in 0..<numFrames {
            var frame = [Float](repeating: 0.0, count: tableSize)
            let morphPos = Float(f) / Float(numFrames - 1)

            for i in 0..<tableSize {
                let phase = Float(i) / Float(tableSize) * 2.0 * Float.pi
                let tNorm = Float(i) / Float(tableSize)

                if morphPos < 0.33 {
                    let t = morphPos / 0.33
                    let sine = sin(phase)
                    let triangle = 2.0 * abs(2.0 * (tNorm - 0.5)) - 1.0
                    frame[i] = sine * (1.0 - t) + triangle * t
                } else if morphPos < 0.67 {
                    let t = (morphPos - 0.33) / 0.34
                    let triangle = 2.0 * abs(2.0 * (tNorm - 0.5)) - 1.0
                    let saw = 2.0 * tNorm - 1.0
                    frame[i] = triangle * (1.0 - t) + saw * t
                } else {
                    let t = (morphPos - 0.67) / 0.33
                    let saw = 2.0 * tNorm - 1.0
                    let square: Float = tNorm < 0.5 ? 1.0 : -1.0
                    frame[i] = saw * (1.0 - t) + square * t
                }
            }

            frames.append(normalizePeak(frame))
        }

        return Wavetable(name: "Basic Shapes", frames: frames)
    }

    private static func generateAnalogWaves() -> Wavetable {
        let tableSize = 2048
        var frames: [[Float]] = []
        let numFrames = 16

        for f in 0..<numFrames {
            var frame = [Float](repeating: 0.0, count: tableSize)
            let harmonicDecay = 0.5 + 0.5 * Float(f) / Float(numFrames - 1)

            for i in 0..<tableSize {
                let phase = Float(i) / Float(tableSize) * 2.0 * Float.pi
                var sum: Float = 0.0
                for h in 1...32 {
                    let amplitude = pow(Float(h), -harmonicDecay)
                    sum += amplitude * sin(phase * Float(h))
                }
                frame[i] = sum
            }

            frames.append(normalizePeak(frame))
        }

        return Wavetable(name: "Analog", frames: frames)
    }

    private static func generateDigitalWaves() -> Wavetable {
        let tableSize = 2048
        var frames: [[Float]] = []
        let numFrames = 16

        for f in 0..<numFrames {
            var frame = [Float](repeating: 0.0, count: tableSize)
            let foldAmount = Float(f) / Float(numFrames - 1)

            for i in 0..<tableSize {
                let phase = Float(i) / Float(tableSize)
                var value = sin(phase * 2.0 * Float.pi)
                let fold = 1.0 + foldAmount * 3.0
                value *= fold
                while abs(value) > 1.0 {
                    if value > 1.0 {
                        value = 2.0 - value
                    } else if value < -1.0 {
                        value = -2.0 - value
                    }
                }
                frame[i] = value
            }

            frames.append(normalizePeak(frame))
        }

        return Wavetable(name: "Digital", frames: frames)
    }

    private static func generatePWMWaves() -> Wavetable {
        let tableSize = 2048
        var frames: [[Float]] = []
        let numFrames = 32

        for f in 0..<numFrames {
            var frame = [Float](repeating: 0.0, count: tableSize)
            let pulseWidth = 0.1 + 0.8 * Float(f) / Float(numFrames - 1)

            for i in 0..<tableSize {
                let phase = Float(i) / Float(tableSize)
                frame[i] = phase < pulseWidth ? 1.0 : -1.0
            }

            for _ in 0..<3 {
                var smoothed = frame
                for i in 1..<(tableSize - 1) {
                    smoothed[i] = (frame[i - 1] + frame[i] * 2.0 + frame[i + 1]) / 4.0
                }
                frame = smoothed
            }

            frames.append(normalizePeak(frame))
        }

        return Wavetable(name: "PWM", frames: frames)
    }

    private static func generateFormantWaves() -> Wavetable {
        let tableSize = 2048
        var frames: [[Float]] = []
        let numFrames = 16

        let vowelFormants: [[Float]] = [
            [1.0, 2.5, 3.5],
            [1.0, 4.0, 5.0],
            [1.0, 3.5, 4.5],
            [1.0, 2.0, 3.0],
            [1.0, 1.5, 2.5],
        ]

        for f in 0..<numFrames {
            var frame = [Float](repeating: 0.0, count: tableSize)
            let vowelPos = Float(f) / Float(numFrames - 1) * Float(vowelFormants.count - 1)
            let vowelIndex = Int(vowelPos)
            let vowelFrac = vowelPos - Float(vowelIndex)

            let formants1 = vowelFormants[vowelIndex]
            let formants2 = vowelFormants[min(vowelIndex + 1, vowelFormants.count - 1)]

            for i in 0..<tableSize {
                let phase = Float(i) / Float(tableSize) * 2.0 * Float.pi
                var sum: Float = 0.0

                for (idx, (f1, f2)) in zip(formants1, formants2).enumerated() {
                    let formant = f1 + (f2 - f1) * vowelFrac
                    let amplitude = 1.0 / Float(idx + 1)
                    sum += amplitude * sin(phase * formant)
                }

                frame[i] = sum
            }

            frames.append(normalizePeak(frame))
        }

        return Wavetable(name: "Formant", frames: frames)
    }
}
