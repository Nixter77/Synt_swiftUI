//
//  SyntAudioUnit.swift
//  SynthCore
//
//  AUv3 instrument. The device graph inside AudioEngine is not started.
//  Host MIDI is scheduled by sample offset. Host tempo replaces MIDI clock.
//

import AudioToolbox
import AVFoundation
import CoreAudioKit
import CoreMIDI
import Foundation
import Synchronization
import Combine

public final class SyntAudioUnit: AUAudioUnit {
    let engine: AudioEngine
    /// The engine's modulation snapshot. The plugin UI reads this instance, not a process singleton.
    public var liveModulation: LiveModulationSnapshot { engine.liveModulation }
    /// Preset copy for the plugin view. Assign only from the main thread.
    /// Addressed knobs still go through the parameter tree.
    public var uiPreset: SynthPreset {
        get { presetSnapshot() }
        set { adoptPreset(newValue) }
    }
    /// Host-addressed parameter values: the single source of truth for the tree,
    /// `fullState`, and the render (which drains changes at the start of a buffer).
    let parameters: AddressedParameterStore
    private let outputBus: AUAudioUnitBus
    private var outputBusArray: AUAudioUnitBusArray!
    private var inputBusArray: AUAudioUnitBusArray!
    /// Everything the render block touches. The block captures this, never `self`.
    private let renderContext: SyntRenderContext
    /// Set while the tree is being copied from the engine, so the observer does not apply twice.
    /// SYNT_27 P2-2: originator token for the unit's own tree writes. Holds the thread id of
    /// the thread mirroring store → tree (0 = none). Only that thread's echoes are dropped;
    /// host automation from any other thread during a refresh still reaches the store.
    private let treeMirrorThread = Atomic<UInt64>(0)
    private static let stateVersionKey = "syntStateVersion"
    static let stateVersion = 1
    public static let statePresetKey = "syntPreset"
    private static let stateIndexKey = "syntPresetIndex"

