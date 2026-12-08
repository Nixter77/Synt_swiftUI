//
//  SyntAUViewController.swift
//  SyntAUv3
//
//  Principal class. Hosts the control grid and talks to the parameter tree.
//

import AudioToolbox
import CoreAudioKit
import SwiftUI
import Combine
import SynthCore

@objc(SyntAUViewController)
public final class SyntAUViewController: AUViewController, AUAudioUnitFactory {
    private var surface: AUParameterSurface?
    private var hostingView: NSView?
    private weak var hostedSurface: AUParameterSurface?
    private nonisolated let pendingUnitLock = NSLock()
    private nonisolated(unsafe) var pendingAudioUnit: SyntAudioUnit?

    /// Main thread only (NSViewController asserts off main). Use `requestPreferredSize()` elsewhere.
    private func applyPreferredSize() {
        dispatchPrecondition(condition: .onQueue(.main))
        let layout = surface?.layout ?? .compact
        let zoom = surface?.zoom ?? .p100
        let size = AUPluginMetrics.preferredSize(layout: layout, zoom: zoom)
        preferredContentSize = NSSize(width: size.width, height: size.height)
    }

    private func requestPreferredSize() {
        PluginMainThread.perform { [weak self] in
            MainActor.assumeIsolated {
                self?.applyPreferredSize()
            }
        }
    }

    public override init(nibName nibNameOrNil: NSNib.Name?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        requestPreferredSize()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        requestPreferredSize()
    }

    public nonisolated func createAudioUnit(with componentDescription: AudioComponentDescription) throws -> AUAudioUnit {
        let unit = try SyntAudioUnit(componentDescription: componentDescription, options: [])
        pendingUnitLock.lock()
        pendingAudioUnit = unit
        pendingUnitLock.unlock()
        // The host calls this from the extension XPC queue. Every AppKit/SwiftUI
        // touch (AUParameterSurface, size, hosting view) must happen on main.
        PluginMainThread.perform { [weak self] in
            MainActor.assumeIsolated {
                self?.attachPendingAudioUnitOnMain()
            }
        }
        return unit
    }

