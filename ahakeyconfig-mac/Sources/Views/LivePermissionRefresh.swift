import SwiftUI

/// Both permission surfaces use the same readers as the manual recheck buttons.
@MainActor
struct LivePermissionRefresh: ViewModifier {
    @StateObject private var monitor: PermissionRefreshMonitor

    init(bleManager: AhaKeyBLEManager, voiceRelay: VoiceRelayService,
         nativeSpeech: NativeSpeechTranscriptionService) {
        _monitor = StateObject(wrappedValue: PermissionRefreshMonitor { force in
            bleManager.refreshBluetoothAuthorization()
            voiceRelay.refreshPermissions(onlyIfChanged: !force)
            nativeSpeech.refreshPermissions(onlyIfChanged: !force)
        })
    }

    func body(content: Content) -> some View {
        content
            .onAppear { monitor.start() }
            .onDisappear { monitor.stop() }
    }
}
