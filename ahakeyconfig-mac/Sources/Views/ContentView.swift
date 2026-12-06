import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var bleManager: AhaKeyBLEManager
    @State private var lastIdentifiedDevice: String?
    @StateObject private var voiceRelay = VoiceRelayService.shared
    @StateObject private var nativeSpeech = NativeSpeechTranscriptionService.shared
    @AppStorage(UnifiedOnboardingStorage.completedKey) private var unifiedOnboardingCompleted = false

    var body: some View {
        ZStack {
            if shouldShowUnifiedOnboarding {
                UnifiedAhaKeyOnboardingView(
                    permissionState: onboardingPermissionState,
                    actions: onboardingActions
                ) { _, _ in
                    unifiedOnboardingCompleted = true
                    voiceRelay.suppressPermissionOnboarding(for: 60)
                }
                .modifier(LivePermissionRefresh(bleManager: bleManager, voiceRelay: voiceRelay, nativeSpeech: nativeSpeech))
                .transition(.opacity)
                .zIndex(20)
            } else {
                // 引导期间不创建完整工作区，避免提前启动 BLE、GIF 和其它后台预览工作。
                mainWorkspace
            }
        }
        .onChange(of: bleManager.deviceUUIDForDisplay) { deviceID in
            if let identified = StudioDeviceScope(deviceID).deviceID { lastIdentifiedDevice = identified }
        }
        .onAppear {
            if let identified = StudioDeviceScope(bleManager.deviceUUIDForDisplay).deviceID { lastIdentifiedDevice = identified }
            if shouldShowUnifiedOnboarding {
                voiceRelay.suppressPermissionOnboarding(for: 60)
            } else {
                voiceRelay.showsPermissionOnboarding = false
            }
            PermissionPanelRefresh.refresh(ble: bleManager, voice: voiceRelay, speech: nativeSpeech)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            PermissionPanelRefresh.refresh(ble: bleManager, voice: voiceRelay, speech: nativeSpeech)
        }
        .onChange(of: onboardingPermissionState.allPermissionsGranted) { allGranted in
            if allGranted {
                unifiedOnboardingCompleted = true
                voiceRelay.showsPermissionOnboarding = false
            } else if shouldShowUnifiedOnboarding {
                voiceRelay.suppressPermissionOnboarding(for: 60)
            }
        }
    }

    @ViewBuilder
    private var mainWorkspace: some View {
        let scope = StudioDeviceScope(bleManager.deviceUUIDForDisplay ?? lastIdentifiedDevice)
        if #available(macOS 14.0, *) {
            AhaKeyStudioView(bleManager: bleManager, scope: scope)
                .id(scope.deviceID)
                .focusEffectDisabled()
        } else {
            AhaKeyStudioView(bleManager: bleManager, scope: scope)
                .id(scope.deviceID)
        }
    }

    private var onboardingPermissionState: AhaKeyOnboardingPermissionState {
        AhaKeyOnboardingPermissionState(
            bluetoothPermissionGranted: bleManager.bluetoothPermissionGranted,
            bluetoothPoweredOn: bleManager.bluetoothPoweredOn,
            inputMonitoringGranted: voiceRelay.inputMonitoringGranted,
            accessibilityGranted: voiceRelay.accessibilityGranted,
            microphoneGranted: nativeSpeech.microphoneGranted,
            speechRecognitionGranted: nativeSpeech.speechRecognitionGranted,
            siriEnabled: nativeSpeech.siriEnabled,
            dictationEnabled: nativeSpeech.dictationEnabled,
            voiceSummary: voiceRelay.statusMessage,
            speechSummary: nativeSpeech.statusMessage,
            isRecording: nativeSpeech.isRecording,
            isStartingRecording: nativeSpeech.isStartingRecording,
            transcriptPreview: nativeSpeech.transcriptPreview,
            lastCommittedText: nativeSpeech.lastCommittedText,
            speechStatusMessage: nativeSpeech.statusMessage
        )
    }

    private var shouldShowUnifiedOnboarding: Bool {
        !unifiedOnboardingCompleted
    }

    private var onboardingActions: AhaKeyOnboardingActions {
        AhaKeyOnboardingActions(
            requestPermissions: {
                voiceRelay.suppressPermissionOnboarding()
                requestOnboardingPermissionsThenOpenPrivacySettingsIfNeeded(
                    bleManager: bleManager,
                    voiceRelay: voiceRelay,
                    nativeSpeech: nativeSpeech
                )
            },
            requestPermission: { kind in
                voiceRelay.suppressPermissionOnboarding()
                requestSingleSystemPermission(
                    kind,
                    bleManager: bleManager,
                    voiceRelay: voiceRelay,
                    nativeSpeech: nativeSpeech
                )
            },
            recheckPermissions: {
                voiceRelay.suppressPermissionOnboarding()
                return await PermissionPanelRefresh.perform(ble: bleManager, voice: voiceRelay, speech: nativeSpeech, userInitiated: true)
            },
            openSystemSettings: {
                voiceRelay.suppressPermissionOnboarding()
                openFirstMissingOnboardingPermissionSettings(
                    bleManager: bleManager,
                    voiceRelay: voiceRelay,
                    nativeSpeech: nativeSpeech
                )
            },
            toggleTryExperience: {
                voiceRelay.suppressPermissionOnboarding()
                nativeSpeech.toggleRecordingFromVoiceKey()
            }
        )
    }
}