    public override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        outputBus = try AUAudioUnitBus(format: format)
        outputBus.maximumChannelCount = 2
        let core = AudioEngine(coreOnly: true, audioUnitHosted: true)
        // Tests construct a unit per case. A saved Heavy touch must not move goldens.
        if !RuntimeEnvironment.isUnitTestHost {
            PerformanceSettings.applyStored(to: core)
        }
        engine = core
        let store = AddressedParameterStore()
        parameters = store
        renderContext = SyntRenderContext(engine: core, parameters: store)
        adoptedPresetMirror = core.preset  // SYNT_27 P2-2: never empty, so no off-main engine.preset read
        try super.init(componentDescription: componentDescription, options: options)
        outputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])
        if !RuntimeEnvironment.isUnitTestHost {
            midi2ProtocolEnabled = PerformanceSettings.storedMIDI2Protocol()
        }
        inputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [])
        maximumFramesToRender = 2048
        // SYNT_26 R22-1: the AU flags and the one initial apply happen inside the engine's init
        // (construction-exempt from the strict main check); no second apply here.
        installParameterTree()
        // SYNT_27 P2-2: main-side preset edits (UI, display-only) keep the mirror current, unless
        // a newer off-main adopt is still waiting for its hop (then the mirror is the newer one).
        core.storedPresetDidChange = { [weak self] preset in
            guard let self else { return }
            self.adoptedPresetLock.lock()
            if self.adoptGenerationApplied == self.adoptGenerationLatest { self.adoptedPresetMirror = preset }
            self.adoptedPresetLock.unlock()
        }
        startProgramChangePoll()
    }

    deinit {
        programChangeTimer?.cancel()
    }

    private var programChangeTimer: DispatchSourceTimer?

    /// Host MIDI program change: the render stores it, main loads it through
    /// the same path as `currentPreset`, so tree and view stay in sync.
    private func startProgramChangePoll() {
        guard programChangeTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
        timer.setEventHandler { [weak self] in
            self?.applyPendingProgram()
            self?.drainControllerMPEConfig()
            self?.syncWavetablesFromRender()
        }
        timer.resume()
        programChangeTimer = timer
    }

    private func stopProgramChangePoll() {
        programChangeTimer?.cancel()
        programChangeTimer = nil
    }

    /// SYNT_16 R13-1 / SYNT_17 R14-1: main thread. The AU engine is `coreOnly` (no metering poll),
    /// so the AU drains the render's RPN/MCM mailbox itself — for display only. Controller MPE
    /// state is runtime: it is NOT written into params 163–166, the tree or `fullState`
    /// (no dirty project, no recorded automation). Render keeps it in `mpeCtl` across snapshots.
    func drainControllerMPEConfig() {
        engine.pollMPEConfigMailbox()
    }

    /// SYNT_19 R16-2: main thread. The AU may not call `applyPreset` for a long time, so mirror
    /// render-side table switches (host snapshots) and drain retired user tables here.
    /// SYNT_19 R15-8 (AU view): controller MPE override shown in the plugin UI (main thread).
    public var controllerMPEOverrideSummary: String? { engine.controllerMPEOverrideSummary }
    public var controllerMPEOverrideSummaryPublisher: AnyPublisher<String?, Never> {
        engine.$controllerMPEOverrideSummary.removeDuplicates().eraseToAnyPublisher()
    }
    /// SYNT_19 R15-8 (AU view): "Reset to My Settings" — main mirror + render command.
    public func resetControllerMPEOverrides() { engine.resetControllerMPEOverrides() }

    func syncWavetablesFromRender() {
        engine.wavetableEngine1.syncFromRenderMain()
        engine.wavetableEngine2.syncFromRenderMain()
    }

    /// Off by default. Logic re-sends a Program Change on every play ("Send used
    /// instrument settings on reset", region PCs), which loaded factory slot N over the
    /// patch chosen in the plugin. Hosts own the patch through `fullState`; a user who
    /// wants MIDI PC switching turns this on (saved in `fullState`).
    public var respondsToProgramChange: Bool {
        get { engine.respondsToProgramChange }
        set { engine.respondsToProgramChange = newValue }
    }
    public var keyboardTouch: KeyboardTouch {
        get { engine.keyboardTouch }
        set { engine.keyboardTouch = newValue }
    }
    public var globalExpressionCC: Bool {
        get { engine.globalExpressionCC }
        set { engine.globalExpressionCC = newValue }
    }
    public var meteringState: AtomicMeteringState { engine.meteringState }
    private static let stateProgramChangeKey = "syntRespondsToProgramChange"
    private static let stateChromeKey = "syntUIChrome"

    private let chromeLock = NSLock()
    private var _uiZoom: PluginZoom = .p100
    private var _uiLayout: PluginLayout = .compact

    /// Window scale remembered in `fullState`. Missing key stays at 100%.
    public var uiZoom: PluginZoom {
        get {
            chromeLock.lock()
            defer { chromeLock.unlock() }
            return _uiZoom
        }
        set {
            chromeLock.lock()
            _uiZoom = newValue
            chromeLock.unlock()
        }
    }

    /// Compact while the host slot is at most 520 pt. Taller slots use the extended columns.
    public var uiLayout: PluginLayout {
        get {
            chromeLock.lock()
            defer { chromeLock.unlock() }
            return _uiLayout
        }
        set {
            chromeLock.lock()
            _uiLayout = newValue
            chromeLock.unlock()
        }
    }

    private func chromeSnapshot() -> PluginChromeState {
        chromeLock.lock()
        defer { chromeLock.unlock() }
        return PluginChromeState(zoom: _uiZoom, layout: _uiLayout)
    }

    private func setChrome(zoom: PluginZoom, layout: PluginLayout) {
        chromeLock.lock()
        _uiZoom = zoom
        _uiLayout = layout
        chromeLock.unlock()
    }

    public static let chromeDidChangeNotification = Notification.Name("SyntAudioUnitChromeDidChange")

    public override func supportedViewConfigurations(_ availableViewConfigurations: [AUAudioUnitViewConfiguration]) -> IndexSet {
        IndexSet(integersIn: 0..<availableViewConfigurations.count)
    }

    public override func select(_ viewConfiguration: AUAudioUnitViewConfiguration) {
        let layout: PluginLayout = viewConfiguration.height > AUPluginMetrics.compactHeight ? .extended : .compact
        let apply = { [weak self] in
            guard let self else { return }
            self.uiLayout = layout
            NotificationCenter.default.post(name: Self.chromeDidChangeNotification, object: self)
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    public override var latency: TimeInterval {
        let sr = outputBus.format.sampleRate > 0 ? outputBus.format.sampleRate : 44_100
        return Double(engine.cleanBus.currentLookahead) / sr
    }

    public override var channelCapabilities: [NSNumber]? {
        [0, 2]
    }

    /// SYNT_26 P2-4: hosts call this from any thread — read the lock-protected snapshot,
    /// never main-owned `engine.preset`.
    public override var tailTime: TimeInterval { Self.tailTime(for: wholePresetSnapshot()) }

    static func tailTime(for preset: SynthPreset) -> TimeInterval {
        var tail: Double = Double(preset.release)
        if preset.delayMix > 0.001 || preset.sendB > 0.001 {
            let feedback = Double(min(0.95, max(0.0, preset.delayFeedback)))
            let rawSeconds: Float = preset.delayTempoSync
                ? preset.delaySyncDivision.duration(bpm: max(20, min(300, preset.bpm)))
                : preset.delayTime
            let delaySeconds = Double(max(0.05, rawSeconds))
            let delayTail = delaySeconds / max(0.05, 1.0 - feedback)
            tail = max(tail, min(10.0, delayTail))
        }
        // In SyntAudioUnit, `rendersAllReverbInDSP` is always true so insert `reverbMix > 0.001`
        // (whether `dspReverbEnabled` is toggled or not) and `sendA > 0.001` both render DSP reverb tails.
        if preset.reverbMix > 0.001 || preset.sendA > 0.001 {
            let room = Double(preset.reverbRoomSize)
            let shimmerExtra = preset.reverbShimmer > 0.001 ? 1.0 : 0.0
            let reverbTail = 2.0 + room * 6.0 + shimmerExtra
            tail = max(tail, min(12.0, reverbTail))
        }
        return tail
    }

    func applyPendingProgram() {
        let program = engine.pendingProgram.exchange(-1, ordering: .acquiringAndReleasing)
        guard program >= 0, respondsToProgramChange, let loaded = PresetBrowser.preset(forProgram: Int(program)) else { return }
        adoptPreset(loaded)
    }

    private let midi2ProtocolAtomic = Atomic<Bool>(false)

    /// SYNT_68. Setting-gated MIDI protocol. Default OFF → MIDI 1.0 (bit-identical host path).
    /// When on, advertise MIDI 2.0; hosts may then send type-4 UMP. Logic manual = KEEP ME IN.
    public var midi2ProtocolEnabled: Bool {
        get { midi2ProtocolAtomic.load(ordering: .acquiring) }
        set { midi2ProtocolAtomic.store(newValue, ordering: .releasing) }
    }

    /// Hosts may still deliver either `.MIDI` byte events or a `.midiEventList` of UMP
    /// packets (AVAudioEngine / Logic do the latter); both are parsed. Default is MIDI 1.0.
    public override var audioUnitMIDIProtocol: MIDIProtocolID {
        midi2ProtocolEnabled ? ._2_0 : ._1_0
    }

    public override var inputBusses: AUAudioUnitBusArray { inputBusArray }
    public override var outputBusses: AUAudioUnitBusArray { outputBusArray }

    /// Main thread, before rendering starts. Host blocks are cached here once.
    public override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        let frames = max(1, Int(maximumFramesToRender))
        renderContext.reserve(frames: frames)
        renderContext.installHostBlocks(musical: musicalContextBlock, transport: transportStateBlock)
        let rate = outputBus.format.sampleRate
        let safeRate = rate > 0 ? rate : 44_100
        engine.prepare(sampleRate: safeRate, maxFrames: frames)
        engine.resetRenderStateForAllocation()
        // The store is the source of truth: host values set before Initialize
        // (over XPC, off main) must survive it. Rewriting the store from the
        // lagging engine.preset here made auval fail "did not retain set value".
        refreshParameterTreeFromStore()
        // SYNT_20 P1-2: from here on only render applies preset snapshots.
        engine.renderLifecycleActive.store(true, ordering: .sequentiallyConsistent)
        if Thread.isMainThread {
            startProgramChangePoll()
        } else {
            DispatchQueue.main.async { [weak self] in self?.startProgramChangePoll() }
        }
    }

    public override func deallocateRenderResources() {
        // R1 / SYNT_20 P1-3: host blocks stay installed; a render still finishing its last buffer
        // reads them. The next allocate swaps in a new box and keeps the old one alive.
        super.deallocateRenderResources()
        engine.renderLifecycleActive.store(false, ordering: .sequentiallyConsistent)
        if Thread.isMainThread {
            stopProgramChangePoll()
        } else {
            DispatchQueue.main.async { [weak self] in self?.stopProgramChangePoll() }
        }
    }

    public override var internalRenderBlock: AUInternalRenderBlock {
        let contextUnmanaged = Unmanaged.passUnretained(renderContext)
        return { actionFlags, timestamp, frameCount, _, outputData, events, _ in
            contextUnmanaged.takeUnretainedValue().render(
                actionFlags: actionFlags,
                timestamp: timestamp,
                frameCount: frameCount,
                outputData: outputData,
                events: events
            )
        }
    }

    // MARK: - Parameters, presets, document state

    /// Factory slots in browse order. Names carry the category so a flat host menu stays readable.
    private static let factoryPresetList: [AUAudioUnitPreset] = PresetBrowser.list.enumerated().map { index, preset in
        let item = AUAudioUnitPreset()
        item.number = index
        item.name = "\(preset.category.rawValue): \(preset.name)"
        return item
    }

    public override var factoryPresets: [AUAudioUnitPreset]? {
        Self.factoryPresetList
    }

    public override var supportsUserPresets: Bool {
        true
    }

    public override var userPresets: [AUAudioUnitPreset] {
        PresetManager.shared.loadPresets()
        return PresetManager.shared.userPresets.enumerated().map { index, preset in
            let item = AUAudioUnitPreset()
            item.number = -(index + 1)
            item.name = preset.name
            return item
        }
    }

    public override func saveUserPreset(_ userPreset: AUAudioUnitPreset) throws {
        var presetToSave = wholePresetSnapshot()  // SYNT_26 P2-4: any thread
        presetToSave.name = userPreset.name
        PresetManager.shared.saveUserPreset(presetToSave)
    }

    public override func deleteUserPreset(_ userPreset: AUAudioUnitPreset) throws {
        PresetManager.shared.deleteUserPreset(name: userPreset.name)
    }

    public override func presetState(for userPreset: AUAudioUnitPreset) throws -> [String : Any] {
        PresetManager.shared.loadPresets()
        guard let match = PresetManager.shared.userPresets.first(where: { $0.name == userPreset.name }) else {
            throw NSError(domain: "SyntAudioUnit", code: -1, userInfo: [NSLocalizedDescriptionKey: "User preset '\(userPreset.name)' not found."])
        }
        var state = [String: Any]()
        state[Self.stateVersionKey] = Self.stateVersion
        let data = try JSONEncoder().encode(match)
        state[Self.statePresetKey] = data
        state[Self.stateProgramChangeKey] = respondsToProgramChange
        return state
    }

    public override var currentPreset: AUAudioUnitPreset? {
        get {
            // SYNT_26 P2-4: any thread — never main-owned `engine.preset`. The whole-preset
            // mirror (not the store-merged snapshot), so automation does not unmatch the preset.
            let preset = wholePresetSnapshot()
            if let index = PresetBrowser.index(of: preset),
               Self.factoryPresetList.indices.contains(index) {
                return Self.factoryPresetList[index]
            }
            if let userMatch = userPresets.first(where: { $0.name == preset.name }) {
                return userMatch
            }
            return nil
        }
        set {
            guard let newValue else { return }
            if newValue.number >= 0 {
                let index = newValue.number
                guard PresetBrowser.list.indices.contains(index) else { return }
                adoptPreset(PresetBrowser.list[index])
            } else {
                PresetManager.shared.loadPresets()
                if let match = PresetManager.shared.userPresets.first(where: { $0.name == newValue.name }) {
                    adoptPreset(match)
                }
            }
        }
    }

    public override var fullState: [String: Any]? {
        get {
            if Thread.isMainThread { drainControllerMPEConfig() }
            var state = super.fullState ?? [:]
            state[Self.stateVersionKey] = Self.stateVersion
            let snapshot = presetSnapshot()
            if let data = try? JSONEncoder().encode(snapshot) {
                state[Self.statePresetKey] = data
            }
            state[Self.stateIndexKey] = PresetBrowser.index(of: snapshot) ?? -1
            state[Self.stateProgramChangeKey] = respondsToProgramChange
            state[PerformanceSettings.touchStateKey] = keyboardTouch.rawValue
            state[PerformanceSettings.expressionStateKey] = globalExpressionCC
            state[PerformanceSettings.midi2StateKey] = midi2ProtocolEnabled
            if let chrome = try? JSONEncoder().encode(chromeSnapshot()) {
                state[Self.stateChromeKey] = chrome
            }
            return state
        }
        set {
            guard let newValue else { return }
            // A newer plugin wrote this state: keep the current sound rather than
            // half-decode it, and say so.
            if let version = newValue[Self.stateVersionKey] as? Int, version > Self.stateVersion {
                NSLog("SyntAudioUnit: state version %d is newer than %d; not loaded", version, Self.stateVersion)
                return
            }
            if let flag = newValue[Self.stateProgramChangeKey] as? Bool {
                if Thread.isMainThread {
                    respondsToProgramChange = flag
                } else {
                    DispatchQueue.main.async { [weak self] in self?.respondsToProgramChange = flag }
                }
            }
            applyPerformanceSettings(newValue)
            applyChrome(newValue)
            guard let data = newValue[Self.statePresetKey] as? Data,
                  data.count <= SynthPreset.maxImportBytes,
                  let preset = try? JSONDecoder().decode(SynthPreset.self, from: data) else {
                super.fullState = newValue
                return
            }
            adoptPreset(preset.sanitized())
        }
    }

    /// Missing touch / expression / MIDI2 keys keep the current value. They are not preset fields.
    /// Loading a DAW project (`fullState`) applies settings to this instance without overwriting
    /// global `UserDefaults.standard` shared with other AU instances.
    private func applyPerformanceSettings(_ state: [String: Any]) {
        var touch: KeyboardTouch?
        var expression: Bool?
        if let raw = state[PerformanceSettings.touchStateKey] as? Int,
           let mode = KeyboardTouch(rawValue: raw) {
            touch = mode
        }
        if let flag = state[PerformanceSettings.expressionStateKey] as? Bool {
            expression = flag
        }
        if let flag = state[PerformanceSettings.midi2StateKey] as? Bool {
            midi2ProtocolEnabled = flag
        }
        guard touch != nil || expression != nil else { return }
        if let touch {
            engine.setKeyboardTouchAtomic(touch)
        }
        if let expression {
            engine.setGlobalExpressionCCAtomic(expression)
        }
        let applyMain = { [weak self] in
            guard let self else { return }
            if let touch { self.keyboardTouch = touch }
            if let expression { self.globalExpressionCC = expression }
        }
        if Thread.isMainThread {
            applyMain()
        } else {
            DispatchQueue.main.async(execute: applyMain)
        }
    }

    /// Missing `syntUIChrome` restores 100% and the compact columns.
    private func applyChrome(_ state: [String: Any]) {
        guard let data = state[Self.stateChromeKey] as? Data,
              data.count <= 4096,
              let chrome = try? JSONDecoder().decode(PluginChromeState.self, from: data) else {
            setChrome(zoom: .p100, layout: .compact)
            return
        }
        setChrome(
            zoom: PluginZoom.nearest(chrome.zoom),
            layout: PluginLayout(rawValue: chrome.layout) ?? .compact
        )
    }

    /// The engine preset with every addressed value taken from the store.
    #if DEBUG
    static var factoryPresetsForTesting: [AUAudioUnitPreset] { factoryPresetList }
    #endif

    /// SYNT_26 P2-4: whole preset readable from any thread — `engine.preset` only on main and
    /// only when no off-main adopt is pending, else the lock-protected mirror. No store merge.
    private func wholePresetSnapshot() -> SynthPreset {
        if Thread.isMainThread {
            adoptedPresetLock.lock(); defer { adoptedPresetLock.unlock() }
            return adoptGenerationApplied == adoptGenerationLatest ? engine.preset : adoptedPresetMirror
        }
        adoptedPresetLock.lock(); defer { adoptedPresetLock.unlock() }
        return adoptedPresetMirror
    }

    func presetSnapshot() -> SynthPreset {
        // SYNT_23 R14-9: off main, `engine.preset` is main-owned (racy) and lags a whole-preset
        // adopt by the main hop. Use the lock-protected mirror adoptPreset writes synchronously.
        var snapshot: SynthPreset
        if Thread.isMainThread {
            // SYNT_24 R20-1: while an off-main adopt's main hop is still pending, `engine.preset`
            // is older than the mirror — use the mirror and do not overwrite it.
            adoptedPresetLock.lock()
            if adoptGenerationApplied == adoptGenerationLatest {
                snapshot = engine.preset
                adoptedPresetMirror = snapshot
            } else {
                snapshot = adoptedPresetMirror
            }
            adoptedPresetLock.unlock()
        } else {
            adoptedPresetLock.lock(); snapshot = adoptedPresetMirror; adoptedPresetLock.unlock()
        }
        for address in SynthParameterAddress.allCases {
            snapshot.setParameterValue(parameters.value(address.rawValue), for: address)
        }
        return snapshot
    }

    /// Posted on main after the whole preset was replaced (fullState, currentPreset,
    /// program change). The plugin view re-reads `uiPreset` so it never writes a stale copy back.
    public static let stateDidChangeNotification = Notification.Name("SyntAudioUnitStateDidChange")

    /// Whole-preset change: parameters store updates immediately, then main thread applies the preset.
    /// SYNT_23 R14-9: the last whole preset adopted (any thread) / seen on main; read by
    /// `presetSnapshot()` off main. Addressed values still come from the store.
    private let adoptedPresetLock = NSLock()
    private var adoptedPresetMirror: SynthPreset
    /// SYNT_24 R20-1: bumped by every adopt (any thread); `Applied` is the newest generation whose
    /// main hop ran. Both under `adoptedPresetLock`.
    private var adoptGenerationLatest: UInt64 = 0
    private var adoptGenerationApplied: UInt64 = 0

    #if DEBUG
    /// SYNT_27 P2-1: runs inside adoptPreset between the snapshot and the matrix publish.
    nonisolated(unsafe) var adoptPublishHookForTesting: (() -> Void)?
    func adoptPresetForTesting(_ preset: SynthPreset) { adoptPreset(preset, notify: false) }
    #endif

    private func adoptPreset(_ preset: SynthPreset, notify: Bool = true) {
        adoptedPresetLock.lock()
        adoptedPresetMirror = preset
        adoptGenerationLatest &+= 1
        let generation = adoptGenerationLatest
        adoptedPresetLock.unlock()
        for address in SynthParameterAddress.allCases {
            parameters.set(address.rawValue, preset.parameterValue(for: address))
        }
        // R5: Synchronously publish snapshot and modMatrix to RTPresetBuffer
        // before returning so the very first audio buffer receives the new preset immediately!
        let snap = RTPresetSnapshot(from: preset, rendersAllDelayInDSP: engine.rendersAllDelayInDSP,
                                    rendersAllReverbInDSP: engine.rendersAllReverbInDSP)
        // Same synchronous block as the matrix. `apply()` on main publishes again;
        // the buffer that runs before that hop must already see this curve.
        // SYNT_27 P2-1: one unit under the engine's publication lock (no interleaved adopts).
        // SYNT_27 P2-1 (full): same order and gate as `applyPreset`.
        #if DEBUG
        engine.publishPresetSet(preset, snapshot: snap, midPublishForTesting: adoptPublishHookForTesting)
        #else
        engine.publishPresetSet(preset, snapshot: snap)
        #endif

        let apply: () -> Void = { [weak self] in
            guard let self else { return }
            // R20-1 / SYNT_26 P2-3: only the newest adopt applies. An older hop that runs first
            // would publish its (older) preset to render and roll the UI back for one main cycle.
            self.adoptedPresetLock.lock()
            if generation > self.adoptGenerationApplied { self.adoptGenerationApplied = generation }
            let stale = generation != self.adoptGenerationLatest
            self.adoptedPresetLock.unlock()
            if stale { return }
            self.engine.preset = preset
            // SYNT_26 P2-5: the store already holds this preset (written in adoptPreset) plus any
            // host automation that arrived since — mirror it, never rewrite it from engine.preset.
            self.refreshParameterTreeFromStore()
            if notify {
                NotificationCenter.default.post(name: Self.stateDidChangeNotification, object: self)
            }
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    /// Main thread. Sets an addressed parameter that is intentionally omitted from the host
    /// `AUParameterTree` (such as `.reverbMix` / `.reverbRoomSize`), routing it straight to the
    /// lock-free store (for RT audio + `fullState`) and updating the main-thread preset display.
    public func setUnpublishedAddressedParameter(_ address: SynthParameterAddress, value: Float) {
        let clamped = address.clamped(value)
        parameters.set(address.rawValue, clamped)
        if Thread.isMainThread {
            engine.adoptAddressedParameterOnMain(id: address.rawValue, value: clamped, pushToRender: false)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.engine.adoptAddressedParameterOnMain(id: address.rawValue, value: clamped, pushToRender: false)
            }
        }
    }

    /// Main thread. A view edit of non-addressed fields (matrix, voice mode, ...).
    /// Addressed knobs keep their live values from the store; they travel through the tree.
    public func adoptNonAddressedFields(of edited: SynthPreset) {
        let live = presetSnapshot()
        var merged = edited
        for address in SynthParameterAddress.allCases {
            merged.setParameterValue(live.parameterValue(for: address), for: address)
        }
        guard merged != live else { return }
        adoptPreset(merged, notify: false)
    }

    private func installParameterTree() {
        let tree = SyntParameterTree.make()
        let store = parameters
        tree.implementorValueObserver = { [weak self] parameter, value in
            guard let self, let address = SynthParameterAddress(rawValue: parameter.address) else { return }
            let clamped = address.clamped(value)
            // Own echo: the mirroring thread writing back what the store already holds.
            if self.treeMirrorThread.load(ordering: .acquiring) == Self.currentThreadID,
               store.value(parameter.address) == clamped { return }
            // Any thread: the store is the only DSP writer path (render drains it).
            store.set(parameter.address, clamped)
            // The preset copy is display-only and lives on main.
            if Thread.isMainThread {
                self.engine.adoptAddressedParameterOnMain(id: parameter.address, value: clamped, pushToRender: false)
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.engine.adoptAddressedParameterOnMain(id: parameter.address, value: clamped, pushToRender: false)
                }
            }
        }
        tree.implementorValueProvider = { parameter in
            store.value(parameter.address)
        }
        parameterTree = tree
        syncParameterTreeFromEngine()
    }

    /// Tree mirrors the store without rewriting it from `engine.preset`.
    private func refreshParameterTreeFromStore() {
        guard let tree = parameterTree else { return }
        treeMirrorThread.store(Self.currentThreadID, ordering: .releasing)
        defer { treeMirrorThread.store(0, ordering: .releasing) }
        for address in SynthParameterAddress.allCases {
            tree.parameter(withAddress: address.rawValue)?.value = parameters.value(address.rawValue)
            #if DEBUG
            refreshLoopHookForTesting?(address)
            #endif
        }
    }

    private static var currentThreadID: UInt64 {
        var tid: UInt64 = 0
        pthread_threadid_np(nil, &tid)
        return tid
    }

    #if DEBUG
    /// SYNT_27 P2-2 test seam: runs inside the refresh loop after each address.
    nonisolated(unsafe) var refreshLoopHookForTesting: ((SynthParameterAddress) -> Void)?
    func refreshParameterTreeFromStoreForTesting() { refreshParameterTreeFromStore() }
    #endif

    private func syncParameterTreeFromEngine() {
        guard let tree = parameterTree else { return }
        treeMirrorThread.store(Self.currentThreadID, ordering: .releasing)
        defer { treeMirrorThread.store(0, ordering: .releasing) }
        for address in SynthParameterAddress.allCases {
            parameters.set(address.rawValue, engine.preset.parameterValue(for: address))
            guard let parameter = tree.parameter(withAddress: address.rawValue) else { continue }
            parameter.value = parameters.value(address.rawValue)
        }
    }
}