    /// Main thread only. Consumes any pending audio unit, builds the `@MainActor`
    /// parameter surface once, sets preferredContentSize, and attaches the hosting
    /// view once `isViewLoaded` is true. Shared by `createAudioUnit` and `viewDidLoad`.
    @MainActor
    private func attachPendingAudioUnitOnMain() {
        dispatchPrecondition(condition: .onQueue(.main))
        pendingUnitLock.lock()
        let unit = pendingAudioUnit
        pendingAudioUnit = nil
        pendingUnitLock.unlock()

        if let unit {
            let newSurface = AUParameterSurface(audioUnit: unit)
            newSurface.onChromeChange = { [weak self] in self?.requestPreferredSize() }
            self.surface = newSurface
        }
        applyPreferredSize()
        if let surface {
            installHostingView(for: surface)
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        attachPendingAudioUnitOnMain()
    }

    public override func viewWillAppear() {
        super.viewWillAppear()
        applyPreferredSize()
    }

    private func installHostingView(for surface: AUParameterSurface) {
        guard isViewLoaded else { return }
        // createAudioUnit and viewDidLoad both land here; build the view once per surface.
        if hostingView != nil && hostedSurface === surface { return }
        hostingView?.removeFromSuperview()
        let root = PluginScreen(surface: surface)
        let hosted = NSHostingView(rootView: root)
        hosted.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosted)
        NSLayoutConstraint.activate([
            hosted.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosted.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosted.topAnchor.constraint(equalTo: view.topAnchor),
            hosted.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        hostingView = hosted
        hostedSurface = surface
        applyPreferredSize()
    }
}

/// Knob edits call `setValue(_:originator:)`. Host automation arrives through the observer token.
@MainActor
final class AUParameterSurface: ObservableObject {
    @Published private(set) var preset: SynthPreset
    @Published private(set) var zoom: PluginZoom
    @Published private(set) var layout: PluginLayout
    /// SYNT_19 R15-8: controller MPE override (nil = none).
    @Published private(set) var mpeOverrideSummary: String?
    /// Per-instance undo/redo history so multiple AUv3 instances in one DAW never clobber each other.
    let history = PatchHistoryManager()
    private var mpeSummaryCancellable: AnyCancellable?
    private let audioUnit: SyntAudioUnit
    let liveModulation: LiveModulationSnapshot
    private var observerToken: AUParameterObserverToken?
    private var stateObserver: NSObjectProtocol?
    private var chromeObserver: NSObjectProtocol?
    private var applyingFromHost = false
    /// Coalesced host automation updates (~60 Hz UI refresh instead of rebuilding SwiftUI per packet).
    private var pendingHostUpdates: [SynthParameterAddress: AUValue] = [:]
    private var hostFlushScheduled = false
    var onChromeChange: (() -> Void)?

    var respondsToProgramChange: Bool {
        get { audioUnit.respondsToProgramChange }
        set {
            audioUnit.respondsToProgramChange = newValue
            objectWillChange.send()
        }
    }

    var keyboardTouch: KeyboardTouch {
        get { audioUnit.keyboardTouch }
        set {
            audioUnit.keyboardTouch = newValue
            objectWillChange.send()
        }
    }

    var globalExpressionCC: Bool {
        get { audioUnit.globalExpressionCC }
        set {
            audioUnit.globalExpressionCC = newValue
            objectWillChange.send()
        }
    }

    var meteringState: AtomicMeteringState { audioUnit.meteringState }

    init(audioUnit: SyntAudioUnit) {
        self.audioUnit = audioUnit
        self.liveModulation = audioUnit.liveModulation
        self.preset = audioUnit.uiPreset
        self.zoom = audioUnit.uiZoom
        self.layout = audioUnit.uiLayout
        self.mpeOverrideSummary = audioUnit.controllerMPEOverrideSummary
        mpeSummaryCancellable = audioUnit.controllerMPEOverrideSummaryPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.mpeOverrideSummary = $0 }
        // Host loaded a whole state: re-read everything, not just addressed knobs.
        stateObserver = NotificationCenter.default.addObserver(
            forName: SyntAudioUnit.stateDidChangeNotification,
            object: audioUnit,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.preset = self.audioUnit.uiPreset
                self.zoom = self.audioUnit.uiZoom
                self.layout = self.audioUnit.uiLayout
                self.onChromeChange?()
            }
        }
        chromeObserver = NotificationCenter.default.addObserver(
            forName: SyntAudioUnit.chromeDidChangeNotification,
            object: audioUnit,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.zoom = self.audioUnit.uiZoom
                self.layout = self.audioUnit.uiLayout
                self.onChromeChange?()
            }
        }
        guard let tree = audioUnit.parameterTree else { return }
        observerToken = tree.token(byAddingParameterObserver: { [weak self] address, value in
            let apply: () -> Void = {
                self?.hostSet(address: address, value: value)
            }
            if Thread.isMainThread {
                apply()
            } else {
                DispatchQueue.main.async(execute: apply)
            }
        })
    }

    deinit {
        if let stateObserver {
            NotificationCenter.default.removeObserver(stateObserver)
        }
        if let chromeObserver {
            NotificationCenter.default.removeObserver(chromeObserver)
        }
        if let observerToken, let tree = audioUnit.parameterTree {
            tree.removeParameterObserver(observerToken)
        }
    }

    func userSetPreset(_ newValue: SynthPreset) {
        let old = preset
        preset = newValue
        history.recordChange(from: old, to: newValue)
        guard !applyingFromHost, let tree = audioUnit.parameterTree, let observerToken else { return }
        for address in SynthParameterAddress.allCases {
            let before = old.parameterValue(for: address)
            let after = newValue.parameterValue(for: address)
            if before != after {
                if let param = tree.parameter(withAddress: address.rawValue) {
                    param.setValue(after, originator: observerToken)
                } else {
                    // Unpublished addressed params (e.g. Reverb Mix/Room) bypass the AU tree
                    // while still reaching RT DSP and fullState.
                    audioUnit.setUnpublishedAddressedParameter(address, value: after)
                }
            }
        }
        if old.withAddressedKnobsParked() != newValue.withAddressedKnobsParked() {
            audioUnit.adoptNonAddressedFields(of: newValue)
        }
    }

    func performUndo() {
        if let (restored, _) = history.undo() {
            userSetPreset(restored)
        }
    }

    func performRedo() {
        if let (restored, _) = history.redo() {
            userSetPreset(restored)
        }
    }

    private func hostSet(address: AUParameterAddress, value: AUValue) {
        guard let parameter = SynthParameterAddress(rawValue: address) else { return }
        pendingHostUpdates[parameter] = value
        guard !hostFlushScheduled else { return }
        hostFlushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
            MainActor.assumeIsolated {
                self?.flushPendingHostUpdates()
            }
        }
    }

    private func flushPendingHostUpdates() {
        hostFlushScheduled = false
        guard !pendingHostUpdates.isEmpty else { return }
        let updates = pendingHostUpdates
        pendingHostUpdates.removeAll(keepingCapacity: true)
        applyingFromHost = true
        var next = preset
        for (parameter, value) in updates {
            next.setParameterValue(value, for: parameter)
        }
        preset = next
        applyingFromHost = false
    }

    func resetControllerMPEOverrides() { audioUnit.resetControllerMPEOverrides() }

    func setZoom(_ zoom: PluginZoom) {
        audioUnit.uiZoom = zoom
        self.zoom = zoom
        onChromeChange?()
    }
}