@MainActor
func requestSingleSystemPermission(
    _ kind: AhaKeyOnboardingPermissionKind,
    bleManager: AhaKeyBLEManager,
    voiceRelay: VoiceRelayService,
    nativeSpeech: NativeSpeechTranscriptionService
) {
    voiceRelay.suppressPermissionOnboarding(for: 60)

    switch kind {
    case .bluetooth:
        if bleManager.bluetoothAuthorizationDeniedOrRestricted {
            openOnboardingPermissionSettings(.bluetooth)
        } else {
            bleManager.userInitiatedConnect()
        }
    case .inputMonitoring:
        PermissionSetupGuideController.shared.open(.inputMonitoring)
    case .accessibility:
        PermissionSetupGuideController.shared.open(.accessibility)
    case .microphone:
        nativeSpeech.requestMicrophonePermission()
    case .speechRecognition:
        nativeSpeech.requestSpeechRecognitionPermission()
    case .siri, .dictation:
        openOnboardingPermissionSettings(kind)
    }
    // The shared monitor continues checking while Settings or a system prompt
    // owns focus. Both panels use exactly the same post-request refresh path.
    PermissionPanelRefresh.refresh(ble: bleManager, voice: voiceRelay, speech: nativeSpeech)

}

@MainActor
private func requestOnboardingPermissionsThenOpenPrivacySettingsIfNeeded(
    bleManager: AhaKeyBLEManager,
    voiceRelay: VoiceRelayService,
    nativeSpeech: NativeSpeechTranscriptionService,
    delay: TimeInterval = 0.45
) {
    bleManager.refreshBluetoothAuthorization()
    voiceRelay.suppressPermissionOnboarding()
    voiceRelay.refreshPermissions(requestIfNeeded: true)
    nativeSpeech.refreshPermissions(requestIfNeeded: true)
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
        voiceRelay.suppressPermissionOnboarding()
        bleManager.refreshBluetoothAuthorization()
        openFirstMissingOnboardingPermissionSettings(
            bleManager: bleManager,
            voiceRelay: voiceRelay,
            nativeSpeech: nativeSpeech
        )
    }
}

@MainActor
private func openFirstMissingOnboardingPermissionSettings(
    bleManager: AhaKeyBLEManager,
    voiceRelay: VoiceRelayService,
    nativeSpeech: NativeSpeechTranscriptionService
) {
    if !bleManager.bluetoothPermissionGranted || !bleManager.bluetoothPoweredOn {
        if openFirstAvailableOnboardingSystemSettingsURL(["x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"]) { return }
    }
    if !voiceRelay.inputMonitoringGranted {
        if openFirstAvailableOnboardingSystemSettingsURL(["x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"]) { return }
    }
    if !voiceRelay.accessibilityGranted {
        if openFirstAvailableOnboardingSystemSettingsURL(["x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]) { return }
    }
    if !nativeSpeech.microphoneGranted {
        if openFirstAvailableOnboardingSystemSettingsURL(["x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"]) { return }
    }
    if !nativeSpeech.speechRecognitionGranted {
        if openFirstAvailableOnboardingSystemSettingsURL(["x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"]) { return }
    }
    if !nativeSpeech.siriEnabled {
        if openFirstAvailableOnboardingSystemSettingsURL(["x-apple.systempreferences:com.apple.Siri-Settings.extension"]) { return }
    }
    if !nativeSpeech.dictationEnabled {
        if openFirstAvailableOnboardingSystemSettingsURL(["x-apple.systempreferences:com.apple.Keyboard-Settings.extension"]) { return }
    }
    openCombinedOnboardingPrivacySettingsURL()
}

@MainActor
private func openOnboardingPermissionSettings(_ kind: AhaKeyOnboardingPermissionKind) {
    if kind == .accessibility { PermissionSetupGuideController.shared.open(.accessibility); return }
    if kind == .inputMonitoring { PermissionSetupGuideController.shared.open(.inputMonitoring); return }
    let candidates: [String]
    switch kind {
    case .bluetooth:
        candidates = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth",
            "x-apple.systempreferences:com.apple.BluetoothSettings",
        ]
    case .inputMonitoring:
        candidates = ["x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"]
    case .accessibility:
        candidates = ["x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]
    case .microphone:
        candidates = ["x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"]
    case .speechRecognition:
        candidates = ["x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"]
    case .siri:
        candidates = ["x-apple.systempreferences:com.apple.Siri-Settings.extension"]
    case .dictation:
        candidates = ["x-apple.systempreferences:com.apple.Keyboard-Settings.extension"]
    }
    if openFirstAvailableOnboardingSystemSettingsURL(candidates) { return }
    openCombinedOnboardingPrivacySettingsURL()
}

@MainActor
private func openCombinedOnboardingPrivacySettingsURL() {
    let candidates = [
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition",
        "x-apple.systempreferences:com.apple.Siri-Settings.extension",
        "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
        "x-apple.systempreferences:com.apple.preference.security?Privacy",
    ]
    if openFirstAvailableOnboardingSystemSettingsURL(candidates) { return }
    let appPaths = [
        "/System/Applications/System Settings.app",
        "/System/Library/CoreServices/Applications/System Settings.app",
        "/System/Applications/System Preferences.app",
    ]
    for path in appPaths where FileManager.default.fileExists(atPath: path) {
        if NSWorkspace.shared.open(URL(fileURLWithPath: path)) {
            return
        }
    }
}

@discardableResult
@MainActor
private func openFirstAvailableOnboardingSystemSettingsURL(_ candidates: [String]) -> Bool {
    if candidates.first?.contains("Privacy_Accessibility") == true {
        PermissionSetupGuideController.shared.open(.accessibility); return true
    }
    if candidates.first?.contains("Privacy_ListenEvent") == true {
        PermissionSetupGuideController.shared.open(.inputMonitoring); return true
    }

    for candidate in candidates {
        guard let url = URL(string: candidate) else { continue }
        if NSWorkspace.shared.open(url) {
            return true
        }
    }
    return false
}
