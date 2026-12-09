import Combine
import Foundation
import AhaKeyConfigShared
import VibeBar

enum VibeBarVisibilityPreference {
    static let enabledKey = "vibeBar.enabled"
}

@MainActor
final class VibeBarBridge {
    let state = VibeBarState()
    private var cancellables = Set<AnyCancellable>()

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
        .map { coreBattery, agentBattery, agentConnected in
            Self.batteryLevel(coreBattery: coreBattery,
                coreConnected: bleManager.isConnected,
                coreHasProtocolReadback: bleManager.coreSnapshot.hasProtocolBatteryReadback,
                agentBattery: agentBattery,
                agentConnected: agentConnected)
        }
        .removeDuplicates()
        .receive(on: RunLoop.main)
        .sink { [weak self] in self?.state.batteryLevel = $0 }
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
        .sink { [weak self] connected, _, _, agentConnected in
            guard let self else { return }
            if connected || agentConnected, let switchState = bleManager.switchStateForDisplay {
                self.state.leverKnown = true
                self.state.leverIsAuto = switchState == 0
            } else {
                self.state.leverKnown = false
                self.state.leverIsAuto = false
            }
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

        Timer.publish(every: 1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.updateAgentActivity()
                self?.updateLCDArtwork(bleManager: bleManager)
            }
            .store(in: &cancellables)
        updateAgentActivity()
        updateLCDArtwork(bleManager: bleManager)
    }

    static func batteryLevel(coreBattery: Int, coreConnected: Bool, coreHasProtocolReadback: Bool,
                             agentBattery: Int?, agentConnected: Bool) -> Int? {
        if agentConnected, let agentBattery { return agentBattery }
        if coreConnected, coreHasProtocolReadback { return coreBattery }
        return nil
    }

    private func updateLCDArtwork(bleManager: AhaKeyBLEManager) {
        let mode = AhaKeyModeSlot(rawValue: bleManager.workModeForDisplay ?? 0) ?? .mode0
        let scope = StudioDeviceScope(bleManager.deviceUUIDForDisplay)
        let draft = AhaKeyStudioStore.load(scope: scope) ?? .default
        state.lcdArtworkPath = draft.draft(for: mode).oled.localAssetPath
            ?? DefaultOLEDAssets.bundledAssetPath(for: mode)
    }

    private func updateAgentActivity() {
        let activity = LatestHookActivity.load()
        state.agentIcon = StudioHookIconImage.named(activity?.presentationClient.rawValue)
        state.agentName = activity?.presentationClient.displayName
    }
}