/// Builds the published parameter tree. Addresses come from `SynthParameterAddress` and stay fixed.
enum SyntParameterTree {
    static func make() -> AUParameterTree {
        let readable = AudioUnitParameterOptions.flag_IsReadable
        let writable = AudioUnitParameterOptions.flag_IsWritable
        let logarithmic = AudioUnitParameterOptions.flag_DisplayLogarithmic
        let strings = AudioUnitParameterOptions.flag_ValuesHaveStrings
        let continuous: AudioUnitParameterOptions = [readable, writable]
        let indexed: AudioUnitParameterOptions = [readable, writable, strings]
        let toggle: AudioUnitParameterOptions = [readable, writable]

        func knob(
            _ address: SynthParameterAddress,
            unit: AudioUnitParameterUnit = .generic,
            flags: AudioUnitParameterOptions = continuous,
            valueStrings: [String]? = nil
        ) -> AUParameter {
            AUParameterTree.createParameter(
                withIdentifier: address.identifier,
                name: address.displayName,
                address: address.rawValue,
                min: address.min,
                max: address.max,
                unit: unit,
                unitName: nil,
                flags: flags,
                valueStrings: valueStrings,
                dependentParameters: nil
            )
        }

        func indexedKnob(_ address: SynthParameterAddress, _ names: [String]) -> AUParameter {
            knob(address, unit: .indexed, flags: indexed, valueStrings: names)
        }

        func toggleKnob(_ address: SynthParameterAddress) -> AUParameter {
            knob(address, unit: .boolean, flags: toggle)
        }

        let waveforms = ["Sine", "Saw", "Square", "Triangle", "Noise", "Wavetable"]
        let tables = ["Basic", "Analog", "Digital", "PWM", "Formant", "User"]
        let filters = ["Low Pass", "High Pass", "Band Pass", "Notch", "Ladder", "Formant", "Comb"]
        let lfoTargets = ["Pitch", "Filter", "Amplitude", "Pan", "None"]
        let lfoModes = ["Free", "Retrigger", "One-Shot"]
        let noise = ["White", "Pink", "Brown"]
        let velCurves = ["Linear", "Exponential", "Logarithmic", "Decibel"]
        let voiceSources = ["Loudest", "Last", "Highest"]
        let glideModes = ["Time", "Rate"]
        let monoPriorities = ["Last", "Low", "High"]
        let filter2Routes = ["Serial", "Parallel", "Off"]

        let oscillators = AUParameterTree.createGroup(
            withIdentifier: "osc",
            name: "Oscillators",
            children: [
                knob(.osc1Volume),
                knob(.osc1Octave),
                knob(.osc1Detune, unit: .cents),
                knob(.osc1PulseWidth),
                knob(.osc1WavetableMorph),
                indexedKnob(.osc1Waveform, waveforms),
                indexedKnob(.osc1WavetableIndex, tables),
                knob(.osc2Volume),
                knob(.osc2Octave),
                knob(.osc2Detune, unit: .cents),
                knob(.osc2PulseWidth),
                knob(.osc2WavetableMorph),
                indexedKnob(.osc2Waveform, waveforms),
                indexedKnob(.osc2WavetableIndex, tables),
                toggleKnob(.osc2Enabled),
                knob(.subOscVolume),
                knob(.fmAmount),
                knob(.ringModAmount),
                indexedKnob(.noiseColor, noise),
            ]
        )
        let envelopes = AUParameterTree.createGroup(
            withIdentifier: "env",
            name: "Envelopes",
            children: [
                knob(.attack, unit: .seconds),
                knob(.decay, unit: .seconds),
                knob(.sustain),
                knob(.release, unit: .seconds),
                knob(.filterAttack, unit: .seconds),
                knob(.filterDecay, unit: .seconds),
                knob(.filterSustain),
                knob(.filterRelease, unit: .seconds),
                knob(.modEnvAttack, unit: .seconds),
                knob(.modEnvDecay, unit: .seconds),
                knob(.modEnvSustain),
                knob(.modEnvRelease, unit: .seconds),
                knob(.filterAttackCurve),
                knob(.filterDecayCurve),
                knob(.filterReleaseCurve),
                indexedKnob(.envelopeModel, ["Legacy", "Analog", "Digital"]),
                knob(.ampDelay, unit: .seconds),
                knob(.ampHold, unit: .seconds),
                knob(.filterEnvDelay, unit: .seconds),
                knob(.filterEnvHold, unit: .seconds),
                knob(.velToAttack),
                knob(.velToDecay),
                knob(.releaseVelToRelease),
                knob(.envKeyTrack),
                indexedKnob(.ampRetriggerMode, ["From Current", "From Zero", "Legato"]),
                toggleKnob(.keepUnisonThroughTails),
                toggleKnob(.shortAttackEnabled),
            ]
        )
        let filter = AUParameterTree.createGroup(
            withIdentifier: "filter",
            name: "Filter",
            children: [
                knob(.filterCutoff, unit: .hertz, flags: [continuous, logarithmic]),
                knob(.filterResonance),
                indexedKnob(.filterType, filters),
                knob(.filterDrive),
                knob(.filterEnvelopeAmount),
                knob(.velocityToCutoff),
                knob(.filterKeyTracking),
                toggleKnob(.combUsesVoiceCutoff),
                toggleKnob(.perVoiceCutoffSources),
            ]
        )
        let lfo = AUParameterTree.createGroup(
            withIdentifier: "lfo",
            name: "LFO",
            children: [
                toggleKnob(.lfoEnabled),
                indexedKnob(.lfoMode, lfoModes),
                knob(.lfoStartPhase),
                knob(.lfoRate, unit: .hertz),
                knob(.lfoDepth),
                indexedKnob(.lfoWaveform, waveforms),
                indexedKnob(.lfoTarget, lfoTargets),
                toggleKnob(.lfo2Enabled),
                indexedKnob(.lfo2Mode, lfoModes),
                knob(.lfo2StartPhase),
                knob(.lfo2Rate, unit: .hertz),
                knob(.lfo2Depth),
                indexedKnob(.lfo2Waveform, waveforms),
                indexedKnob(.lfo2Target, lfoTargets),
            ]
        )
        let effects = AUParameterTree.createGroup(
            withIdentifier: "fx",
            name: "Effects",
            children: [
                // Reverb mix/room drive Apple Reverb, a device-graph node the
                // Audio Unit does not run, so they are not published here.
                knob(.reverbShimmer),
                knob(.chorusRate, unit: .hertz),
                knob(.chorusDepth),
                knob(.chorusMix),
                knob(.delayTime, unit: .seconds),
                knob(.delayFeedback),
                knob(.delayMix),
                toggleKnob(.distortionEnabled),
                knob(.distortionDrive),
                knob(.distortionTone),
                knob(.distortionMix),
                toggleKnob(.phaserEnabled),
                knob(.phaserRate, unit: .hertz),
                knob(.phaserDepth),
                knob(.phaserMix),
                knob(.phaserFeedback),
                knob(.phaserCenterFrequency, unit: .hertz, flags: [continuous, logarithmic]),
                knob(.phaserSpread),
                toggleKnob(.eqEnabled),
                knob(.eqLowGain, unit: .decibels),
                knob(.eqMidGain, unit: .decibels),
                knob(.eqHighGain, unit: .decibels),
                knob(.eqLowFreq, unit: .hertz, flags: [continuous, logarithmic]),
                knob(.eqMidFreq, unit: .hertz, flags: [continuous, logarithmic]),
                knob(.eqHighFreq, unit: .hertz, flags: [continuous, logarithmic]),
                knob(.sendA),
                knob(.sendB),
                indexedKnob(.sendPostInsert, ["Pre", "Post"]),
                toggleKnob(.rotaryEnabled),
                indexedKnob(.rotaryFast, ["Slow", "Fast"]),
                knob(.rotaryHornSlow, unit: .hertz),
                knob(.rotaryHornFast, unit: .hertz),
                knob(.rotaryDrumSlow, unit: .hertz),
                knob(.rotaryDrumFast, unit: .hertz),
                knob(.rotaryDrive),
                knob(.rotaryMix),
                knob(.rotaryAccel, unit: .hertz),
                toggleKnob(.transientEnabled),
                toggleKnob(.busGlueEnabled),
                knob(.transientAttack),
                knob(.transientSustain),
                knob(.transientOutput),
                knob(.transientMix),
            ]
        )
        let performance = AUParameterTree.createGroup(
            withIdentifier: "performance",
            name: "Performance",
            children: [
                knob(.unisonDetune, unit: .cents),
                knob(.unisonSpread),
                knob(.analogDrift),
                knob(.portamento, unit: .seconds),
                knob(.macro1),
                knob(.macro2),
                knob(.macro3),
                knob(.macro4),
                knob(.macro5),
                knob(.macro6),
                knob(.macro7),
                knob(.macro8),
                knob(.pan, unit: .pan),
                toggleKnob(.arpLatch),
                indexedKnob(.velocityCurve, velCurves),
                knob(.velocityToVolume),
                knob(.velocityRangeDb, unit: .decibels),
                knob(.velocityCurveShape),
                indexedKnob(.globalVoiceSourcePolicy, voiceSources),
                toggleKnob(.arpUsesInputVelocity),
                toggleKnob(.legatoUpdatesVelocity),
                toggleKnob(.respondToExpressionCC),
                knob(.aftertouchCurve),
                knob(.aftertouchDeadzone),
                indexedKnob(.glideMode, glideModes),
                toggleKnob(.glideLegatoOnly),
                indexedKnob(.monoPriority, monoPriorities),
                toggleKnob(.mpeEnabled),
                knob(.mpePitchBendRange, unit: .midiNoteNumber),
                indexedKnob(.mpeZone, ["Lower", "Upper"]),
                knob(.mpeMemberChannelCount, unit: .indexed),
            ]
        )
        let filter2 = AUParameterTree.createGroup(
            withIdentifier: "filter2",
            name: "Filter 2",
            children: [
                indexedKnob(.filter2Routing, filter2Routes),
                indexedKnob(.filter2Type, filters),
                knob(.filter2Cutoff, unit: .hertz, flags: [continuous, logarithmic]),
                knob(.filter2Resonance),
                knob(.filter2Balance),
            ]
        )
        let modFollower = AUParameterTree.createGroup(
            withIdentifier: "modFollower",
            name: "Envelope Follower",
            children: [
                knob(.envFollowerAttack, unit: .seconds),
                knob(.envFollowerRelease, unit: .seconds),
            ]
        )
        return AUParameterTree.createTree(withChildren: [
            oscillators, envelopes, filter, lfo, effects, performance, filter2, modFollower,
        ])
    }
}

