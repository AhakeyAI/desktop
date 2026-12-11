import AppKit
import Combine
import Darwin
import Foundation
import AhaKeyConfigShared
import VibeBar

enum VibeBarVisibilityPreference {
    static let enabledKey = "vibeBar.enabled"
}

/// 仅记录已通过当前设备 WS3 读回且元数据校验一致的已确认自定义画面，
/// 与虚拟键盘（AhaKeyStudioView.managedCanvasScreen）的确认口径保持一致，
/// 避免灵动岛显示尚未写入或未核对的本地草稿。
@MainActor
final class StudioConfirmedLCDArtworkStore: ObservableObject {
    static let shared = StudioConfirmedLCDArtworkStore()

    private struct Key: Hashable {
        let deviceID: String
        let mode: AhaKeyModeSlot
    }

    @Published private(set) var revision: UInt64 = 0
    private var confirmedPNGByKey: [Key: Data] = [:]

    func update(
        deviceID: String,
        display: WS3DisplaySnapshot,
        drafts: [UInt8: StudioResourceInspectorModel.Draft],
        unconfirmed: Set<UInt8>
    ) {
        var changed = false
        let resourcesByID = Dictionary(uniqueKeysWithValues: display.resources.map { ($0.id, $0) })
        for mode in AhaKeyModeSlot.allCases {
            let idleEntry = UInt8(mode.rawValue * 4)
            let key = Key(deviceID: deviceID, mode: mode)
            let next: Data?
            if let actual = resourcesByID[idleEntry],
               actual.reportsValidUserResource,
               !unconfirmed.contains(idleEntry),
               let draft = drafts[idleEntry],
               let png = draft.previewPNG, !png.isEmpty,
               WS3ResourceMetadataComparison(payload: draft.payload, resource: actual) == .matches {
                next = png
            } else {
                next = nil
            }
            if confirmedPNGByKey[key] != next {
                confirmedPNGByKey[key] = next
                changed = true
            }
        }
        if changed {
            revision &+= 1
        }
    }

    func confirmedArtwork(deviceID: String?, mode: AhaKeyModeSlot) -> Data? {
        guard let deviceID else { return nil }
        return confirmedPNGByKey[Key(deviceID: deviceID, mode: mode)]
    }

    func resetForTesting() {
        confirmedPNGByKey.removeAll()
        revision = 0
    }
}

@MainActor
final class VibeBarBridge {
    struct FileFingerprint: Equatable {
        let mtimeSec: Int
        let mtimeNsec: Int
        let size: Int64
        let inode: UInt64

        static func capture(path: String) -> Self? {
            var st = stat()
            guard stat(path, &st) == 0 else { return nil }
            return Self(
                mtimeSec: st.st_mtimespec.tv_sec,
                mtimeNsec: st.st_mtimespec.tv_nsec,
                size: st.st_size,
                inode: st.st_ino
            )
        }
    }

    enum LCDArtwork: Equatable {
        case imageData(Data)
        case path(String?, FileFingerprint?)
    }

    let state = VibeBarState()
    private var cancellables = Set<AnyCancellable>()
    private var lastAppliedArtwork: LCDArtwork?
    private var taskOverviewReadInFlight = false

    func attach(
        bleManager: AhaKeyBLEManager,
        onOpenMainWindow: @escaping () -> Void,
        onOpenDestination: @escaping (StudioDestination) -> Void
    ) {
        attach(
            bleManager: bleManager,
            voiceRelay: .shared,
            nativeSpeech: .shared,
            onOpenMainWindow: onOpenMainWindow,
            onOpenDestination: onOpenDestination
        )
    }

    func attach(
        bleManager: AhaKeyBLEManager,
        voiceRelay: VoiceRelayService,
        nativeSpeech: NativeSpeechTranscriptionService,
        onOpenMainWindow: @escaping () -> Void,
        onOpenDestination: @escaping (StudioDestination) -> Void
    ) {
        cancellables.removeAll()
        _ = try? AgentManager.shared.prepareHookEntry()
        state.onOpenMainWindow = onOpenMainWindow
        state.onOpenDevice = { onOpenDestination(.device) }
        state.onOpenLever = { onOpenDestination(.lever) }
        state.onOpenVoice = { onOpenDestination(.voice) }
        state.onOpenAgentWindow = { [weak self] in
            guard let activity = LatestHookActivity.load(),
                  StudioHarnessWindowActivator.activate(activity: activity) else {
                onOpenMainWindow()
                return
            }
            self?.updateAgentActivity()
        }

        let agentManager = AgentManager.shared
        Publishers.CombineLatest(
            bleManager.$coreSnapshot.map(\.isConnected).removeDuplicates(),
            agentManager.$isAgentBLEConnected.removeDuplicates()
        )
        .map { $0 || $1 }
        .removeDuplicates()
        .receive(on: RunLoop.main)
        .sink { [weak self] in self?.state.keyboardConnected = $0 }
        .store(in: &cancellables)

        Publishers.CombineLatest3(
            bleManager.$coreSnapshot.map(\.batteryLevel).removeDuplicates(),
            bleManager.$agentBatteryLevel.removeDuplicates(),
            agentManager.$isAgentBLEConnected.removeDuplicates()
        )
        .map { _ in bleManager.batteryLevelForDisplay }
        .removeDuplicates()
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in self?.updateTelemetry(bleManager: bleManager) }
        .store(in: &cancellables)