private struct PluginScreen: View {
    @ObservedObject var surface: AUParameterSurface
    @ObservedObject private var history: PatchHistoryManager
    @StateObject private var themeStore = ThemeStore()

    private let topBarHeight: CGFloat = 28

    init(surface: AUParameterSurface) {
        self.surface = surface
        self._history = ObservedObject(wrappedValue: surface.history)
    }

    var body: some View {
        let theme = Theme.all[themeStore.id]
        let baseSize = AUPluginMetrics.preferredSize(layout: surface.layout, zoom: .p100)
        GeometryReader { geo in
            let scaleX = max(geo.size.width, 1) / max(baseSize.width, 1)
            let scaleY = max(geo.size.height, 1) / max(baseSize.height, 1)
            let scale = min(scaleX, scaleY)

            ZStack(alignment: .topLeading) {
                theme.bg.ignoresSafeArea()

                VStack(spacing: 0) {
                    topUtilityBar(theme: theme)
                        .frame(height: topBarHeight)

                    SynthControlGrid(
                        preset: Binding(
                            get: { surface.preset },
                            set: { surface.userSetPreset($0) }
                        ),
                        layout: surface.layout,
                        metering: surface.meteringState
                    )
                    .frame(width: baseSize.width, height: max(1, baseSize.height - topBarHeight), alignment: .top)
                }
                .frame(width: baseSize.width, height: baseSize.height, alignment: .topLeading)
                .scaleEffect(scale, anchor: .topLeading)
            }
        }
        .environment(\.theme, theme)
        .environment(\.liveModulation, surface.liveModulation)
        .environment(\.patchHistory, surface.history)
        .environmentObject(themeStore)
        .preferredColorScheme(themeStore.id == .studio ? .dark : .light)
        .onAppear {
            let activeSurface = surface
            surface.history.registerPresetProvider { [weak activeSurface] in
                activeSurface?.preset ?? .defaultPreset
            }
        }
    }

    private func topUtilityBar(theme: Theme) -> some View {
        HStack(spacing: 8) {
            Text("SYNT")
                .font(theme.monoFont(size: 11, weight: .bold))
                .foregroundStyle(
                    LinearGradient(
                        colors: [theme.logoA, theme.logoB],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )

            Text(surface.preset.name)
                .themeCaption(theme, size: 10, weight: .semibold)
                .foregroundColor(theme.textDim)
                .lineLimit(1)

            Spacer(minLength: 8)

            DynamicsStatusReadout(metering: surface.meteringState)

            HStack(spacing: 2) {
                Button {
                    surface.performUndo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(history.canUndo ? theme.text : theme.textFaint)
                        .padding(4)
                }
                .buttonStyle(.plain)
                .disabled(!history.canUndo)
                .help("Undo")

                Button {
                    surface.performRedo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(history.canRedo ? theme.text : theme.textFaint)
                        .padding(4)
                }
                .buttonStyle(.plain)
                .disabled(!history.canRedo)
                .help("Redo")
            }

            ThemePickerMenu()

            Menu {
                ForEach(PluginZoom.allCases, id: \.self) { zoom in
                    Button("\(zoom.rawValue)%") { surface.setZoom(zoom) }
                }
            } label: {
                Text("\(surface.zoom.rawValue)%")
                    .font(theme.monoFont(size: 10, weight: .semibold))
                    .foregroundColor(theme.textDim)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Zoom")
            .accessibilityIdentifier("pluginZoomMenu")

            Menu {
                Toggle("Program Change", isOn: Binding(
                    get: { surface.respondsToProgramChange },
                    set: { surface.respondsToProgramChange = $0 }
                ))
                PerformanceSettingsToggles(
                    touch: Binding(
                        get: { surface.keyboardTouch },
                        set: { surface.keyboardTouch = $0 }
                    ),
                    respondToExpression: Binding(
                        get: { surface.globalExpressionCC },
                        set: { surface.globalExpressionCC = $0 }
                    ),
                    onChange: {
                        PerformanceSettings.save(
                            touch: surface.keyboardTouch,
                            expression: surface.globalExpressionCC
                        )
                    }
                )
                if let summary = surface.mpeOverrideSummary {
                    Divider()
                    Text(summary)
                    Button("Reset to My Settings") { surface.resetControllerMPEOverrides() }
                        .accessibilityIdentifier("pluginResetMPEOverrides")
                }
            } label: {
                Image(systemName: surface.mpeOverrideSummary == nil ? "gearshape" : "gearshape.fill")
                    .font(.system(size: 12))
                    .foregroundColor(theme.textDim)
                    .padding(4)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Settings")
        }
        .padding(.horizontal, 10)
        .background(theme.panel)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.border)
                .frame(height: 1)
        }
    }
}