/// Render-thread state for `SyntAudioUnit`. A final class with stored fields:
/// no Obj-C dispatch and no unowned-self checks per buffer.
final class SyntRenderContext {
    private let engineUnmanaged: Unmanaged<AudioEngine>
    private let parametersUnmanaged: Unmanaged<AddressedParameterStore>
    /// SYNT_20 P1-3: host blocks as one immutable box. Render reads it as a raw word through
    /// `_withUnsafeGuaranteedRef` (no swift_retain/release per buffer, no torn optional write).
    final class HostBlocks {
        let musical: AUHostMusicalContextBlock?
        let transport: AUHostTransportStateBlock?
        init(musical: AUHostMusicalContextBlock?, transport: AUHostTransportStateBlock?) {
            self.musical = musical
            self.transport = transport
        }
    }
    private let hostBlocksBits = Atomic<Int>(0)
    /// Main only. The current box plus the previous one (a render of the previous allocation
    /// may still be finishing when the host re-allocates); older boxes are released.
    private var hostBlocksKeepAlive: [HostBlocks] = []
    var hostBlocksKeepAliveCountForTesting: Int { hostBlocksKeepAlive.count }

    /// Main thread, inside `allocateRenderResources`.
    func installHostBlocks(musical: AUHostMusicalContextBlock?, transport: AUHostTransportStateBlock?) {
        let box = HostBlocks(musical: musical, transport: transport)
        hostBlocksKeepAlive.append(box)
        hostBlocksBits.store(Int(bitPattern: Unmanaged.passUnretained(box).toOpaque()), ordering: .releasing)
        if hostBlocksKeepAlive.count > 2 { hostBlocksKeepAlive.removeFirst(hostBlocksKeepAlive.count - 2) }
    }
    /// Immutable stereo scratch buffer box swapped atomically on re-allocate so an in-flight
    /// render callback finishing a previous allocation never dereferences freed memory.
    final class RenderScratchBox {
        let left: UnsafeMutablePointer<Float>
        let right: UnsafeMutablePointer<Float>
        let capacity: Int
        init(capacity: Int) {
            self.capacity = capacity
            left = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
            right = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
            left.initialize(repeating: 0, count: capacity)
            right.initialize(repeating: 0, count: capacity)
        }
        deinit {
            left.deallocate()
            right.deallocate()
        }
    }
    private let scratchBoxBits = Atomic<Int>(0)
    private var scratchKeepAlive: [RenderScratchBox] = []
    private let renderCapacityAtomic = Atomic<Int>(0)
    var renderCapacity: Int { renderCapacityAtomic.load(ordering: .acquiring) }