        Publishers.CombineLatest3(
            bleManager.$coreSnapshot.map(\.deviceName).removeDuplicates(),
            bleManager.$agentKeyboardIdentity.removeDuplicates(),
            agentManager.$isAgentBLEConnected.removeDuplicates()
        )
        .map { _ in bleManager.deviceNameForDisplay }
        .removeDuplicates()
        .receive(on: RunLoop.main)
        .sink { [weak self] in self?.state.deviceName = $0 }
        .store(in: &cancellables)

        Publishers.CombineLatest4(
            bleManager.$coreSnapshot.map(\.isConnected).removeDuplicates(),
            bleManager.$coreSnapshot.map(\.switchState).removeDuplicates(),
            bleManager.$agentSwitchState.removeDuplicates(),
            agentManager.$isAgentBLEConnected.removeDuplicates()
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _, _, _ in
            self?.updateTelemetry(bleManager: bleManager)
        }
        .store(in: &cancellables)

        voiceRelay.$isListening
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.state.voiceListening = $0 }
            .store(in: &cancellables)

        Publishers.CombineLatest(
            nativeSpeech.$isRecording,
            nativeSpeech.$isLongPressRecording
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] recording, longPress in
            self?.state.voiceRecording = recording || longPress
        }
        .store(in: &cancellables)

        Publishers.CombineLatest4(
            bleManager.$coreSnapshot.map(\.workMode).removeDuplicates(),
            bleManager.$agentWorkMode.removeDuplicates(),
            bleManager.$agentKeyboardIdentity.removeDuplicates(),
            StudioConfirmedLCDArtworkStore.shared.$revision.removeDuplicates()
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _, _, _ in
            self?.updateLCDArtwork(bleManager: bleManager)
        }
        .store(in: &cancellables)

        Timer.publish(every: 1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.updateAgentActivity()
                self?.updateTelemetry(bleManager: bleManager)
                self?.updateLCDArtwork(bleManager: bleManager)
                self?.updateHookLights(bleManager: bleManager, agentManager: agentManager)
            }
            .store(in: &cancellables)
        updateAgentActivity()
        updateTelemetry(bleManager: bleManager)
        updateLCDArtwork(bleManager: bleManager)
        updateHookLights(bleManager: bleManager, agentManager: agentManager)
    }

    static func batteryLevel(coreBattery: Int, coreConnected: Bool, coreHasProtocolReadback: Bool,
                             agentBattery: Int?, agentConnected: Bool) -> Int? {
        if agentConnected, let agentBattery { return agentBattery }
        if coreConnected, coreHasProtocolReadback { return coreBattery }
        return nil
    }

    static func resolveLCDArtwork(
        mode: AhaKeyModeSlot,
        syncedDraft: AhaKeyStudioDraft?,
        confirmedWS3PNG: Data?,
        fingerprint: (String) -> FileFingerprint? = { FileFingerprint.capture(path: $0) },
        defaultAssetPath: (AhaKeyModeSlot) -> String? = { DefaultOLEDAssets.bundledAssetPath(for: $0) }
    ) -> LCDArtwork {
        if let confirmedWS3PNG, !confirmedWS3PNG.isEmpty {
            return .imageData(confirmedWS3PNG)
        }
        if let customPath = syncedDraft?.draft(for: mode).oled.localAssetPath,
           let fileFingerprint = fingerprint(customPath) {
            return .path(customPath, fileFingerprint)
        }
        let fallbackPath = defaultAssetPath(mode) ?? defaultAssetPath(.mode0)
        return .path(fallbackPath, fallbackPath.flatMap(fingerprint))
    }

    private func updateLCDArtwork(bleManager: AhaKeyBLEManager) {
        let mode = AhaKeyModeSlot(rawValue: bleManager.workModeForDisplay ?? 0) ?? .mode0
        let deviceID = bleManager.deviceUUIDForDisplay
        let scope = StudioDeviceScope(deviceID)
        let syncedDraft = AhaKeyStudioStore.loadSynced(scope: scope)
        let confirmedPNG = StudioConfirmedLCDArtworkStore.shared.confirmedArtwork(deviceID: deviceID, mode: mode)
        let resolved = Self.resolveLCDArtwork(
            mode: mode,
            syncedDraft: syncedDraft,
            confirmedWS3PNG: confirmedPNG
        )
        guard resolved != lastAppliedArtwork else { return }
        lastAppliedArtwork = resolved
        switch resolved {
        case .imageData(let data):
            state.lcdArtworkImage = NSImage(data: data)
            state.lcdArtworkPath = nil
        case .path(let path, _):
            state.lcdArtworkImage = nil
            state.lcdArtworkPath = path
            state.lcdArtworkRevision &+= 1
        }
    }

    private func updateTelemetry(bleManager: AhaKeyBLEManager) {
        state.batteryLevel = bleManager.batteryLevelForDisplay
        state.telemetryIsStale = bleManager.telemetryIsStaleForDisplay
        let modeName = bleManager.workModeForDisplay.flatMap { AhaKeyModeSlot(rawValue: $0)?.defaultName }
        if state.keyboardModeName != modeName { state.keyboardModeName = modeName }
        if let switchState = bleManager.switchStateForDisplay {
            state.leverKnown = true
            state.leverIsAuto = switchState == 0
        } else {
            state.leverKnown = false
            state.leverIsAuto = false
        }
    }

    static func agentIsWorking(activity: LatestHookActivity?) -> Bool {
        activity?.isTaskActive ?? false
    }

    static func hookTaskStates(overview: WS3TaskOverview?) -> (isMulti: Bool, states: [VibeBarHookTaskState?]) {
        guard let overview, overview.connected, overview.requestedMode == .multi else {
            return (false, Array(repeating: nil, count: 4))
        }
        var states: [VibeBarHookTaskState?] = Array(repeating: nil, count: 4)
        for task in overview.tasks where (0..<4).contains(task.slot) {
            switch task.state {
            case .running: states[task.slot] = .running
            case .waiting: states[task.slot] = .waiting
            case .done: states[task.slot] = .done
            }
        }
        return (true, states)
    }

    private func updateHookLights(bleManager: AhaKeyBLEManager, agentManager: AgentManager) {
        let singleState = bleManager.liveIDEStateValue ?? state.agentStateValue
        if state.hookSingleStateValue != singleState { state.hookSingleStateValue = singleState }
        let lightMode = bleManager.lightModeForDisplay
        if state.hookLightMode != lightMode { state.hookLightMode = lightMode }
        guard state.agentIsWorking else {
            if state.hookPresentationIsMulti { state.hookPresentationIsMulti = false }
            let empty: [VibeBarHookTaskState?] = Array(repeating: nil, count: 4)
            if state.hookTaskStates != empty { state.hookTaskStates = empty }
            return
        }
        if agentManager.bluetoothConnectionOwner == .ahaKeyStudio {
            applyHookOverview(bleManager.studioPresentation.overview)
            return
        }
        guard !taskOverviewReadInFlight else { return }
        taskOverviewReadInFlight = true
        Task { @MainActor [weak self] in
            let overview = await agentManager.readTaskOverview()
            guard let self else { return }
            self.taskOverviewReadInFlight = false
            guard self.state.agentIsWorking else { return }
            self.applyHookOverview(overview)
        }
    }

    private func applyHookOverview(_ overview: WS3TaskOverview?) {
        let mapped = Self.hookTaskStates(overview: overview)
        if state.hookPresentationIsMulti != mapped.isMulti { state.hookPresentationIsMulti = mapped.isMulti }
        if state.hookTaskStates != mapped.states { state.hookTaskStates = mapped.states }
    }

    private func updateAgentActivity() {
        let activity = LatestHookActivity.load()
        let name = activity?.presentationClient.displayName
        if state.agentName != name {
            state.agentName = name
            state.agentIcon = StudioHookIconImage.named(activity?.presentationClient.rawValue)
        }
        let isWorking = Self.agentIsWorking(activity: activity)
        if state.agentIsWorking != isWorking { state.agentIsWorking = isWorking }
        let stateValue = activity?.stateValue
        if state.agentStateValue != stateValue { state.agentStateValue = stateValue }
        let isCompleted = activity?.isTaskCompleted ?? false
        if state.agentIsCompleted != isCompleted { state.agentIsCompleted = isCompleted }
        let artworkPath = DefaultOLEDAssets.bundledAssetPath(forName: "claude-heart-transparent")
        if state.agentArtworkPath != artworkPath { state.agentArtworkPath = artworkPath }
    }
}
