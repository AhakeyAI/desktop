import AppKit
import AVFoundation
import Speech
import SwiftUI

struct ContentView: View {
    @ObservedObject var bleManager: AhaKeyBLEManager
    @State private var lastIdentifiedDevice: String?
    @State private var showsDiagnostics = false
    @State private var diagnosticsWorkspaceIdentity = "unidentified"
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
    }

    @ViewBuilder
    private var mainWorkspace: some View {
        let scope = StudioDeviceScope(bleManager.deviceUUIDForDisplay ?? lastIdentifiedDevice)
        let currentIdentity = scope.deviceID ?? "unidentified"
        let presentedIdentity = showsDiagnostics ? diagnosticsWorkspaceIdentity : currentIdentity
        if #available(macOS 14.0, *) {
            StudioWorkspace(bleManager: bleManager, scope: scope, showsDiagnostics: $showsDiagnostics)
                .id(presentedIdentity)
                .focusEffectDisabled()
                .onAppear { diagnosticsWorkspaceIdentity = currentIdentity }
                .onChange(of: currentIdentity) { identity in
                    if !showsDiagnostics { diagnosticsWorkspaceIdentity = identity }
                }
                .onChange(of: showsDiagnostics) { presented in
                    if presented { diagnosticsWorkspaceIdentity = currentIdentity }
                }
        } else {
            StudioWorkspace(bleManager: bleManager, scope: scope, showsDiagnostics: $showsDiagnostics)
                .id(presentedIdentity)
                .onAppear { diagnosticsWorkspaceIdentity = currentIdentity }
                .onChange(of: currentIdentity) { identity in
                    if !showsDiagnostics { diagnosticsWorkspaceIdentity = identity }
                }
                .onChange(of: showsDiagnostics) { presented in
                    if presented { diagnosticsWorkspaceIdentity = currentIdentity }
                }
        }
    }

    private var onboardingPermissionState: AhaKeyOnboardingPermissionState {
        AhaKeyOnboardingPermissionState(
            bluetoothPermissionGranted: bleManager.bluetoothPermissionGranted,
            bluetoothPoweredOn: bleManager.bluetoothPoweredOn,
            bluetoothSetupState: bleManager.bluetoothSetupState,
            inputMonitoringGranted: voiceRelay.inputMonitoringGranted,
            inputMonitoringStatus: voiceRelay.monitoringState.label,
            accessibilityLimited: voiceRelay.accessibilityLimited,
            accessibilityGranted: voiceRelay.accessibilityGranted,
            microphoneGranted: nativeSpeech.microphoneGranted,
            speechRecognitionGranted: nativeSpeech.speechRecognitionGranted,
            microphoneAuthorizationNeedsRestart: nativeSpeech.microphoneAuthorizationNeedsRestart,
            speechAuthorizationNeedsRestart: nativeSpeech.speechAuthorizationNeedsRestart,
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
                Task { @MainActor in
                    await requestSingleSystemPermission(
                        kind,
                        bleManager: bleManager,
                        voiceRelay: voiceRelay,
                        nativeSpeech: nativeSpeech
                    )
                }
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

/// The parent's `.id` owns both the persisted seed and the editor state. While
/// diagnostics pins that identity, keep storage scoped to the same device too.
private struct StudioWorkspace: View {
    let bleManager: AhaKeyBLEManager
    @Binding var showsDiagnostics: Bool
    @StateObject private var seed: StudioWorkspaceSeed

    init(bleManager: AhaKeyBLEManager, scope: StudioDeviceScope, showsDiagnostics: Binding<Bool>) {
        self.bleManager = bleManager
        _showsDiagnostics = showsDiagnostics
        _seed = StateObject(wrappedValue: StudioWorkspaceSeed(scope: scope))
    }

    var body: some View {
        AhaKeyStudioView(bleManager: bleManager, seed: seed, showsDiagnostics: $showsDiagnostics)
    }
}

@MainActor
func requestSingleSystemPermission(
    _ kind: AhaKeyOnboardingPermissionKind,
    bleManager: AhaKeyBLEManager,
    voiceRelay: VoiceRelayService,
    nativeSpeech: NativeSpeechTranscriptionService
) async {
    voiceRelay.suppressPermissionOnboarding(for: 60)
    let request = PermissionFlowCoordinator.shared.begin(kind)
    defer { PermissionFlowCoordinator.shared.end(request) }

    switch kind {
    case .bluetooth:
        if bleManager.bluetoothAuthorizationDeniedOrRestricted {
            openOnboardingPermissionSettings(.bluetooth)
        } else {
            await bleManager.requestBluetoothAuthorization()
            if bleManager.bluetoothPermissionGranted {
                openOnboardingPermissionSettings(.bluetooth, bluetoothState: .ready)
            } else if bleManager.bluetoothAuthorizationDeniedOrRestricted {
                openOnboardingPermissionSettings(.bluetooth)
            }
        }
    case .inputMonitoring:
        voiceRelay.requestInputMonitoringPermission()
        PermissionSetupGuideController.shared.open(.inputMonitoring)
    case .accessibility:
        voiceRelay.requestAccessibilityPermission()
        PermissionSetupGuideController.shared.open(.accessibility)
    case .microphone:
        await nativeSpeech.requestMicrophonePermission()
        if nativeSpeech.microphoneGranted {
            openOnboardingPermissionSettings(.microphone)
        }
    case .speechRecognition:
        await nativeSpeech.requestSpeechRecognitionPermission()
        if nativeSpeech.speechRecognitionGranted {
            openOnboardingPermissionSettings(.speechRecognition)
        }
    case .siri:
        openOnboardingPermissionSettings(kind)
    case .dictation:
        voiceRelay.requestDictationPermission()
    }
    PermissionPanelRefresh.refresh(ble: bleManager, voice: voiceRelay, speech: nativeSpeech)
}

@MainActor
private func requestOnboardingPermissionsThenOpenPrivacySettingsIfNeeded(
    bleManager: AhaKeyBLEManager,
    voiceRelay: VoiceRelayService,
    nativeSpeech: NativeSpeechTranscriptionService
) {
    Task { @MainActor in
        await requestSingleSystemPermission(.bluetooth, bleManager: bleManager, voiceRelay: voiceRelay, nativeSpeech: nativeSpeech)
        await requestSingleSystemPermission(.microphone, bleManager: bleManager, voiceRelay: voiceRelay, nativeSpeech: nativeSpeech)
        await requestSingleSystemPermission(.speechRecognition, bleManager: bleManager, voiceRelay: voiceRelay, nativeSpeech: nativeSpeech)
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
    let bluetoothState = bleManager.bluetoothSetupState
    if bluetoothState == .permissionNeeded || bluetoothState == .powerOff {
        openOnboardingPermissionSettings(.bluetooth, bluetoothState: bluetoothState)
        return
    }
    if !voiceRelay.accessibilityGranted {
        openOnboardingPermissionSettings(.accessibility)
        return
    }
    if !voiceRelay.inputMonitoringGranted {
        openOnboardingPermissionSettings(.inputMonitoring)
        return
    }
    if !nativeSpeech.microphoneGranted && MicrophonePermissionPolicy.currentStatus() != .notDetermined {
        openOnboardingPermissionSettings(.microphone)
        return
    }
    if !nativeSpeech.speechRecognitionGranted && SFSpeechRecognizer.authorizationStatus() != .notDetermined {
        openOnboardingPermissionSettings(.speechRecognition)
        return
    }
    if !nativeSpeech.dictationEnabled {
        openOnboardingPermissionSettings(.dictation)
        return
    }
    openCombinedOnboardingPrivacySettingsURL()
}

@MainActor
func openOnboardingPermissionSettings(_ kind: AhaKeyOnboardingPermissionKind,
                                      bluetoothState: BluetoothSetupState? = nil) {
    if kind == .bluetooth {
        if bluetoothState == .powerOff || bluetoothState == .ready {
            PermissionSetupGuideController.shared.close()
            let settings = bluetoothState == .powerOff
                ? "x-apple.systempreferences:com.apple.BluetoothSettings"
                : "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
            if openFirstAvailableOnboardingSystemSettingsURL([settings]) {
                PermissionSetupGuideController.shared.activateSystemSettings()
            }
        } else {
            PermissionSetupGuideController.shared.open(.bluetooth)
        }
        return
    }
    if kind == .accessibility { PermissionSetupGuideController.shared.open(.accessibility); return }
    if kind == .inputMonitoring { PermissionSetupGuideController.shared.open(.inputMonitoring); return }
    if kind == .dictation { PermissionSetupGuideController.shared.open(.dictation); return }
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
            PermissionSetupGuideController.shared.activateSystemSettings()
            return true
        }
    }
    return false
}