    var engine: AudioEngine { engineUnmanaged.takeUnretainedValue() }
    var parameters: AddressedParameterStore { parametersUnmanaged.takeUnretainedValue() }

    init(engine: AudioEngine, parameters: AddressedParameterStore) {
        self.engineUnmanaged = Unmanaged.passUnretained(engine)
        self.parametersUnmanaged = Unmanaged.passUnretained(parameters)
    }

    /// Main thread, inside `allocateRenderResources`.
    func reserve(frames: Int) {
        guard renderCapacity < frames else { return }
        let box = RenderScratchBox(capacity: frames)
        scratchKeepAlive.append(box)
        scratchBoxBits.store(Int(bitPattern: Unmanaged.passUnretained(box).toOpaque()), ordering: .releasing)
        renderCapacityAtomic.store(frames, ordering: .releasing)
        if scratchKeepAlive.count > 2 { scratchKeepAlive.removeFirst(scratchKeepAlive.count - 2) }
    }

    func render(
        actionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        timestamp: UnsafePointer<AudioTimeStamp>,
        frameCount: AUAudioFrameCount,
        outputData: UnsafeMutablePointer<AudioBufferList>,
        events: UnsafePointer<AURenderEvent>?
    ) -> AUAudioUnitStatus {
        let frames = Int(frameCount)
        guard frames > 0 else { return noErr }
        guard frames <= renderCapacity else { return kAudioUnitErr_TooManyFramesToProcess }
        let engine = self.engine
        engine.pullPresetSnapshotRT()
        engine.wavetableEngine1.pullNewWavetableRT()
        engine.wavetableEngine2.pullNewWavetableRT()
        parameters.drain { id, value in engine.applyAddressedParameterRT(id: id, value: value) }
        pullHostTransport()
        schedule(events, timestamp: timestamp, frameCount: frames)
        guard let buffers = bind(outputData, frames: frames) else { return kAudioUnitErr_FormatNotSupported }
        engine.render(frames: frames, intoL: buffers.left, intoR: buffers.right)
        if buffers.mono {
            // One planar channel: explicit (L + R) / 2 downmix.
            let l = buffers.left, r = buffers.right
            for i in 0..<frames { l[i] = (l[i] + r[i]) * 0.5 }
        }
        actionFlags.pointee.remove(.unitRenderAction_OutputIsSilence)
        return noErr
    }

