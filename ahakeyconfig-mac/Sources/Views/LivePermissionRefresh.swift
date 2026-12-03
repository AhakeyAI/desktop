import SwiftUI

/// Both permission surfaces use the same readers as the manual recheck buttons.
@MainActor
struct LivePermissionRefresh: ViewModifier {
    @StateObject private var monitor: PermissionRefreshMonitor

    init(bleManager: AhaKeyBLEManager, voiceRelay: VoiceRelayService,
         nativeSpeech: NativeSpeechTranscriptionService) {
        _monitor = StateObject(wrappedValue: PermissionRefreshMonitor { force in
            PermissionPanelRefresh.refresh(ble: bleManager, voice: voiceRelay, speech: nativeSpeech, force: force)
        })
    }

    func body(content: Content) -> some View {
        content
            .onAppear { monitor.start() }
            .onDisappear { monitor.stop() }
    }
}