    private func pullHostTransport() {
        var tempo: Double?
        var beatPosition: Double?
        var moving: Bool?
        if let raw = UnsafeRawPointer(bitPattern: hostBlocksBits.load(ordering: .acquiring)) {
            Unmanaged<HostBlocks>.fromOpaque(raw)._withUnsafeGuaranteedRef { blocks in
                if let musical = blocks.musical {
                    var bpm: Double = 0
                    var currentBeat: Double = 0
                    if musical(&bpm, nil, nil, &currentBeat, nil, nil) {
                        tempo = bpm
                        beatPosition = currentBeat
                    }
                }
                if let transport = blocks.transport {
                    var flags = AUHostTransportStateFlags()
                    if transport(&flags, nil, nil, nil) {
                        moving = flags.contains(.moving)
                    }
                }
            }
        }
        engine.adoptHostContext(tempo: tempo, transportMoving: moving, beatPosition: beatPosition)
    }

    /// Audio thread. MIDI bytes are copied into the preallocated schedule.
    private func schedule(_ events: UnsafePointer<AURenderEvent>?, timestamp: UnsafePointer<AudioTimeStamp>, frameCount: Int) {
        var event = events
        let rawSampleTime = timestamp.pointee.mSampleTime
        let start: AUEventSampleTime
        if rawSampleTime.isFinite && rawSampleTime >= Double(Int64.min / 2) && rawSampleTime <= Double(Int64.max / 2) {
            start = AUEventSampleTime(rawSampleTime.rounded(.down))
        } else {
            start = 0
        }
        while let current = event {
            let header = current.pointee.head
            let offset = sampleOffset(eventTime: header.eventSampleTime, bufferStart: start, frameCount: frameCount)
            switch header.eventType {
            case .MIDI:
                let midi = current.pointee.MIDI
                let count = Int(midi.length)
                // SYNT_20 audit P3-11 (documented): only channel/system messages of 1–3 bytes are
                // used. SysEx (`.midiSysEx` events, or `.MIDI` longer than 3 bytes) is dropped:
                // Synt has no SysEx features. UMP type 3 (7-bit SysEx) is skipped likewise.
                if count > 0 && count <= 3 {
                    var data = midi.data
                    withUnsafeBytes(of: &data) { raw in
                        if let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) {
                            engine.enqueueMIDI(base, count: count, sampleOffset: offset)
                        }
                    }
                }
            case .midiEventList:
                scheduleUMP(current, offset: offset)
            case .parameter:
                let parameter = current.pointee.parameter
                engine.enqueueParameter(id: parameter.parameterAddress, value: parameter.value, sampleOffset: offset)
                if let address = SynthParameterAddress(rawValue: parameter.parameterAddress) {
                    parameters.record(parameter.parameterAddress, address.clamped(parameter.value))
                }
            case .parameterRamp:
                let parameter = current.pointee.parameter
                let duration = Int(parameter.rampDurationSampleFrames)
                let startVal = parameters.value(parameter.parameterAddress)
                let endVal = parameter.value
                if duration > 1 {
                    engine.enqueueParameterRamp(
                        id: parameter.parameterAddress,
                        startValue: startVal,
                        endValue: endVal,
                        durationFrames: duration,
                        sampleOffset: offset
                    )
                } else {
                    engine.enqueueParameter(id: parameter.parameterAddress, value: endVal, sampleOffset: offset)
                }
                if let address = SynthParameterAddress(rawValue: parameter.parameterAddress) {
                    parameters.record(parameter.parameterAddress, address.clamped(endVal))
                }
            default:
                break
            }
            event = UnsafePointer(header.next)
        }
    }

    /// Audio thread. Walks the UMP packets in place (no copy of the list, no allocation)
    /// and feeds MIDI 1.0 bytes to the same parser as `.MIDI` events.
    ///
    /// SYNT_20 P2-7 (documented assumption, no behaviour change): every packet of one
    /// `.midiEventList` event lands on the event header's `eventSampleTime` offset.
    /// `MIDIEventPacket.timeStamp` is ignored because, inside an AU render event, its unit and
    /// origin are not specified by the AU API (hosts send one packet per event, each with its own
    /// header time). If a host ever batches packets with distinct times, they collapse onto the
    /// header offset — sample-accurate within the event, never reordered or dropped.
    private func scheduleUMP(_ event: UnsafePointer<AURenderEvent>, offset: Int) {
        let listOffset = MemoryLayout<AUMIDIEventList>.offset(of: \AUMIDIEventList.eventList) ?? 0
        let list = UnsafeRawPointer(event).advanced(by: listOffset)
        let numPackets = list.loadUnaligned(fromByteOffset: MemoryLayout<MIDIEventList>.offset(of: \MIDIEventList.numPackets) ?? 4, as: UInt32.self)
        let wordCountOffset = MemoryLayout<MIDIEventPacket>.offset(of: \MIDIEventPacket.wordCount) ?? 8
        let wordsOffset = MemoryLayout<MIDIEventPacket>.offset(of: \MIDIEventPacket.words) ?? 12
        var packet = list.advanced(by: MemoryLayout<MIDIEventList>.offset(of: \MIDIEventList.packet) ?? 8)
        var bytes: (UInt8, UInt8, UInt8) = (0, 0, 0)
        for _ in 0..<min(Int(numPackets), 256) {
            let rawWordCount = Int(packet.loadUnaligned(fromByteOffset: wordCountOffset, as: UInt32.self))
            guard rawWordCount <= 64 else { break }
            let wordCount = rawWordCount
            let words = packet.advanced(by: wordsOffset)
            var w = 0
            while w < wordCount {
                let word = words.loadUnaligned(fromByteOffset: w * 4, as: UInt32.self)
                let type = Int(word >> 28)
                let size = Self.umpWordCount(type)
                var count = 0
                switch type {
                case 0x1, 0x2:
                    let status = UInt8((word >> 16) & 0xFF)
                    bytes = (status, UInt8((word >> 8) & 0x7F), UInt8(word & 0x7F))
                    count = Self.midi1Length(status)
                case 0x4 where w + 1 < wordCount:
                    let data = words.loadUnaligned(fromByteOffset: (w + 1) * 4, as: UInt32.self)
                    if let message = Self.midi2NoteMessage(word, data) {
                        if let command = AudioEngine.command(
                            for: message,
                            mpeEnabled: engine.cachedMpeEnabled,
                            zone: engine.cachedMpeZone,
                            memberCount: engine.cachedMpeMemberChannelCount
                        ) {
                            engine.enqueueScheduled(command, sampleOffset: offset)
                        }
                        count = 0
                    } else {
                        (bytes, count) = Self.midi2ToMidi1(word, data)
                    }
                default:
                    break
                }
                if count > 0 {
                    withUnsafeBytes(of: &bytes) { raw in
                        if let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) {
                            engine.enqueueMIDI(base, count: count, sampleOffset: offset)
                        }
                    }
                }
                w += size
            }
            packet = words.advanced(by: wordCount * 4)
        }
    }

    @inline(__always)
    static func umpWordCount(_ type: Int) -> Int {
        switch type {
        case 0x0, 0x1, 0x2, 0x6, 0x7: return 1
        case 0x3, 0x4, 0x8, 0x9, 0xA: return 2
        case 0xB, 0xC: return 3
        default: return 4
        }
    }

    @inline(__always)
    static func midi1Length(_ status: UInt8) -> Int {
        switch status & 0xF0 {
        case 0x80, 0x90, 0xA0, 0xB0, 0xE0: return 3
        case 0xC0, 0xD0: return 2
        case 0xF0:
            switch status {
            case 0xF2: return 3
            case 0xF1, 0xF3: return 2
            case 0xF0, 0xF7: return 0
            default: return 1
            }
        default: return 0
        }
    }

    /// Top 16 bits of a MIDI 2.0 velocity word, as 0…1. `0x8000 / 65535` is just over 0.5.
    static func midi2Velocity16(_ word1: UInt32) -> Float {
        Float(word1 >> 16) / 65535
    }

    /// MIDI 2.0 channel-voice note on/off with the 16-bit velocity kept.
    /// Any other opcode returns nil so the caller still uses `midi2ToMidi1`.
    static func midi2NoteMessage(_ word0: UInt32, _ word1: UInt32) -> MIDIMessage? {
        guard (word0 >> 28) & 0xF == 0x4 else { return nil }
        let opcode = UInt8((word0 >> 20) & 0xF)
        let channel = UInt8((word0 >> 16) & 0xF)
        let note = UInt8((word0 >> 8) & 0x7F)
        let vel16 = word1 >> 16
        switch opcode {
        case 0x9:
            if vel16 == 0 {
                return .noteOff(note: note, velocity: 0.5, channel: channel)
            }
            return .noteOn(note: note, velocity: midi2Velocity16(word1), channel: channel)
        case 0x8:
            return .noteOff(note: note, velocity: midi2Velocity16(word1), channel: channel)
        default:
            return nil
        }
    }

    /// MIDI 2.0 channel voice (UMP type 4) down to MIDI 1.0 bytes.
    static func midi2ToMidi1(_ word0: UInt32, _ word1: UInt32) -> ((UInt8, UInt8, UInt8), Int) {
        let opcode = UInt8((word0 >> 20) & 0xF)
        let channel = UInt8((word0 >> 16) & 0xF)
        let index = UInt8((word0 >> 8) & 0x7F)
        let status = (opcode << 4) | channel
        switch opcode {
        case 0x8, 0x9:
            var velocity = UInt8(word1 >> 25)
            if opcode == 0x9 && velocity == 0 && (word1 >> 16) != 0 { velocity = 1 }
            return ((status, index, velocity), 3)
        case 0xA, 0xB:
            return ((status, index, UInt8(word1 >> 25)), 3)
        case 0xC:
            return ((status, UInt8((word1 >> 24) & 0x7F), 0), 2)
        case 0xD:
            return ((status, UInt8(word1 >> 25), 0), 2)
        case 0xE:
            let bend = word1 >> 18
            return ((status, UInt8(bend & 0x7F), UInt8((bend >> 7) & 0x7F)), 3)
        default:
            return ((0, 0, 0), 0)
        }
    }

    private func sampleOffset(eventTime: AUEventSampleTime, bufferStart: AUEventSampleTime, frameCount: Int) -> Int {
        if eventTime == AUEventSampleTimeImmediate { return 0 }
        if eventTime <= bufferStart { return 0 }
        let (diff, overflow) = eventTime.subtractingReportingOverflow(bufferStart)
        if overflow || diff >= Int64(frameCount) { return frameCount }
        return Int(diff)
    }

    /// Deinterleaved Float32 only (the bus format). Interleaved buffers are refused.
    private func bind(_ outputData: UnsafeMutablePointer<AudioBufferList>, frames: Int) -> (left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, mono: Bool)? {
        guard let rawBox = UnsafeRawPointer(bitPattern: scratchBoxBits.load(ordering: .acquiring)) else { return nil }
        var scratchL: UnsafeMutablePointer<Float>?
        var scratchR: UnsafeMutablePointer<Float>?
        var cap = 0
        Unmanaged<RenderScratchBox>.fromOpaque(rawBox)._withUnsafeGuaranteedRef { box in
            scratchL = box.left
            scratchR = box.right
            cap = box.capacity
        }
        guard let renderLeft = scratchL, let renderRight = scratchR, frames <= cap else { return nil }
        let buffers = UnsafeMutableAudioBufferListPointer(outputData)
        guard buffers.count >= 1 else { return nil }
        for i in 0..<min(2, buffers.count) where buffers[i].mNumberChannels != 1 {
            return nil
        }
        let byteCount = UInt32(frames * MemoryLayout<Float>.size)
        if buffers[0].mData == nil {
            buffers[0].mData = UnsafeMutableRawPointer(renderLeft)
            buffers[0].mDataByteSize = byteCount
        } else if buffers[0].mDataByteSize < byteCount {
            return nil
        }
        let left = buffers[0].mData!.assumingMemoryBound(to: Float.self)
        guard buffers.count >= 2 else { return (left, renderRight, true) }
        if buffers[1].mData == nil {
            buffers[1].mData = UnsafeMutableRawPointer(renderRight)
            buffers[1].mDataByteSize = byteCount
        } else if buffers[1].mDataByteSize < byteCount {
            return nil
        }
        return (left, buffers[1].mData!.assumingMemoryBound(to: Float.self), false)
    }
}
