import AhaKeyConfigShared
import AppKit
import AhaKeyConfigShared
import CoreImage
import Darwin
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct AhaKeyStudioView: View {
    @ObservedObject var bleManager: AhaKeyBLEManager
    @StateObject private var voiceRelay = VoiceRelayService.shared
    @StateObject private var nativeSpeech = NativeSpeechTranscriptionService.shared
    @StateObject private var ahaType = AhaTypeTextOptimizer.shared
    @StateObject private var cloudAccount = CloudAccountManager.shared
    @StateObject private var agentManager = AgentManager.shared
    @ObservedObject private var updateManager = AppUpdateManager.shared
    @StateObject private var firmwareUpdate = FirmwareUpdateManager()
    @State private var permissionNoticeDismissed = false
    @State private var permissionNoticeReady = false

    @State private var voiceConfiguration: StudioVoiceConfiguration
    @State private var voiceConfigurationError: String?
    @State private var inlineVoiceState: UInt8?
    @State private var voiceGlobalChange: StudioVoiceGlobalChange?
    @AppStorage(StudioVoiceConfigurationStore.pendingGlobalKey) private var pendingGlobalVoiceChange = false
    @State private var studioDraft: AhaKeyStudioDraft
    @State private var lastSyncedDraft: AhaKeyStudioDraft
    @State private var keyBaselines: StudioKeyBaselines
    @State private var baselineDeviceID: String?
    @State private var selectedMode: AhaKeyModeSlot
    @State private var selectedPart: AhaKeyStudioPart
    @State private var lightBarPreview: IDEState
    @State private var modeCustomNames: [Int: String] = [:]
    @State private var lastSyncDate: Date?
    @State private var codexDesktopLeverStatus: CodexDesktopLeverStatus?
    private enum LeverApprovalIDE: String, CaseIterable { case claude = "Claude", cursor = "Cursor", codex = "Codex", kimi = "Kimi" }
    @State private var leverApprovalIDE: LeverApprovalIDE = .claude
    @StateObject private var leverKimiPermissionsModel = StudioKimiPermissionsModel()
    @State private var syncStatusMessage = NSLocalizedString("修改会先保存在本地，连接设备后再同步。", comment: "")
    @State private var isSyncing = false
    // AhaKeyStudio 交还蓝牙给 Agent 的过渡期：保持"已连接"显示，直到 Agent 接管或超时。
    @State private var isTransitioningToKeyboardControl = false
    @State private var showsOLEDPlaybackPreview = false
    @State private var showsDeviceInfo = false
    @State private var showsFirmwareFlasher = false
    @State private var showsCloudAccount = false
    @State private var voiceCloudSetupNotice: VoiceHandoffHost.Failure?
    @State private var opensCloudSettings = false
    @State private var showsLanguageRestartAlert = false
    @AppStorage(AppLanguageInitializer.selectedLanguageKey) private var selectedLanguage = AppLanguageInitializer.systemSelection
    @AppStorage(VibeBarVisibilityPreference.enabledKey) private var vibeBarEnabled = true
    @AppStorage(UnifiedOnboardingStorage.completedKey) private var unifiedOnboardingCompleted = false
    @StateObject private var lightInspectorModel = StudioLightInspectorModel()
    @StateObject private var lightPresentationModel = StudioLCDInspectorModel(defaults: .standard,
        storageKey: "ahakey.studio.light.presentation-draft.v1")
    @State private var lightCompletedMessage: String?
    @State private var lightCompletedWrites = false
    @StateObject private var taskLightMonitor = StudioTaskLightMonitor()
    @State private var lightWindowActive = NSApp.isActive
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var resourceInspectorModel = StudioResourceInspectorModel(storeURL: StudioResourceDraftStore.productionURL)
    @StateObject private var deviceThemeModel = StudioDeviceThemeModel()
    @StateObject private var screenPreview = StudioKeyboardPreviewModel()
    @StateObject private var lcdInspectorModel = StudioLCDInspectorModel(defaults: .standard)
    @State private var confirmsLCDWrite = false
    @State private var lcdWriteConfirmationDeviceID: String?
    @State private var showsResourceCancellationNotice = false
    @State private var lcdSubmittedEntry: UInt8?
    @StateObject private var deviceInspectorModel = StudioDeviceInspectorModel()
    @State private var showsFactoryReset = false
    @StateObject private var inspectorSession: StudioInspectorSession
    @State private var inlineKeyTarget: StudioInlineKeyTarget?
    @State private var inlineKeyFact: StudioInlineKeyFact?
    @State private var inlineKeyConflict: StudioInlineKeyConflict?
    @State private var inlineKeyMessage: String?
    @State private var inlineK1InitializationNeeded = false
    @State private var inlineK1InitializationFact: StudioK1InitializationFact?
    @State private var inlineK1InitializationSelected = false
    @State private var confirmsK1Initialization = false
    @State private var inlineKeyTask: Task<Void, Never>?
    @State private var inlineKeyOperationID = UUID()
    @State private var inlineKeyReadID: UUID?
    @AppStorage("ahakey.studio.key-unconfirmed.v1") private var inlineKeyUnconfirmedData = Data()
    private var inlineKeyUnconfirmed: Set<String> {
        get { StudioWriteReceipts.decode(inlineKeyUnconfirmedData) }
        nonmutating set { inlineKeyUnconfirmedData = StudioWriteReceipts.encode(newValue) }
    }
    @State private var isEditingInspector = false
    @State private var showsDiagnostics = false
    @State private var showsKeyHelp = false
    @State private var selectedTriggerTab: Int = 0
    @State private var showsHelpCenter = false
    @State private var showsGuidanceDetail = false
    @State private var editingModeSlot: AhaKeyModeSlot?
    @State private var editingModeName: String = ""
    @FocusState private var modeNameFieldFocused: Bool
    @State private var writeOutcome: KeyboardWriteOutcome?
    @State private var legacyComponentEditing = false
    @State private var legacyWritePlan: StudioLegacyComponentPlan?
    @State private var legacyComponentTask: Task<Void, Never>?
    @State private var isReadingLegacyEditor = false

    init(bleManager: AhaKeyBLEManager) {
        self.bleManager = bleManager
        _inspectorSession = StateObject(wrappedValue: StudioInspectorSession(bleManager: bleManager))
        let initialDraft = AhaKeyStudioStore.load() ?? .default
        // 注意：不要在这里调用 VoiceRelayService.updateRoutes —— SwiftUI 会因 bleManager
        // 的 @Published 属性（workMode/电量/连接状态等）频繁重建 view，init 会跟着多次执行。
        // 任何在 init 里调用 updateRoutes 都会重置 functionRelay 的 holdingRoute（按住状态），
        // 导致微信等"按住说话"过几秒就自动结束。正确入口在下面的 .onAppear。
        let fallback = VoiceProcessingPolicy.legacy()
        let applied: StudioVoiceConfiguration
        var configurationError: String?
        do { applied = try StudioVoiceConfigurationStore.loadOrMigrate(draft: initialDraft, fallback: fallback) }
        catch {
            applied = .disabled(draft: initialDraft, fallback: fallback)
            configurationError = error.localizedDescription
        }
        var editable = initialDraft
        for slot in AhaKeyModeSlot.allCases {
            var mode = editable.draft(for: slot)
            var voice = mode.key(for: .voice)
            if voice.voicePreset?.availableInV1 != true { voice.voicePreset = .custom }
            voice.voiceProcessingPolicy = voice.voiceProcessingPolicy ?? applied.key(for: slot).voiceProcessingPolicy
            mode.updateKey(voice); editable.updateMode(mode)
        }
        _voiceConfiguration = State(initialValue: applied)
        _voiceConfigurationError = State(initialValue: configurationError)
        _studioDraft = State(initialValue: editable)
        let persistedBaseline = AhaKeyStudioStore.loadSynced()
        let history = StudioKeyBaselines.load()
        _keyBaselines = State(initialValue: history)
        _baselineDeviceID = State(initialValue: history.lastDeviceID)
        _lastSyncedDraft = State(initialValue: history.overlay(on: persistedBaseline ?? applied.overlay(on: initialDraft),
                                                              deviceID: history.lastDeviceID))
        let initialMode = AhaKeyModeSlot(rawValue: bleManager.workMode) ?? .mode0
        _selectedMode = State(initialValue: initialMode)
        _selectedPart = State(initialValue: .key1)
        _lightBarPreview = State(initialValue: .preToolUse)
        _modeCustomNames = State(initialValue: AhaKeyModeNameStore.load())
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar.disabled(inspectorSession.isBusy)
            Divider()
            HStack(spacing: 0) {
                canvasPane.disabled(inspectorSession.isBusy)
                Divider()
                inspectorPane
                    .environment(\.openStudioFirmwareUpgrade, { showsFirmwareFlasher = true })
            }
            Divider()
            statusBar
        }
        .frame(minWidth: 1180, minHeight: 680)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottomTrailing) {
            VStack(alignment: .trailing, spacing: 10) {
                if permissionNoticeReady && hasMissingPermissions && !permissionNoticeDismissed && !showsDiagnostics {
                    StudioNoticeCard(title: "开启权限", message: "完成系统授权，使用键盘连接与语音功能。", actionTitle: "开启权限", action: {
                        showsDiagnostics = true
                        permissionNoticeDismissed = true
                    }, dismiss: { permissionNoticeDismissed = true })
                }
                if let release = firmwareUpdate.availableRelease {
                    StudioNoticeCard(title: "固件更新", message: String(format: NSLocalizedString("发现新版固件：%@", comment: ""), release.displayName), actionTitle: "查看更新", action: {
                        firmwareUpdate.dismiss()
                        showsFirmwareFlasher = true
                    }, dismiss: { firmwareUpdate.dismiss() })
                }
                AppUpdateCard(manager: updateManager)
            }
            .padding(18)
        }
        .task {
            _ = await SystemPermissionProbe.shared.refresh(force: true)
            bleManager.refreshBluetoothAuthorization()
            voiceRelay.refreshPermissions(onlyIfChanged: true)
            nativeSpeech.refreshPermissions(onlyIfChanged: true)
            permissionNoticeReady = true
        }
        .task(id: bleManager.firmwareCatalogKeyForDisplay) {
            await firmwareUpdate.check(catalogKey: bleManager.firmwareCatalogKeyForDisplay)
        }
        .onAppear { screenPreview.initialize(mode: selectedMode.rawValue) }
        .onChange(of: deviceThemeModel.selected) { theme in
            if let theme { screenPreview.send(.theme(theme)) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in lightWindowActive = true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in lightWindowActive = false }
        .task(id: scenePhase == .active && lightWindowActive) {
            let observation = taskLightMonitor.beginObservation()
            defer { taskLightMonitor.endObservation(observation) }
            guard scenePhase == .active && lightWindowActive else { return }
            while !Task.isCancelled {
                if NSApp.isActive, lightInspectorModel.multitaskPreviewStartedAt == nil {
                    let revision = agentManager.bluetoothOwnershipRevision
                    let overview = agentManager.bluetoothConnectionOwner == .ahaKeyStudio
                        ? bleManager.studioPresentation.readOverview() : await agentManager.readTaskOverview()
                    guard !Task.isCancelled else { return }
                    if revision == agentManager.bluetoothOwnershipRevision {
                        taskLightMonitor.observe(overview, revision: revision, at: Date().timeIntervalSince1970)
                    }
                } else { taskLightMonitor.clear() }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        .onAppear {
            agentManager.applyStoredBluetoothPreferenceOnLaunch(bleManager: bleManager)
            voiceRelay.start()
            nativeSpeech.start()
            bleManager.refreshBluetoothAuthorization()
            applyCursorRejectMacroSelfHealIfNeeded()
            voiceRelay.updateRoutes(from: voiceConfiguration.routeDraft)
            voiceRelay.updateHIDFunctionMode(bleManager.workModeForDisplay)
            AhaKeyStudioStore.save(studioDraft)
            if let voiceConfigurationError { syncStatusMessage = voiceConfigurationError }
            SwitchStateNotifier.shared.bind(to: bleManager)
            if let actualMode = bleManager.workModeForDisplay {
                NotificationCenter.default.post(name: .ahaKeyKeyboardWorkModeChanged, object: nil, userInfo: ["workMode": actualMode])
            }
            scheduleStartupPermissionOnboarding()
            ahaType.refreshFromDisk()
            if ahaType.isEnabled {
                if !cloudAccount.isLoggedIn || ahaType.requiresLogin {
                    cloudAccount.requireLogin(); showsCloudAccount = true
                } else {
                    cloudAccount.refreshProfile(showAlertOnFailure: false)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ahaKeyVoiceDesktopPrepared)) { _ in
            if let prepared = AhaKeyStudioStore.load() {
                studioDraft = prepared
                if let applied = try? StudioVoiceConfigurationStore.loadOrMigrate(draft: prepared, fallback: .legacy()) {
                    voiceConfiguration = applied
                    voiceConfigurationError = nil
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ahaKeyVoiceDesktopConfirmed)) { _ in
            pendingGlobalVoiceChange = false
            lastSyncedDraft = VoiceHandoffHost.confirmedBaseline(from: lastSyncedDraft, configuration: voiceConfiguration)
            syncStatusMessage = "四模式 Voice 接管已读回确认；其他草稿继续独立保存。"
        }
        .onReceive(NotificationCenter.default.publisher(for: .ahaKeyOrdinaryKeyConfirmed)) { note in
            guard let actual = note.object as? OrdinaryKeyReadback else { return }
            reconcileInlineReadback(actual)
            syncStatusMessage = "Mode \(actual.mode + 1) · Key \(actual.keyIndex + 1) 已保存并读回确认。"
        }
        .onReceive(lightInspectorModel.writeCompleted) { result in
            if lightPresentationModel.hasSettingsDraft {
                lightCompletedMessage = result.message
                lightCompletedWrites = result.wrote
                applyLightPresentation()
            } else { writeOutcome = .init(succeeded: true, message: result.message, wrote: result.wrote) }
        }
        .onReceive(lightPresentationModel.writeCompleted) { result in
            let detail = result.message.replacingOccurrences(of: NSLocalizedString("屏幕设置已更新，请在键盘上确认效果。", comment: ""),
                with: NSLocalizedString("灯条与 LCD 展示方式已更新。", comment: ""))
            writeOutcome = .init(succeeded: result.succeeded,
                message: [lightCompletedMessage, detail].compactMap { $0 }.joined(separator: "\n"),
                wrote: lightCompletedWrites || result.wrote)
            lightCompletedMessage = nil; lightCompletedWrites = false
        }
        .onReceive(resourceInspectorModel.writeCompleted) { if !lcdInspectorModel.isWriting { writeOutcome = $0 } }
        .onReceive(lcdInspectorModel.readCompleted) {
            if isEditingInspector, selectedPart == .oledDisplay {
                resourceInspectorModel.selectPresentation(lcdInspectorModel.selectedMode ?? .single, mode: selectedMode)
            }
        }
        .onReceive(lcdInspectorModel.writeCompleted) { result in
            if resourceInspectorModel.conflict == nil, let entry = lcdSubmittedEntry { resourceInspectorModel.selectEntry(entry) }
            lcdSubmittedEntry = nil
            writeOutcome = result
        }
        .onChange(of: agentManager.bluetoothOwnershipRevision) { revision in lcdInspectorModel.invalidateFacts(ownershipRevision: revision); lightPresentationModel.invalidateFacts(ownershipRevision: revision) }
        .onChange(of: agentManager.isAgentBLEConnected) { connected in
            if !connected, agentManager.bluetoothConnectionOwner == .agentDaemon { lcdInspectorModel.invalidateConnectionFacts(); lightPresentationModel.invalidateConnectionFacts() }
        }
        .onChange(of: bleManager.firmwareCapabilityProfile?.identity) { identity in
            if isEditingInspector, identity == .legacy {
                guard inspectorSession.editingDeviceID == bleManager.bleDeviceUUID else { return }
                legacyComponentEditing = true
                clearInlineKeyEditing()
            }
        }
        .confirmationDialog(NSLocalizedString("写入当前组件？", comment: ""),
            isPresented: Binding(get: { legacyWritePlan != nil }, set: { if !$0 { legacyWritePlan = nil } }),
            titleVisibility: .visible) {
                legacyWriteConfirmationActions
        } message: {
            legacyWriteConfirmationMessage
        }
        .onChange(of: bleManager.configurationSnapshot.generation) { _ in
            if agentManager.bluetoothConnectionOwner == .ahaKeyStudio { lcdInspectorModel.invalidateFacts(); lightPresentationModel.invalidateFacts() }
        }
        .onReceive(deviceInspectorModel.writeCompleted) { writeOutcome = $0 }
        .onChange(of: isEditingInspector) { editing in
            if !editing {
                legacyComponentEditing = false; legacyWritePlan = nil
                inspectorSession.endEditing()
            }
        }
        .confirmationDialog(NSLocalizedString("初始化四模式语音设置？", comment: ""),
                            isPresented: $confirmsK1Initialization, titleVisibility: .visible) {
            Button(NSLocalizedString("写入键盘", comment: "")) { initializeInlineK1Routes() }
            Button(NSLocalizedString("取消", comment: ""), role: .cancel) {}
        } message: {
            Text(NSLocalizedString("将按刚读取的方案建立四个模式的语音路由，不修改其他按键、画面或灯光，也不同时保存当前按键草稿。原有 Mac 系统听写会保留为四模式 Consumer；其他方案保留各模式读到的普通键位。", comment: ""))
        }
        .onReceive(deviceInspectorModel.$message.compactMap { $0 }) { syncStatusMessage = $0 }
        .onReceive(NotificationCenter.default.publisher(for: .ahaKeyHardwareEditingFinished)) { _ in
            completeEditingAfterSuccessfulWrite()
        }
        .onChange(of: studioDraft) { newValue in
            AhaKeyStudioStore.save(newValue)
        }
        .onChange(of: voiceConfiguration) { applied in
            voiceRelay.updateRoutes(from: applied.routeDraft)
        }
        // Live mode updates keep voice/status routing current, but must not
        // replace the user's component editing context after a BLE handoff.
        .onChange(of: bleManager.workModeForDisplay) { newValue in
            voiceRelay.updateHIDFunctionMode(newValue)
            guard let newValue, let slot = AhaKeyModeSlot(rawValue: newValue) else { return }
            selectedMode = StudioModeSelection.followingDevice(current: selectedMode, reportedMode: slot.rawValue,
                isEditing: isEditingInspector, hasFixedKeyTarget: inlineKeyTarget != nil)
            // Reconnection can make an already-read Agent cache live without
            // changing its stored value; update the router on that transition.
            if !bleManager.isConnected {
                NotificationCenter.default.post(name: .ahaKeyKeyboardWorkModeChanged, object: nil, userInfo: ["workMode": newValue])
            }
        }
        .onChange(of: bleManager.bluetoothPermissionGranted) { granted in
            if granted { agentManager.resumeBluetoothAfterAuthorization(bleManager: bleManager) }
            refreshStartupPermissionOnboarding()
        }
        .onChange(of: bleManager.bluetoothPoweredOn) { _ in
            refreshStartupPermissionOnboarding()
        }
        .onChange(of: voiceRelay.inputMonitoringGranted) { _ in
            refreshStartupPermissionOnboarding()
        }
        .onChange(of: voiceRelay.accessibilityGranted) { _ in
            refreshStartupPermissionOnboarding()
        }
        .onChange(of: nativeSpeech.microphoneGranted) { _ in
            refreshStartupPermissionOnboarding()
        }
        .onChange(of: nativeSpeech.speechRecognitionGranted) { _ in
            refreshStartupPermissionOnboarding()
        }
        .onChange(of: nativeSpeech.siriEnabled) { _ in
            refreshStartupPermissionOnboarding()
        }
        .onChange(of: nativeSpeech.dictationEnabled) { _ in
            refreshStartupPermissionOnboarding()
        }
        .alert("Agent", isPresented: Binding(
            get: { agentManager.agentUserAlert != nil },
            set: { if !$0 { agentManager.agentUserAlert = nil } }
        )) {
            Button(NSLocalizedString("好", comment: ""), role: .cancel) {
                agentManager.agentUserAlert = nil
            }
        } message: {
            Text(agentManager.agentUserAlert ?? "")
        }
        .onChange(of: ahaType.requiresLogin) { required in
            if required { cloudAccount.requireLogin(); showsCloudAccount = true }
        }
        .onChange(of: cloudAccount.loginRequestID) { value in
            if value != nil { showsCloudAccount = true }
        }
        .alert(NSLocalizedString("需要重启", comment: ""), isPresented: $showsLanguageRestartAlert) {
            Button(NSLocalizedString("知道了", comment: ""), role: .cancel) {}
        } message: {
            Text(NSLocalizedString("语言更改将在下次启动 AhaKey Studio 后生效。", comment: ""))
        }
        .sheet(isPresented: $showsOLEDPlaybackPreview) {
            OLEDMotionPreviewSheet(
                modeTitle: selectedMode.title,
                assetPath: currentModeDraft.oled.localAssetPath,
                fps: currentModeDraft.oled.framesPerSecond
            )
        }
        .sheet(isPresented: $showsDeviceInfo) {
            DeviceInfoSheetContainer(bleManager: bleManager, inspectorSession: inspectorSession)
                .frame(width: min(960, (NSScreen.main?.visibleFrame.width ?? 1024) - 64),
                       height: min(760, (NSScreen.main?.visibleFrame.height ?? 840) - 80))
        }
        .sheet(isPresented: $showsFactoryReset) {
            StudioFactoryResetSheet(bleManager: bleManager) {
                inlineKeyFact = nil; inlineKeyConflict = nil
                deviceInspectorModel.invalidateReadbacks()
                lcdInspectorModel.invalidateConnectionFacts()
                lightPresentationModel.invalidateConnectionFacts()
            }
        }
        .sheet(isPresented: $showsFirmwareFlasher) {
            FirmwareFlasherView(bleManager: bleManager)
        }
        .sheet(isPresented: $showsCloudAccount, onDismiss: { opensCloudSettings = false }) {
            CloudAccountView(opensCloudSettings: opensCloudSettings)
                .frame(width: 520, height: 620)
        }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text("AhaKey Studio")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
            }
            .layoutPriority(1)

            HStack(spacing: 8) {
                infoPill(
                    title: isEffectivelyConnected ? NSLocalizedString("已连接", comment: "")
                        : (bleManager.isScanning ? NSLocalizedString("扫描中", comment: "") : NSLocalizedString("未连接", comment: "")),
                    // 未连接时不再笼统显示「等待设备」，而是给出细分链路诊断（Issue #34）。
                    subtitle: isEffectivelyConnected ? (bleManager.deviceNameForDisplay ?? NSLocalizedString("已连接", comment: "")) : bleManager.linkDiagnostic.shortMessage,
                    accent: isEffectivelyConnected ? .green : .orange,
                    width: 118
                )
                .help(isEffectivelyConnected ? "" : bleManager.linkDiagnostic.detail)
                infoPill(
                    title: NSLocalizedString("电量", comment: ""),
                    subtitle: isEffectivelyConnected
                        ? bleManager.batteryLevelForDisplay.map { "\($0)%" } ?? "—"
                        : "—",
                    accent: .blue
                )
                infoPill(
                    title: NSLocalizedString("拨杆", comment: ""),
                    subtitle: currentSwitchTitle,
                    accent: currentSwitchTitle == NSLocalizedString("自动批准", comment: "") ? .mint : .indigo
                )
            }
            .layoutPriority(2)

            Spacer(minLength: 0)

            if !bleManager.isConnected, agentManager.bluetoothConnectionOwner == .ahaKeyStudio {
                Button(bleManager.isScanning ? "扫描中…" : "连接设备") {
                    bleManager.userInitiatedConnect()
                }
                .buttonStyle(.bordered)
                .disabled(bleManager.isScanning)
            }

            ahaTypeModeStatus

            configurationModeControl

            if shouldShowTopBarInstallStartButton {
                Button(NSLocalizedString("安装启动", comment: "")) {
                    installStartAgentFromTopBar()
                }
                .buttonStyle(.borderedProminent)
                .disabled(agentManager.isAgentOperationInProgress)
                .help("安装/修复 Agent 与 Hook，并启动 Agent 控制键盘。")
            }

            languageMenu

            Menu {
                Button(NSLocalizedString("清空剪贴板", comment: "")) {
                    NSPasteboard.general.clearContents()
                }
                Button("重新连接设备") {
                    bleManager.disconnect()
                    bleManager.userInitiatedConnect()
                }
                Button(NSLocalizedString("恢复出厂设置", comment: "")) {
                    showsFactoryReset = true
                }
                .disabled(componentBusy)
                Divider()
                Button(updateManager.isChecking ? NSLocalizedString("检查更新中", comment: "") : NSLocalizedString("检查更新", comment: "")) {
                    Task { await updateManager.checkForUpdates(manual: true) }
                }
                .disabled(updateManager.isChecking || updateManager.isDownloading)
                Button("固件升级") {
                    showsFirmwareFlasher = true
                }
                Button("设备信息") {
                    showsDeviceInfo = true
                }
                Divider()
                Button("云端账号") {
                    showsCloudAccount = true
                }
                Button(vibeBarEnabled ? NSLocalizedString("关闭灵动岛", comment: "") : NSLocalizedString("开启灵动岛", comment: "")) {
                    vibeBarEnabled.toggle()
                }
                Button("隐藏到后台") {
                    NSApp.keyWindow?.close()
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .imageScale(.large)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 32, height: 28)
            .help(NSLocalizedString("更多", comment: ""))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .background(chromeBarBackground)
    }

    private var configurationModeStatus: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(isEditingConfiguration ? Color.blue : Color.green)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(isEditingConfiguration ? NSLocalizedString("编辑配置中", comment: "") : NSLocalizedString("键盘控制中", comment: ""))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(NSLocalizedString(configurationModeDetail, comment: ""))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(width: 138, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }

    private var configurationModeControl: some View {
        Button {
            showsDeviceInfo = true
        } label: {
            configurationModeStatus
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityLabel("设备信息")
        .help("打开设备信息")
    }

    private var ahaTypeModeStatus: some View {
        HStack(spacing: 7) {
            Button {
                showsCloudAccount = true
            } label: {
                HStack(spacing: 7) {
                    Circle()
                        .fill(ahaType.isEnabled ? Color.green : Color.gray.opacity(0.55))
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ahaType.isEnabled ? NSLocalizedString("AhaType 开启", comment: "") : NSLocalizedString("AhaType 关闭", comment: ""))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(ahaType.isEnabled ? NSLocalizedString("云端整理已启用", comment: "") : NSLocalizedString("语音结果直接粘贴", comment: ""))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("云端账号")
            .help("打开云端账号")
            Toggle("", isOn: Binding(
                get: { ahaType.isEnabled },
                set: { enabled in
                    if enabled, !cloudAccount.isLoggedIn || ahaType.requiresLogin {
                        cloudAccount.requireLogin()
                        showsCloudAccount = true
                    } else {
                        ahaType.setEnabled(enabled)
                    }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .frame(width: 150, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }

    private var languageMenu: some View {
        Menu {
            languageOption(
                NSLocalizedString("跟随系统", comment: "") + " (\(languageName(AppLanguageInitializer.systemMatchingLanguage())))",
                selection: AppLanguageInitializer.systemSelection
            )
            Divider()
            languageOption("简体中文", selection: "zh-Hans")
            languageOption("English", selection: "en")
        } label: {
            Image(systemName: "globe")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(NSLocalizedString("语言", comment: ""))
        .accessibilityLabel(NSLocalizedString("语言", comment: ""))
    }

    private func languageName(_ language: String) -> String {
        language == "zh-Hans" ? "简体中文" : "English"
    }

    private func languageOption(_ title: String, selection: String) -> some View {
        Button {
            let previous = UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first
            AppLanguageInitializer.setLanguageSelection(selection)
            if UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first != previous {
                showsLanguageRestartAlert = true
            }
        } label: {
            if selectedLanguage == selection {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    @ViewBuilder
    private var legacyWriteConfirmationActions: some View {
        if let plan = legacyWritePlan {
            Button(NSLocalizedString("写入键盘", comment: "")) {
                legacyWritePlan = nil
                writeLegacyComponent(plan)
            }
        }
        Button(NSLocalizedString("取消", comment: ""), role: .cancel) { legacyWritePlan = nil }
    }
    private var legacyWriteConfirmationMessage: Text {
        let scope = legacyWritePlan.map { $0.mode.title + " · " + $0.part.title } ?? ""
        if legacyWritePlan?.part.keyRole != nil {
            return Text(NSLocalizedString("旧固件无法回读当前按键。继续将覆盖下方模式与按键的设置。", comment: "") + "\n" + scope)
        }
        return Text(NSLocalizedString("旧固件不能回读核对当前值。本次只写所选组件，其他草稿保留；灯条亮度是全局设置。收到确认不代表断电保持已验证。", comment: "") + "\n" + scope)
    }

    private var usesLegacyEditor: Bool {
        legacyComponentEditing || bleManager.firmwareCapabilityProfile?.identity == .legacy
    }
    private var usesInlineLightEditor: Bool {
        selectedPart == .lightBar && !usesLegacyEditor
    }
    private var usesInlineHardwareEditor: Bool {
        !usesLegacyEditor &&
            [.lightBar, .oledDisplay, .toggleSwitch, .modeButton].contains(selectedPart)
    }
    private var componentBusy: Bool {
        deviceThemeModel.isBusy || isSyncing || inlineKeyTask != nil || inspectorSession.isBusy || lightInspectorModel.isBusy || lightPresentationModel.isReading || lightPresentationModel.isWriting || resourceInspectorModel.isBusy || resourceInspectorModel.isPreparing || deviceInspectorModel.isBusy || lcdInspectorModel.isReading || lcdInspectorModel.isWriting
    }

    private var canvasModeDraft: AhaKeyModeDraft {
        var draft = currentModeDraft
        guard !usesLegacyEditor else { return draft }
        for index in draft.lightBar.stateMappings.indices {
            let state = draft.lightBar.stateMappings[index].state
            let target = StudioLightDrafts.Target.effect(mode: UInt8(selectedMode.rawValue), state: state.rawValue)
            if let value = lightInspectorModel.values.drafts[target], let effect = LightEffectStyle(firmwareIndex: value) {
                draft.lightBar.stateMappings[index].effect = effect
            }
        }
        if let brightness = lightInspectorModel.values.drafts[.brightness] { draft.lightBar.brightness = Int(brightness) }
        return draft
    }

    private var managedCanvasScreen: StudioCanvasScreen? {
        guard !usesLegacyEditor else { return nil }
        let idleEntry = UInt8(selectedMode.rawValue * 4)
        let editingScreen = selectedPart == .oledDisplay && isEditingInspector
        let entry = editingScreen ? resourceInspectorModel.entry : idleEntry
        if editingScreen, let thumbnail = resourceInspectorModel.drafts[entry]?.thumbnail { return .image(thumbnail) }

        func defaultArtwork() -> StudioCanvasScreen {
            if let path = DefaultOLEDAssets.bundledAssetPath(for: selectedMode) { return .bundled(path) }
            return .status(NSLocalizedString("默认画面", comment: ""))
        }

        let connectedID = bleManager.deviceUUIDForDisplay
        func confirmedArtwork(_ entry: UInt8) -> StudioCanvasScreen? {
            guard let actual = resourceInspectorModel.readback(for: entry, on: connectedID) else {
                return .status(NSLocalizedString("尚未读取画面", comment: ""))
            }
            if actual.reportsValidUserResource {
                if let draft = resourceInspectorModel.drafts[entry], let thumbnail = draft.thumbnail,
                   WS3ResourceMetadataComparison(payload: draft.payload, resource: actual) == .matches {
                    return .image(thumbnail)
                }
                return .status(NSLocalizedString("自定义画面暂不可预览", comment: ""))
            }
            if actual.writeState == .writing { return .status(NSLocalizedString("素材待核对", comment: "")) }
            return nil
        }

        if !editingScreen || !resourceInspectorModel.defaultDrafts.contains(entry) {
            if let artwork = confirmedArtwork(entry) { return artwork }
        }
        if entry != idleEntry, let artwork = confirmedArtwork(idleEntry) { return artwork }
        return defaultArtwork()
    }

    private var isScreenPreviewActive: Bool { isEditingInspector && selectedPart == .oledDisplay }

    private var screenSimulationControls: some View {
        HStack(spacing: 10) {
            Text("M\(screenPreview.state.mode + 1) · \(screenPreview.title)")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Menu(NSLocalizedString("模拟操作", comment: "")) {
                Button(NSLocalizedString("连接", comment: "")) { screenPreview.send(.connect) }
                Button(NSLocalizedString("选择电脑系统", comment: "")) { screenPreview.send(.selectSystem) }
                Button(NSLocalizedString("日常设备信息", comment: "")) { screenPreview.send(.daily) }
                Button(NSLocalizedString("重新开机", comment: "")) { screenPreview.send(.restart) }
                Button(NSLocalizedString("长按关机", comment: "")) { screenPreview.send(.longPower) }
                Divider()
                Button(NSLocalizedString("预览 Light 浅色", comment: "")) { screenPreview.send(.theme(.light)) }
                Button(NSLocalizedString("预览 Dark 深色", comment: "")) { screenPreview.send(.theme(.dark)) }
            }.menuStyle(.borderlessButton).fixedSize()
            .help(NSLocalizedString("仅模拟虚拟屏幕，不向键盘发送命令。", comment: ""))
        }.padding(.horizontal, 20)
    }

    private var canvasPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            modeEditorHeader.disabled(componentBusy)

            VStack(alignment: .leading, spacing: 8) {
                AhaKeyKeyboardCanvasView(
                    modeDraft: canvasModeDraft,
                    selectedPart: selectedPart,
                    lightBarPreview: lightBarPreview,
                    switchTitle: currentSwitchTitle,
                    dirtyParts: dirtyPartsForCurrentMode(),
                    onSelect: { part in
                        guard !componentBusy else { return }
                        if isScreenPreviewActive, let role = part.keyRole {
                            if case .system = screenPreview.state.scene {
                                if role == .approve { screenPreview.send(.answerSystem(true)) }
                                else if role == .reject { screenPreview.send(.answerSystem(false)) }
                            } else { screenPreview.send(.daily) }
                        } else { selectedPart = part }
                    },
                    onModeSwitch: {
                        guard !componentBusy else { return }
                        if isScreenPreviewActive {
                            screenPreview.send(.shortPower)
                            selectedMode = AhaKeyModeSlot(rawValue: screenPreview.state.mode) ?? selectedMode
                        } else { selectedPart = .modeButton }
                    },
                    multitaskSnapshot: taskLightMonitor.animation,
                    multitaskMockStartedAt: lightInspectorModel.multitaskPreviewStartedAt ??
                        (selectedPart == .lightBar && isEditingInspector && lightInspectorModel.showsMultitask ? lightInspectorModel.multitaskDemoStartedAt : nil),
                    liveLightMode: liveCanvasLightMode,
                    liveIDEStateValue: liveCanvasIDEStateValue,
                    switchState: liveCanvasSwitchState,
                    keyboardPictureFrameCount: usesLegacyEditor
                        ? bleManager.keyboardPictureStates[selectedMode.rawValue]?.frameCount : nil,
                    managedScreen: managedCanvasScreen,
                    previewState: isScreenPreviewActive ? screenPreview.state : nil,
                    previewBattery: bleManager.batteryLevelForDisplay,
                    onPowerLongPress: isScreenPreviewActive ? { screenPreview.send(.longPower) } : nil
                )
                .aspectRatio(109.0 / 54.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .disabled(componentBusy)

                if isScreenPreviewActive { screenSimulationControls }

                Text(isScreenPreviewActive ? "短按电源切换 Mode，长按 2 秒关机；虚拟操作只影响预览。" : "点按拨杆查看实体档位；其他部件可进入对应配置。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func modeTabItem(_ mode: AhaKeyModeSlot) -> some View {
        let isSelected = selectedMode == mode
        let isEditing = editingModeSlot == mode

        if isEditing {
            TextField("", text: $editingModeName, onCommit: { commitModeNameEdit() })
                .textFieldStyle(.plain)
                .font(.callout.weight(.medium))
                .multilineTextAlignment(.center)
                .focused($modeNameFieldFocused)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .padding(.horizontal, 4)
                .background(Color.accentColor.opacity(0.15))
                .onExitCommand { commitModeNameEdit() }
                .onAppear { modeNameFieldFocused = true }
                .onChange(of: modeNameFieldFocused) { focused in
                    if !focused { commitModeNameEdit() }
                }
        } else {
            Text(modeCustomNames[mode.rawValue] ?? mode.defaultName)
                .font(.callout.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .padding(.horizontal, 4)
                .background(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    commitModeNameEdit()
                    editingModeName = modeCustomNames[mode.rawValue] ?? mode.defaultName
                    editingModeSlot = mode
                    selectedMode = mode
                }
                .onTapGesture(count: 1) {
                    commitModeNameEdit()
                    selectedMode = mode
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityAction {
                    commitModeNameEdit()
                    selectedMode = mode
                }
        }
    }

    private func commitModeNameEdit() {
        guard let slot = editingModeSlot else { return }
        let capped = String(editingModeName.prefix(30))
        if capped.isEmpty || capped == slot.defaultName {
            modeCustomNames.removeValue(forKey: slot.rawValue)
        } else {
            modeCustomNames[slot.rawValue] = capped
        }
        AhaKeyModeNameStore.save(modeCustomNames)
        editingModeSlot = nil
    }

    private var modeEditorHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text("Keyboard Mode")
                    .font(.system(size: 17, weight: .semibold))

                HStack(spacing: 0) {
                    ForEach(AhaKeyModeSlot.allCases) { mode in
                        modeTabItem(mode)
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
                .frame(width: 480)

                Spacer(minLength: 0)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(selectedMode.guidance)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let detail = selectedMode.guidanceHoverDetail {
                    Button {
                        showsGuidanceDetail.toggle()
                    } label: {
                        Image(systemName: "questionmark.circle")
                            .foregroundStyle(.secondary)
                            .imageScale(.small)
                    }
                    .buttonStyle(.borderless)
                    .help(detail)
                    .onHover { showsGuidanceDetail = $0 }
                    .popover(isPresented: $showsGuidanceDetail, arrowEdge: .top) {
                        Text(detail)
                            .font(.callout)
                            .padding(14)
                            .frame(width: 320)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var inspectorPane: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if isEditingInspector {
                        HStack {
                            Label(selectedPart.title, systemImage: selectedPart.systemImage)
                                .font(.system(size: 18, weight: .semibold))
                            Spacer()
                            if usesInlineLightEditor {
                                Button {
                                    lightPresentationModel.invalidateFacts()
                                    lightInspectorModel.run(target: lightInspectorModel.target(for: selectedMode), ble: bleManager, session: inspectorSession)
                                } label: { Image(systemName: "arrow.clockwise") }
                                .buttonStyle(.borderless).disabled(lightInspectorModel.isBusy || inspectorSession.isBusy || lightPresentationModel.isReading || lightPresentationModel.isWriting)
                                .help(NSLocalizedString("读取键盘设置", comment: ""))
                            }
                        }

                        Group {
                            switch selectedPart {
                            case .key1, .key2, .key3, .key4:
                                keyInspector.disabled(componentBusy)
                            case .oledDisplay: oledInspector
                            case .lightBar: lightBarInspector
                            case .toggleSwitch: switchInspector
                            case .modeButton:
                                StudioDeviceInspectorView(model: deviceInspectorModel, ble: bleManager, session: inspectorSession, lever: false)
                            }
                        }

                    } else {
                        inspectorHeader

                        VStack(alignment: .leading, spacing: 0) {
                            partSummaryContent
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Color(nsColor: .controlBackgroundColor))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(Color.black.opacity(0.07), lineWidth: 1)
                                )
                        )

                        HStack {
                            Spacer()
                            Button {
                                guard enterEditingConfiguration() else { return }
                                withAnimation(.easeInOut(duration: 0.2)) { isEditingInspector = true }
                            } label: {
                                Label(NSLocalizedString("修改", comment: ""), systemImage: "pencil")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                            .keyboardShortcut("e", modifiers: .command)
                            .disabled(inspectorSession.isBusy)
                        }
                        .padding(.top, 6)
                    }
                }
                .padding(24)
            }

            if isEditingInspector {
                if let notice = voiceCloudSetupNotice {
                    voiceCloudSetupToast(notice)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 8)
                }
                Divider()
                HStack(spacing: 12) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            clearInlineKeyEditing()
                            lcdInspectorModel.cancelRead()
                            lightPresentationModel.cancelRead()
                            voiceCloudSetupNotice = nil
                            isEditingInspector = false
                            returnToKeyboardControl()
                        }
                    } label: {
                        Label(NSLocalizedString("返回", comment: ""), systemImage: "chevron.left")
                            .font(.callout.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(componentBusy)

                    Spacer()
                    if legacyComponentTask != nil {
                        Button(NSLocalizedString("取消当前操作", comment: "")) {
                            legacyComponentTask?.cancel()
                            if bleManager.isConfigurationOperationInProgress { bleManager.cancelConfigurationOperation() }
                        }
                    }
                    if inlineKeyTarget != nil && inspectorSession.isBusy {
                        Button(NSLocalizedString("取消当前操作", comment: "")) {
                            inlineKeyTask?.cancel()
                            if bleManager.isConfigurationOperationInProgress { bleManager.cancelConfigurationOperation() }
                        }
                    }
                    if resourceInspectorModel.isBusy || resourceInspectorModel.isPreparing {
                        Button(NSLocalizedString("取消当前操作", comment: "")) {
                            let wasUploading = resourceInspectorModel.isBusy && bleManager.oledUploadProgress != nil
                            resourceInspectorModel.cancel(ble: bleManager)
                            lcdInspectorModel.cancelWrite()
                            showsResourceCancellationNotice = wasUploading
                        }
                    } else if lcdInspectorModel.isReading || lcdInspectorModel.isWriting {
                        Button(NSLocalizedString("取消当前操作", comment: "")) { lcdInspectorModel.cancelRead(); lcdInspectorModel.cancelWrite() }
                    } else if deviceInspectorModel.isBusy {
                        Button(NSLocalizedString("取消当前操作", comment: "")) { deviceInspectorModel.cancel(ble: bleManager) }
                    }

                    if usesInlineLightEditor {
                        StudioLightInspectorActions(model: lightInspectorModel, session: inspectorSession,
                                                    presentation: lightPresentationModel,
                                                    bleManager: bleManager, mode: selectedMode, write: requestLightWrite)
                    } else if usesInlineHardwareEditor || (selectedPart == .oledDisplay && deviceThemeModel.hasDraft) {
                        Button {
                            if selectedPart == .oledDisplay { requestLCDWrite() }
                            else { deviceInspectorModel.write(lever: selectedPart == .toggleSwitch, ble: bleManager, session: inspectorSession) }
                        } label: {
                            StudioKeyboardWriteLabel(
                                isReading: selectedPart == .oledDisplay
                                    ? resourceInspectorModel.isReading || lcdInspectorModel.isReading
                                    : deviceInspectorModel.isReading,
                                isBusy: componentBusy,
                                writeTitle: selectedPart == .oledDisplay ? lcdWriteTitle : NSLocalizedString("写入键盘", comment: ""))
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(componentBusy || (selectedPart == .oledDisplay ? !canWriteLCD :
                            (selectedPart == .toggleSwitch ? !deviceInspectorModel.canWriteLever :
                                deviceInspectorModel.standbyDraft == nil)))
                    } else {
                        Button {
                            writeToKeyboard()
                        } label: {
                            StudioKeyboardWriteLabel(
                                isReading: isReadingLegacyEditor || (inlineKeyTask != nil && inlineKeyReadID == inlineKeyOperationID),
                                isBusy: isSyncing || inspectorSession.isBusy,
                                systemImage: isSyncing ? "arrow.trianglehead.2.clockwise" : "square.and.arrow.down")
                                .font(.callout.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                        .disabled(componentBusy || (selectedVoiceCloudSetup == nil &&
                            (inlineKeyTarget != nil ? !(inlineKeyCanSave || canInitializeInlineK1) :
                                (!usesLegacyEditor && !bleManager.isConnected))))
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
        }
        .frame(width: 390)
        .frame(maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.35))
        .onChange(of: selectedPart) { _ in
            voiceCloudSetupNotice = nil
            clearInlineKeyEditing()
            commitModeNameEdit()
            withAnimation(.easeInOut(duration: 0.18)) { isEditingInspector = false }
        }
        .onChange(of: selectedMode) { mode in
            voiceCloudSetupNotice = nil
            screenPreview.send(.selectMode(mode.rawValue))
            if inlineKeyTarget != nil { clearInlineKeyEditing(); isEditingInspector = false }
            if isEditingInspector && selectedPart == .oledDisplay { resourceInspectorModel.selectPresentation(lcdInspectorModel.selectedMode ?? .single, mode: selectedMode) }
            if editingModeSlot != nil && editingModeSlot != selectedMode {
                commitModeNameEdit()
            }
        }
        .onChange(of: selectedVoiceCloudSetup) { setup in
            if voiceCloudSetupNotice != nil { voiceCloudSetupNotice = setup }
        }
        .onDisappear { inlineKeyTask?.cancel(); legacyComponentTask?.cancel() }
        .alert(NSLocalizedString("键盘当前值已变化", comment: ""), isPresented: Binding(get: { inlineKeyConflict != nil }, set: { if !$0 { inlineKeyConflict = nil } })) {
            if let conflict = inlineKeyConflict {
                Button(NSLocalizedString("确认修改", comment: "")) { inlineKeyConflict = nil; saveInlineKey(overwrite: conflict) }
                Button(NSLocalizedString("采用这次读回值", comment: "")) { adoptInlineKeyConflict(conflict); inlineKeyConflict = nil }
            }
            Button(NSLocalizedString("取消", comment: ""), role: .cancel) { inlineKeyConflict = nil }
        } message: {
            if let conflict = inlineKeyConflict {
                Text(NSLocalizedString("键盘当前：", comment: "") + inlineConflictSummary(conflict, desired: false) + "\n" + NSLocalizedString("准备修改为：", comment: "") + inlineConflictSummary(conflict, desired: true))
            }
        }
        .confirmationDialog(NSLocalizedString(voiceGlobalChange?.exitsGlobalPreset == true
            ? "退出系统听写将全局生效" : "核对语音设置", comment: ""), isPresented: Binding(
            get: { voiceGlobalChange != nil }, set: { if !$0 { voiceGlobalChange = nil } })) {
            if let request = voiceGlobalChange {
                Button(NSLocalizedString("写入键盘", comment: "")) {
                    voiceGlobalChange = nil; applyGlobalVoiceChange(request)
                }
            }
            Button(NSLocalizedString("取消", comment: ""), role: .cancel) { voiceGlobalChange = nil }
        } message: {
            if let request = voiceGlobalChange { Text(globalVoiceWarning(request)) }
        }
        .keyboardWriteResult($writeOutcome, onFinish: { completeEditingAfterSuccessfulWrite() })
    }

    private var inspectorHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Label(selectedPart.isKey
                      ? selectedPart.title + " · " + (currentSelectedKey.description.isEmpty ? "—" : currentSelectedKey.description)
                      : selectedPart.title, systemImage: selectedPart.systemImage)
                    .font(.system(size: 20, weight: .semibold))
                    .lineLimit(1)
                    .help(selectedPart.isKey ? currentSelectedKey.description : selectedPart.title)
                Spacer()
                if partIsDirty(selectedPart) {
                    Label("未同步", systemImage: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if selectedPart.isKey {
                    Button {
                        showsKeyHelp.toggle()
                    } label: {
                        Image(systemName: "questionmark.circle")
                            .foregroundStyle(.secondary)
                            .imageScale(.medium)
                    }
                    .buttonStyle(.borderless)
                    .onHover { showsKeyHelp = $0 }
                    .popover(isPresented: $showsKeyHelp, arrowEdge: .leading) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(NSLocalizedString("如何使用", comment: ""))
                                .font(.headline)
                            Divider()
                            Text(NSLocalizedString("1. 点击虚拟键盘对应按键选中它。", comment: ""))
                            Text(NSLocalizedString("2. 语音键先选预设；其他键按需选单键或宏。", comment: ""))
                            Text("3. 配置完成后点「写入键盘」同步到键盘。")
                            Text(NSLocalizedString("4. 切模式时 LCD 先显示描述，再回到该模式动图。", comment: ""))
                        }
                        .font(.callout)
                        .padding(16)
                        .frame(width: 270)
                    }
                }
            }
            if selectedPart.isKey {
                Text(NSLocalizedString("键盘切换模式时，LCD会先短暂显示这里的描述，然后回到模式动图。", comment: ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(selectedPart.subtitle)
                    .font(selectedPart == .oledDisplay ? .caption : .callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 权限诊断弹窗

    private var diagnosticsSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text(NSLocalizedString("权限诊断", comment: ""))
                        .font(.system(size: 20, weight: .semibold))
                    Spacer()
                    Button(NSLocalizedString("关闭", comment: "")) { showsDiagnostics = false }
                        .buttonStyle(.bordered)
                }

                GroupBox(NSLocalizedString("系统连接", comment: "")) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(voiceRelay.isListening ? Color.green : Color.orange)
                                .frame(width: 10, height: 10)
                            Text(voiceRelay.isListening ? NSLocalizedString("后台监听中", comment: "") : NSLocalizedString("等待系统权限", comment: ""))
                                .font(.callout.weight(.semibold))
                            Spacer()
                        }
                        HStack(spacing: 10) {
                            permissionBadge(title: "蓝牙", granted: bleManager.bluetoothPermissionGranted, kind: .bluetooth)
                            permissionBadge(title: NSLocalizedString("输入监控", comment: ""), granted: voiceRelay.inputMonitoringGranted, kind: .inputMonitoring)
                            permissionBadge(title: NSLocalizedString("辅助功能", comment: ""), granted: voiceRelay.accessibilityGranted, kind: .accessibility)
                        }
                        Text(voiceRelay.activeRouteSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Button(NSLocalizedString("重新检查权限", comment: "")) {
                                PermissionPanelRefresh.refresh(ble: bleManager, voice: voiceRelay, speech: nativeSpeech, userInitiated: true)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.top, 4)
                }

                GroupBox(NSLocalizedString("苹果原生转写", comment: "")) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(nativeSpeech.isStartingRecording ? Color.orange : (nativeSpeech.isRecording ? Color.red : (nativeSpeech.microphoneGranted && nativeSpeech.speechRecognitionGranted ? Color.green : Color.orange)))
                                .frame(width: 10, height: 10)
                            Text(nativeSpeech.isStartingRecording ? NSLocalizedString("正在启动麦克风", comment: "") : (nativeSpeech.isRecording ? NSLocalizedString("录音转写中", comment: "") : NSLocalizedString("等待触发", comment: "")))
                                .font(.callout.weight(.semibold))
                            Spacer()
                        }
                        HStack(spacing: 6) {
                            permissionBadge(title: NSLocalizedString("麦克风", comment: ""), granted: nativeSpeech.microphoneGranted, kind: .microphone, compact: true)
                            permissionBadge(title: NSLocalizedString("语音转写", comment: ""), granted: nativeSpeech.speechRecognitionGranted, kind: .speechRecognition, compact: true)
                            permissionBadge(title: "Siri", granted: nativeSpeech.siriEnabled, kind: .siri, compact: true)
                            permissionBadge(title: NSLocalizedString("听写", comment: ""), granted: nativeSpeech.dictationEnabled, kind: .dictation, compact: true)
                        }
                        Text(nativeSpeech.statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Divider()

                        HStack(spacing: 10) {
                            Circle()
                                .fill(nativeSpeech.isStartingRecording ? Color.orange : (nativeSpeech.isRecording ? Color.red : Color.clear))
                                .frame(width: 8, height: 8)
                            Text(nativeSpeech.isStartingRecording ? NSLocalizedString("正在启动麦克风", comment: "") : (nativeSpeech.isRecording ? NSLocalizedString("录音中", comment: "") : NSLocalizedString("转写测试", comment: "")))
                                .font(.callout.weight(.semibold))
                            Spacer()
                            if !nativeSpeech.transcriptPreview.isEmpty {
                                Text(nativeSpeech.transcriptPreview)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            } else if !nativeSpeech.lastCommittedText.isEmpty {
                                Text("最近写入：\(nativeSpeech.lastCommittedText)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        HStack(spacing: 8) {
                            Button(nativeSpeech.isStartingRecording ? NSLocalizedString("取消启动", comment: "") : (nativeSpeech.isRecording ? NSLocalizedString("结束并写入", comment: "") : NSLocalizedString("开始录音", comment: ""))) {
                                nativeSpeech.toggleRecordingFromVoiceKey()
                            }
                            .buttonStyle(.borderedProminent)
                            Button(NSLocalizedString("重新检查权限", comment: "")) {
                                PermissionPanelRefresh.refresh(ble: bleManager, voice: voiceRelay, speech: nativeSpeech, userInitiated: true)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.top, 4)
                }

                let voiceKey = currentModeDraft.key(for: .voice)
                if let preset = voiceKey.voicePreset, preset == .typeless {
                    GroupBox(NSLocalizedString("Fn 语音输入法", comment: "")) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(NSLocalizedString("Typeless / 微信语音 / 豆包输入法使用 F19 触发，并注入 Fn 按住/松开。", comment: ""))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(NSLocalizedString("排查请看 voice-relay.log（matched · function relay · post fn）。路径：~/Library/Application Support/AhaKeyConfig/diagnostics/", comment: ""))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            Button(NSLocalizedString("模拟按一次语音键", comment: "")) {
                                voiceRelay.simulateInspectorVoiceKeyTap(for: selectedMode)
                            }
                            .buttonStyle(.borderedProminent)
                            if let hint = voiceRelay.lastInspectorSimulateHint {
                                Text(hint)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(.top, 4)
                    }
                }

                GroupBox(NSLocalizedString("AhaType 状态", comment: "")) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Toggle(isOn: Binding(
                                get: { ahaType.isEnabled },
                                set: { ahaType.setEnabled($0) }
                            )) {
                                Text(NSLocalizedString("AhaType 云端整理", comment: ""))
                                    .font(.callout.weight(.semibold))
                            }
                            .toggleStyle(.switch)
                            Spacer()
                            Button(NSLocalizedString("刷新", comment: "")) { ahaType.refreshFromDisk() }
                                .buttonStyle(.borderless)
                                .font(.caption)
                        }
                        Text(ahaType.statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(ahaType.lastQuotaSummary)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.top, 4)
                }
            }
            .padding(24)
        }
        .frame(width: 500, height: 620)
    }

    // MARK: - Inspector Level 1 Summary

    private func summaryRow(_ title: String, value: String, dot: Color? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(NSLocalizedString(title, comment: ""))
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 76, alignment: .leading)
            HStack(spacing: 5) {
                if let dot {
                    Circle()
                        .fill(dot)
                        .frame(width: 7, height: 7)
                        .offset(y: -1)
                }
                Text(value)
                    .font(.callout)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 0.5)
        }
    }

    @ViewBuilder
    private var partSummaryContent: some View {
        switch selectedPart {
        case .key1:          voiceKeySummary
        case .key2, .key3, .key4: actionKeySummary
        case .oledDisplay:
            if usesLegacyEditor { oledSummary }
            else {
                StudioScreenSummaryView(model: resourceInspectorModel, presentation: lcdInspectorModel,
                                        ble: bleManager, session: inspectorSession, mode: selectedMode)
            }
        case .lightBar:      lightBarSummary
        case .toggleSwitch:  switchSummary
        case .modeButton:
            summaryRow(NSLocalizedString("待机时间", comment: ""), value: standbySummary)
            summaryRow(NSLocalizedString("应用范围", comment: ""), value: NSLocalizedString("全部模式", comment: ""))
        }
    }

    private var standbySummary: String {
        guard let actual = deviceInspectorModel.standbyFact?.value else {
            return NSLocalizedString("尚未读取", comment: "")
        }
        return actual == 0
            ? NSLocalizedString("不自动待机", comment: "")
            : String(format: NSLocalizedString("%d 分钟", comment: ""), Int(actual))
    }

    @ViewBuilder
    private var voiceKeySummary: some View {
        let key = currentSelectedKey
        let preset = key.voicePreset ?? .custom
        summaryRow(NSLocalizedString("输入方式", comment: ""), value: preset.title)
        summaryRow(NSLocalizedString("快捷键", comment: ""), value: key.displaySummary)
        if let raw = voiceConfiguration.readOnlyBinding(for: selectedMode) {
            summaryRow(NSLocalizedString("原普通键位（只读）", comment: ""), value: StudioKeyWriteProposal.summary(raw))
        }
        if preset.usesAppTranscription {
            summaryRow(NSLocalizedString("触发方式", comment: ""), value: NSLocalizedString("短按 + 长按", comment: ""))
            let permCount = [nativeSpeech.microphoneGranted, nativeSpeech.speechRecognitionGranted,
                             nativeSpeech.siriEnabled, nativeSpeech.dictationEnabled].filter { $0 }.count
            summaryRow(NSLocalizedString("转写权限", comment: ""),
                       value: String(format: NSLocalizedString("%d/4 已授权", comment: ""), permCount),
                       dot: permCount == 4 ? .green : .orange)
        }
        summaryRow(NSLocalizedString("语音桥", comment: ""), value: voiceRelay.isListening ? NSLocalizedString("运行中", comment: "") : NSLocalizedString("等待权限", comment: ""),
                   dot: voiceRelay.isListening ? .green : .orange)
        summaryRow(NSLocalizedString("按键描述", comment: ""), value: key.description.isEmpty ? "—" : key.description)
        if let voiceConfigurationError {
            Text(voiceConfigurationError).font(.caption).foregroundStyle(.orange)
        }
        Text(NSLocalizedString(pendingGlobalVoiceChange
            ? "上次语音切换未确认，部分设置可能已生效；请暂缓使用语音键，重新读取并保存核对。"
            : (currentSelectedKey == voiceConfiguration.key(for: selectedMode)
                ? "此模式的语音方案已启用。" : "当前改动尚未生效，写入键盘后启用。"), comment: ""))
            .font(.caption).foregroundStyle(.secondary).padding(.vertical, 6)
        deferredVoiceTranscripts
    }

    @ViewBuilder
    private var deferredVoiceTranscripts: some View {
        if !nativeSpeech.deferredTranscripts.isEmpty {
            ForEach(nativeSpeech.deferredTranscripts) { item in
                VStack(alignment: .leading, spacing: 6) {
                    if item.requiresReview {
                        Text(NSLocalizedString("识别尚未确认完整内容。请结合此前内容核对并补全后复制，不会自动粘贴。", comment: ""))
                            .font(.caption).foregroundStyle(.orange)
                        if let previous = item.previousText, !previous.isEmpty {
                            Text(NSLocalizedString("此前识别的内容", comment: "")).font(.caption.weight(.semibold))
                            Text(previous).font(.caption).textSelection(.enabled)
                        }
                        TextEditor(text: Binding(get: { item.text }, set: { nativeSpeech.editDeferredTranscript(id: item.id, text: $0) }))
                            .font(.caption).frame(minHeight: 80, maxHeight: 140)
                            .accessibilityLabel(NSLocalizedString("待核对的转写", comment: ""))
                    } else {
                        Text(NSLocalizedString("上一段转写稍晚完成，已保留，可复制后自行粘贴。", comment: ""))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(item.text).font(.caption).lineLimit(2).textSelection(.enabled)
                    }
                    Button(NSLocalizedString(item.requiresReview ? "复制核对后的文字" : "复制已完成的转写", comment: "")) {
                        nativeSpeech.copyDeferredTranscript(id: item.id, confirmedReview: item.requiresReview)
                    }.disabled(item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    @ViewBuilder
    private var actionKeySummary: some View {
        let key = currentSelectedKey
        summaryRow(NSLocalizedString("绑定", comment: ""), value: key.displaySummary)
        summaryRow("类型", value: key.usesMacro ? "固件宏（\(key.macro.count) 步）" : "单键 / 组合键")
        summaryRow(NSLocalizedString("按键描述", comment: ""), value: key.description.isEmpty ? "—" : key.description)
    }

    @ViewBuilder
    private var oledSummary: some View {
        let oled = currentModeDraft.oled
        summaryRow("动图", value: oled.localAssetPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "默认动图")
        summaryRow("播放速度", value: "\(oled.framesPerSecond) FPS")
        summaryRow("状态行", value: oled.statusLine.isEmpty ? "—" : String(oled.statusLine.prefix(32)))
    }

    @ViewBuilder
    private var lightBarSummary: some View {
        if !usesLegacyEditor {
            ForEach(IDEState.allCases) { state in
                let item = StudioLightDrafts.Target.effect(mode: UInt8(selectedMode.rawValue), state: state.rawValue)
                let value = lightInspectorModel.values.drafts[item]
                summaryRow(state.shortLabel, value: value.map { LightEffectStyle(firmwareIndex: $0)?.title ?? NSLocalizedString("未知灯效（只读）", comment: "") } ?? NSLocalizedString("未读取", comment: ""))
            }
            summaryRow("全局亮度", value: lightInspectorModel.values.drafts[.brightness].map { "\($0)%" } ?? NSLocalizedString("未读取", comment: ""))
        } else {
            legacyLightBarSummary
        }
    }

    @ViewBuilder
    private var legacyLightBarSummary: some View {
        let lb = currentModeDraft.lightBar
        ForEach(IDEState.allCases) { state in
            summaryRow(state.shortLabel, value: lb.effect(for: state).title)
        }
        summaryRow("亮度", value: "\(lb.brightness)%")
    }

    @ViewBuilder
    private var switchSummary: some View {
        let agentReady = agentManager.isInstalled && agentManager.isRunning && bleManager.agentBLEConnectedProvider()
        summaryRow(NSLocalizedString("当前档位", comment: ""), value: currentSwitchTitle,
                   dot: currentSwitchTitle == NSLocalizedString("自动批准", comment: "") ? .green : .indigo)
        summaryRow("后台", value: agentReady ? "已连接" : "未连接",
                   dot: agentReady ? .green : .orange)
        summaryRow(NSLocalizedString("作用范围", comment: ""), value: NSLocalizedString("已接管的会话", comment: ""))
    }

    // MARK: - Inspector Level 2 Detail

    private var keyInspector: some View {
        let key = currentSelectedKey
        return VStack(alignment: .leading, spacing: 16) {
            StudioInspectorSection(NSLocalizedString("按键描述", comment: "")) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField(NSLocalizedString("例如 Record / Accept / Reject / Backspace", comment: ""), text: selectedKeyDescriptionBinding)
                        .textFieldStyle(.roundedBorder)
                    if currentSelectedKey.description.containsNonASCII {
                        Text("键盘描述只支持英文字符。新设置不会自动过滤或截断，请修改后再保存。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if inlineKeyTarget == nil, !usesLegacyEditor {
                        Text("保存前会重新读取并核对，只修改当前选中的按键。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if selectedMode == .mode0 {
                        Text(NSLocalizedString("Mode 1 默认文案：Record / Accept / Reject / Backspace", comment: ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
            }
            .disabled(inlineKeyControlsDisabled || (key.role == .voice && key.voicePreset == .systemDictation))

            if key.role == .voice {
                if let voiceConfigurationError { Text(voiceConfigurationError).font(.caption).foregroundStyle(.orange) }
                deferredVoiceTranscripts
                StudioInspectorSection(NSLocalizedString("语音输入方式", comment: "")) {
                    VStack(alignment: .leading, spacing: 12) {
                        VoicePresetPicker(
                            selectedPreset: (key.voicePreset ?? .custom).pickerCategory,
                            onSelect: applyVoicePreset
                        )
                        if (key.voicePreset ?? .custom).usesAppTranscription {
                            Text(NSLocalizedString("保存后，当前模式的语音键由 App 在后台转写并回填。", comment: ""))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if inlineCurrentK1Route != nil {
                            Text(NSLocalizedString("仅修改当前模式的语音方案和按键描述，其他模式保持不变。", comment: ""))
                                .font(.caption).foregroundStyle(.tertiary)
                        } else if inlineKeyFact != nil, inlineVoiceState != nil {
                            Text(NSLocalizedString("仅修改当前模式键位；退出 Consumer 会全局生效，其他模式改发各自已保存的普通键位。", comment: ""))
                                .font(.caption).foregroundStyle(.tertiary)
                        } else {
                            Text(NSLocalizedString("尚未读取", comment: ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let route = inlineCurrentK1Route, let fact = inlineKeyFact {
                            Text(NSLocalizedString("键盘当前：", comment: "") + StudioK1VoiceProposal.summary(route: route, actual: fact.value))
                                .font(.caption).foregroundStyle(.secondary)
                        } else if let state = inlineVoiceState {
                            Text(NSLocalizedString(state == 2 ? "键盘当前：系统听写（Consumer，全局）" : "键盘当前：普通键绑定", comment: ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if key.voicePreset == .systemDictation, let state = inlineVoiceState,
                           state != 2, inlineKeyFact != nil, inlineCurrentK1Route == nil {
                            StudioFirmwareSupportMessage(
                                message: NSLocalizedString("当前键盘已退出系统听写，此固件暂不支持客户端一键恢复。", comment: ""),
                                knownLimitation: true)
                                .foregroundStyle(.orange)
                        }
                        if key.voicePreset?.isMacOSNativeFamily == true {
                            Text(NSLocalizedString("当前使用 App 本地转写，保存其他选择后才切换方案。", comment: ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if (key.voicePreset ?? .custom).pickerCategory == .custom {
                            Picker(NSLocalizedString("快捷键类型", comment: ""), selection: customVoiceTriggerBinding) {
                                Text(NSLocalizedString("普通组合键", comment: "")).tag(false)
                                Text("Fn / Globe").tag(true)
                            }
                            if customVoiceTriggerBinding.wrappedValue {
                                Text(NSLocalizedString("在目标输入法中启用 Fn/Globe 语音快捷键，并保持 Studio 运行。", comment: ""))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if pendingGlobalVoiceChange {
                            Text(NSLocalizedString("上次语音切换未确认，部分设置可能已生效；请暂缓使用语音键，重新读取并保存核对。", comment: ""))
                                .font(.caption).foregroundStyle(.orange)
                        }
                        if !pendingGlobalVoiceChange, currentSelectedKey != voiceConfiguration.key(for: selectedMode) {
                            Button(NSLocalizedString("撤销此键草稿", comment: "")) {
                                let applied = voiceConfiguration.key(for: selectedMode)
                                updateSelectedKey { $0 = applied }
                            }
                        }
                    }
                    .padding(.top, 4)
                }
                .disabled(inlineKeyControlsDisabled)
            } else {
                StudioInspectorSection(NSLocalizedString("按键职责", comment: "")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(key.role.manualText)
                            .font(.callout)
                        Text("保存前请核对快捷键和描述。新固件只应用此键变化的字段，不覆盖其他键位和显示配置。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            // ── 触发方式（短按 / 长按 Tab）──────────────────────────────
            if key.role != .voice || key.voicePreset != .systemDictation {
            StudioInspectorSection(NSLocalizedString("触发方式", comment: "")) {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 12) {
                        let usesFnRelay = key.role == .voice && [.typeless, .wechat, .doubao].contains(key.voicePreset ?? .custom)
                        if !usesFnRelay {
                            Picker("", selection: $selectedTriggerTab) {
                                Text(NSLocalizedString("短按", comment: "")).tag(0)
                                Text(NSLocalizedString("长按", comment: "")).tag(1)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()

                            Divider()
                        }

                        if usesFnRelay {
                            Label(NSLocalizedString("按住 Fn/Globe，松手结束", comment: ""), systemImage: "hand.point.up")
                                .font(.callout.weight(.semibold))
                            Text(NSLocalizedString("Studio 将 F19 的按下和松开转为 Fn/Globe，不需要另设长按绑定。", comment: ""))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if key.role == .voice, (key.voicePreset ?? .custom).usesAppTranscription {
                            // ── 语音键触发方式 ──────────────────────────────
                            if selectedTriggerTab == 0 {
                                VStack(alignment: .leading, spacing: 10) {
                                    Label(NSLocalizedString("按一下开始，再按一下结束", comment: ""), systemImage: "hand.tap.fill")
                                        .font(.callout.weight(.semibold))
                                    Text(NSLocalizedString("录音开始时确定是否使用 AhaType；本段录音不随之后的模式或开关变化。", comment: ""))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Toggle(isOn: voicePolicyBinding(\.shortPressAhaType)) {
                                        HStack(spacing: 6) {
                                            Text(NSLocalizedString("使用 AhaType 整理", comment: ""))
                                                .font(.callout)
                                            if !ahaType.isEnabled {
                                                Text(NSLocalizedString("（AhaType 总开关已关闭）", comment: ""))
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                    .toggleStyle(.switch)

                                    Divider()

                                    // 绑定摘要（短按 = 语音键 HID 绑定）
                                    if !key.usesMacro {
                                        HStack {
                                            Text(key.displaySummary)
                                                .font(.system(.callout, design: .rounded).weight(.semibold))
                                                .lineLimit(1)
                                            Spacer()
                                            Text(NSLocalizedString("底层 HID", comment: ""))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Picker("", selection: selectedKeyBindingModeBinding) {
                                        Text(NSLocalizedString("单键 / 组合键", comment: "")).tag(KeyBindingMode.shortcut)
                                        Text(NSLocalizedString("宏", comment: "")).tag(KeyBindingMode.macro)
                                    }
                                    .pickerStyle(.segmented)
                                    .labelsHidden()
                                    .disabled((key.voicePreset ?? .custom) != .custom)
                                    if key.usesMacro {
                                        macroEditor(for: key)
                                    } else {
                                        ShortcutBindingEditor(shortcut: selectedKeyShortcutBinding)
                                    }
                                    if inlineKeyTarget == nil {
                                        Text(voicePresetDetail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        if (key.voicePreset ?? .custom) != .custom {
                                            Text(NSLocalizedString("语音键预设会固定使用单键绑定；如需录制宏，请先把预设改为自定义快捷键。", comment: ""))
                                                .font(.caption)
                                                .foregroundStyle(.orange)
                                        }
                                    }
                                }
                            } else {
                                // 长按 Tab（语音键）— 始终开启，仅配置 AhaType 与阈值
                                VStack(alignment: .leading, spacing: 10) {
                                    Label(NSLocalizedString("按住录音，松手即发送", comment: ""), systemImage: "hand.draw.fill")
                                        .font(.callout.weight(.semibold))
                                    Text(NSLocalizedString("按住语音键录音。松手后按下方设置整理并写入。", comment: ""))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Toggle(isOn: voicePolicyBinding(\.longPressAhaType)) {
                                        HStack(spacing: 6) {
                                            Text(NSLocalizedString("使用 AhaType 整理", comment: ""))
                                                .font(.callout)
                                            if !ahaType.isEnabled {
                                                Text(NSLocalizedString("（AhaType 总开关已关闭）", comment: ""))
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                    .toggleStyle(.switch)
                                    HStack(spacing: 10) {
                                        Text(NSLocalizedString("触发阈值", comment: ""))
                                            .font(.callout)
                                        Slider(
                                            value: Binding(
                                                get: { Double(selectedVoicePolicy.longPressThresholdMs) },
                                                set: { voicePolicyBinding(\.longPressThresholdMs).wrappedValue = Int($0) }
                                            ),
                                            in: 200...2000,
                                            step: 50
                                        )
                                        Text("\(selectedVoicePolicy.longPressThresholdMs) ms")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .frame(width: 58, alignment: .trailing)
                                    }
                                }
                            }
                        } else {
                            // ── 普通键触发方式 ──────────────────────────────
                            if selectedTriggerTab == 0 {
                                VStack(alignment: .leading, spacing: 10) {
                                    if !key.usesMacro {
                                        HStack {
                                            Text(key.displaySummary)
                                                .font(.system(.callout, design: .rounded).weight(.semibold))
                                                .lineLimit(2)
                                            Spacer()
                                            Text(NSLocalizedString("底层 HID", comment: ""))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Picker("", selection: selectedKeyBindingModeBinding) {
                                        Text(NSLocalizedString("单键 / 组合键", comment: "")).tag(KeyBindingMode.shortcut)
                                        Text(NSLocalizedString("宏", comment: "")).tag(KeyBindingMode.macro)
                                    }
                                    .pickerStyle(.segmented)
                                    .labelsHidden()
                                    if key.usesMacro {
                                        macroEditor(for: key)
                                    } else {
                                        ShortcutBindingEditor(shortcut: selectedKeyShortcutBinding)
                                    }
                                }
                                .disabled(key.role == .voice && (key.voicePreset ?? .custom) != .custom)
                            } else {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label(NSLocalizedString("不支持独立长按绑定", comment: ""), systemImage: "info.circle")
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(.orange)
                                    Text(NSLocalizedString("当前按键协议只写入一组绑定。按住同一个键与为长按设置不同动作是两种功能。", comment: ""))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .disabled(inlineKeyControlsDisabled)
                    if inlineKeyTarget != nil {
                        inlineKeyStatus
                        VStack(alignment: .leading, spacing: 6) {
                            Text(NSLocalizedString("保存前会重新读取并核对，只修改当前选中的按键。", comment: ""))
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
            }
            .onChange(of: selectedPart) { _ in selectedTriggerTab = 0 }
            } else {
                inlineKeyStatus
            }
        }
    }

    // MARK: - 宏编辑器视图

    private func macroEditor(for key: AhaKeyKeyDraft) -> some View {
        MacroStepsEditor(steps: Binding(
            get: { currentSelectedKey.macro },
            set: { next in updateSelectedKey { $0.macro = next } }
        ))
    }

    @ViewBuilder private var oledInspector: some View {
        if !usesLegacyEditor {
            VStack(alignment: .leading, spacing: 14) {
                StudioInspectorSection {
                    StudioResourceInspectorView(model: resourceInspectorModel, ble: bleManager, session: inspectorSession,
                        presentation: lcdInspectorModel, theme: deviceThemeModel, mode: selectedMode, onWrite: { writeLCDSettings() })
                }
                if let message = lcdInspectorModel.message {
                    Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .disabled(lcdInspectorModel.isWriting)
            .confirmationDialog(lcdNeedsOverwrite ? NSLocalizedString("覆盖当前键盘的画面？", comment: "") :
                NSLocalizedString("写入屏幕设置？", comment: ""), isPresented: $confirmsLCDWrite, titleVisibility: .visible) {
                Button(lcdNeedsOverwrite ? NSLocalizedString("确认覆盖", comment: "") : NSLocalizedString("确认写入", comment: ""),
                       role: .destructive) {
                    guard let target = lcdWriteConfirmationDeviceID, target == resourceInspectorModel.deviceID else {
                        writeOutcome = .init(succeeded: false, message: NSLocalizedString("目标键盘已变化，请重新读取后确认写入。", comment: ""))
                        return
                    }
                    writeLCDSettings()
                }
                Button(NSLocalizedString("取消", comment: ""), role: .cancel) {}
            } message: { Text(lcdWriteSummary) }
            .alert(NSLocalizedString("已取消本次上传", comment: ""), isPresented: $showsResourceCancellationNotice) {
                Button(NSLocalizedString("知道了", comment: ""), role: .cancel) {}
            } message: {
                Text(WS3ResourceUploadGuidance.cancelled)
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                StudioFirmwareSupportMessage(
                    message: NSLocalizedString("旧固件可设置各模式的默认动图，键盘上的素材无法回读。", comment: ""),
                    knownLimitation: true)
                    .foregroundStyle(.secondary)
                StudioDeviceThemeRow(model: deviceThemeModel, ble: bleManager,
                    session: inspectorSession, blocked: componentBusy)
                legacyOLEDInspector
            }
        }
    }

    private var lcdSelectedPresentation: WS3PresentationMode { resourceInspectorModel.entry >= 16 ? .multi : .single }
    private var lcdArtworkEntries: [UInt8] {
        StudioScreenArtworkPlan.pending(mode: selectedMode.rawValue, presentation: lcdSelectedPresentation, dirty: resourceInspectorModel.screenDirtyEntries)
    }
    private var lcdHasDisplayChanges: Bool {
        guard !usesLegacyEditor else { return false }
        return !lcdArtworkEntries.isEmpty || lcdInspectorModel.hasSettingsDraft ||
            (lcdInspectorModel.overview?.connected == true &&
                (lcdInspectorModel.overview?.requestedMode ?? .single) != lcdSelectedPresentation)
    }
    private var lcdWriteDeviceID: String? {
        lcdHasDisplayChanges ? resourceInspectorModel.deviceID : deviceThemeModel.deviceID
    }
    private var canWriteLCD: Bool {
        guard lcdHasDisplayChanges || deviceThemeModel.hasDraft, let target = lcdWriteDeviceID else { return false }
        return !deviceThemeModel.hasDraft || deviceThemeModel.deviceID == target
    }
    private var lcdNeedsOverwrite: Bool { lcdHasDisplayChanges && resourceInspectorModel.hasPendingOnOtherKeyboard && !lcdArtworkEntries.isEmpty }
    private var lcdWriteTitle: String {
        lcdNeedsOverwrite ? NSLocalizedString("覆盖到当前键盘", comment: "") : NSLocalizedString("写入键盘", comment: "")
    }
    private var lcdWriteSummary: String {
        var lines: [String] = []
        if let deviceID = lcdWriteConfirmationDeviceID {
            let name = bleManager.deviceUUIDForDisplay == deviceID ? bleManager.deviceNameForDisplay : nil
            lines.append(String(format: NSLocalizedString("目标键盘：%@", comment: ""), name ?? deviceID))
        }
        lines.append(contentsOf: lcdArtworkEntries.map(lcdArtworkTitle))
        if lcdSelectedPresentation == .single, lcdArtworkEntries.contains(UInt8(selectedMode.rawValue * 4 + 3)) {
            lines.append(NSLocalizedString("已完成画面也用于键盘默认画面。", comment: ""))
        }
        if let theme = deviceThemeModel.draft {
            lines.append(NSLocalizedString("主题风格", comment: "") + "：" + (theme == .light ? "Light 浅色" : "Dark 深色"))
        }
        lines.append(NSLocalizedString("显示模式", comment: "") + "：" + NSLocalizedString(lcdSelectedPresentation == .multi ? "多任务" : "单任务", comment: ""))
        if lcdInspectorModel.followDraft != nil { lines.append(NSLocalizedString("跟随当前终端", comment: "")) }
        if !lcdArtworkEntries.isEmpty {
            lines.append(NSLocalizedString("开始后可能覆盖原素材；失败或取消不保证恢复。其他模式草稿保留。", comment: ""))
            if lcdArtworkEntries.contains(where: { !resourceInspectorModel.defaultDrafts.contains($0) }) {
                lines.append(WS3ResourceUploadGuidance.cancellationRisk)
            }
        }
        return lines.joined(separator: "\n")
    }
    private func lcdArtworkTitle(_ entry: UInt8) -> String {
        let names = ["默认画面", "进行中", "等待处理", "已完成"]
        let index = entry >= 16 ? Int(entry - 15) : Int(entry % 4)
        return NSLocalizedString(entry >= 16 ? "多任务画面" : "单任务画面", comment: "") + " · " + NSLocalizedString(names[index], comment: "")
    }
    private func requestLCDWrite() {
        guard canWriteLCD else { return }
        if !lcdHasDisplayChanges || lcdArtworkEntries.isEmpty { writeLCDSettings() }
        else {
            lcdWriteConfirmationDeviceID = resourceInspectorModel.deviceID
            confirmsLCDWrite = true
        }
    }
    private func writeLCDSettings() {
        guard let deviceID = lcdWriteDeviceID else { return }
        let hasDisplayChanges = lcdHasDisplayChanges
        let presentation = lcdSelectedPresentation
        if hasDisplayChanges, presentation == .single {
            do { try resourceInspectorModel.stageCompletedFallback(mode: selectedMode) }
            catch { writeOutcome = .init(succeeded: false, message: error.localizedDescription); return }
        }
        // Artwork leases can reconnect the Agent. Reapply the selected mode
        // even if it matched the connection before uploading.
        if hasDisplayChanges { lcdInspectorModel.chooseMode(presentation, force: true) }
        lcdSubmittedEntry = hasDisplayChanges ? resourceInspectorModel.entry : nil
        let actions = (hasDisplayChanges ? lcdArtworkEntries : []).map { entry in
            let restoring = resourceInspectorModel.defaultDrafts.contains(entry)
            return StudioLCDInspectorModel.ArtworkAction(title: lcdArtworkTitle(entry)) {
                guard resourceInspectorModel.deviceID == deviceID else { throw StudioInspectorSession.Failure.deviceChanged }
                resourceInspectorModel.selectEntry(entry)
                let confirmed = await withCheckedContinuation { continuation in
                    resourceInspectorModel.write(ble: bleManager, session: inspectorSession, restoring: restoring) {
                        continuation.resume(returning: $0)
                    }
                }
                guard confirmed else { throw StudioLCDInspectorModel.Failure.artworkNeedsAttention }
            }
        }
        let settings: [StudioLCDInspectorModel.WriteAction] = deviceThemeModel.hasDraft ? [
            .init(title: NSLocalizedString("主题风格", comment: "")) {
                try await deviceThemeModel.writeDraft(expectedDeviceID: deviceID,
                    using: .production(ble: bleManager, session: inspectorSession))
            }
        ] : []
        lcdInspectorModel.write(artwork: actions, settings: settings, deviceID: deviceID,
            using: .production(ble: bleManager))
    }

    private var legacyOLEDInspector: some View {
        VStack(alignment: .leading, spacing: 16) {
            StudioInspectorSection("当前模式的 LCD 动图") {
                VStack(alignment: .leading, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.black.opacity(0.9))
                            .frame(height: 140)

                        if let path = currentModeDraft.oled.localAssetPath {
                            AnimatedGIFView(
                                path: path,
                                fps: currentModeDraft.oled.framesPerSecond
                            )
                                .frame(height: 112)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        } else {
                            VStack(spacing: 10) {
                                Image(systemName: "photo.artframe")
                                    .font(.system(size: 28))
                                    .foregroundStyle(.white.opacity(0.8))
                                Text("当前仅支持动图")
                                    .foregroundStyle(.white.opacity(0.85))
                                Text("文字、token、模型状态显示开发中")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Button("选择 GIF 或图片") {
                            selectOLEDGIF()
                        }
                        .buttonStyle(.bordered)

                        Button("预览动图") {
                            showsOLEDPlaybackPreview = true
                        }
                        .buttonStyle(.bordered)
                        .disabled(currentModeDraft.oled.localAssetPath == nil)

                        Button("清空") {
                            clearCurrentOLED()
                        }
                        .buttonStyle(.bordered)

                        Spacer()

                        Text("当前目标：\(selectedMode.title)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Stepper(value: oledFramesPerSecondBinding, in: 1 ... 30) {
                        Text("播放速度 \(currentModeDraft.oled.framesPerSecond) FPS")
                    }

                    Text(NSLocalizedString("图片会自动适配屏幕；长动图自动抽帧到最多 70 帧。", comment: ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(currentModeDraft.oled.statusLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }

            StudioInspectorSection(NSLocalizedString("显示逻辑", comment: "")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("切换到当前模式时，LCD 会先显示该模式的按键描述，约 1 秒后回到该模式动图。")
                    Text(NSLocalizedString("后续会继续增加文字状态、token 用量、模型环境等信息显示能力。", comment: ""))
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var lightBarInspector: some View {
        Group {
            if !usesLegacyEditor {
                StudioLightInspectorView(model: lightInspectorModel, session: inspectorSession,
                                         presentation: lightPresentationModel, bleManager: bleManager, mode: selectedMode, selectPreviewState: { value in
                                             if let state = IDEState(rawValue: value) { lightBarPreview = state }
                                         })
            } else {
                legacyLightBarInspector
            }
        }
    }

    private func requestLightWrite() {
        lightCompletedMessage = nil; lightCompletedWrites = false
        if lightInspectorModel.writePlan(for: selectedMode)?.items.isEmpty == false {
            lightInspectorModel.writeChanges(mode: selectedMode, ble: bleManager, session: inspectorSession)
        } else { applyLightPresentation() }
    }

    private func applyLightPresentation() {
        let deviceID = inspectorSession.editingDeviceID ?? lightInspectorModel.values.facts[.brightness]?.deviceID
        lightPresentationModel.write(artwork: [], deviceID: deviceID, using: .production(ble: bleManager))
    }

    private var legacyLightBarInspector: some View {
        let busy = isSyncing || inspectorSession.isBusy
        let current = currentModeDraft.lightBar
        let baseline = lastSyncedDraft.draft(for: selectedMode).lightBar
        return VStack(alignment: .leading, spacing: 16) {
            if bleManager.supportsConfigurableLighting == false {
                Label("当前键盘固件不支持可写灯效", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
            StudioLightStateSelector(selectedState: lightBarPreview.rawValue,
                dirtyStates: Set(IDEState.workflowOrder.compactMap { state in
                    current.effect(for: state) != baseline.effect(for: state) ? state.rawValue : nil
                }), enabled: !busy, select: { value in
                    if let state = IDEState(rawValue: value) { lightBarPreview = state }
                })
            Text("选择灯效").font(.subheadline.weight(.semibold))
            StudioLightEffectPicker(selection: current.effect(for: lightBarPreview),
                enabled: !busy, previewEnabled: !busy && bleManager.supportsConfigurableLighting != false,
                select: { lightEffectBinding(for: lightBarPreview).wrappedValue = $0 },
                preview: { previewLightEffect($0) })
            Divider().padding(.top, 2)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(NSLocalizedString("全局亮度", comment: "")).font(.subheadline.weight(.semibold))
                    if current.brightness != baseline.brightness {
                        Circle().fill(Color.orange).frame(width: 5, height: 5).accessibilityLabel("未保存")
                    }
                    Spacer()
                    Text("\(current.brightness)%").font(.caption.monospacedDigit())
                }
                Slider(value: brightnessBinding, in: 1...100, step: 1)
                    .disabled(busy).accessibilityLabel(NSLocalizedString("灯光亮度", comment: ""))
            }
        }
    }

    private var switchInspector: some View {
        Group {
            if !usesLegacyEditor {
                StudioDeviceInspectorView(model: deviceInspectorModel, ble: bleManager,
                    session: inspectorSession, lever: true,
                    leverApprovalContent: { kind, ownsStatusUpdates in
                        AnyView(leverPermissions(for: kind, pollsStatus: ownsStatusUpdates).disabled(componentBusy))
                    })
            } else {
                leverPermissions().disabled(componentBusy)
            }
        }
    }

    private var leverIDEHooksInstalled: Bool {
        switch leverApprovalIDE {
        case .claude: return agentManager.claudeHooksInstalled
        case .cursor: return agentManager.cursorHooksInstalled
        case .codex: return agentManager.codexHooksInstalled
        case .kimi: return agentManager.kimiHooksInstalled
        }
    }

    @ViewBuilder private func leverPermissions(for approvalType: UInt8? = nil, pollsStatus: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                ForEach(LeverApprovalIDE.allCases, id: \.self) { ide in
                    Button { leverApprovalIDE = ide } label: {
                        Text(ide.rawValue).font(.caption)
                            .foregroundStyle(leverApprovalIDE == ide ? Color.accentColor : Color.secondary)
                            .frame(maxWidth: .infinity).padding(.vertical, 7)
                            .overlay(alignment: .bottom) {
                                if leverApprovalIDE == ide { Rectangle().fill(Color.accentColor).frame(height: 2) }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(leverApprovalIDE == ide ? .isSelected : [])
                }
            }
            if !agentManager.isRunning || !bleManager.agentBLEConnectedProvider() {
                HStack(alignment: .top) {
                    Text(NSLocalizedString("后台未连接，权限尚未同步。", comment: ""))
                        .font(.caption).foregroundStyle(.orange)
                    Spacer(minLength: 4)
                    if isEditingInspector {
                        Button(NSLocalizedString("后台连接…", comment: "")) { showsDeviceInfo = true }
                            .buttonStyle(.link).font(.caption)
                    }
                }
            }
            Group {
                switch leverApprovalIDE {
                case .claude, .cursor:
                    VStack(alignment: .leading, spacing: 6) {
                        Text(NSLocalizedString(approvalType == 0 ? "自动档由后台处理审批。" :
                            approvalType == 1 ? "手动档沿用应用原有审批。" :
                            "自动档由后台处理审批；手动档沿用应用原有审批。", comment: ""))
                        if !leverIDEHooksInstalled && isEditingInspector {
                            Button(NSLocalizedString("配置自动批准…", comment: "")) { showsDeviceInfo = true }
                                .buttonStyle(.link)
                        }
                    }.font(.caption).foregroundStyle(.secondary)
                case .codex:
                    VStack(alignment: .leading, spacing: 6) {
                        codexDesktopStatusText.font(.callout.weight(.semibold))
                        Text(NSLocalizedString(approvalType == 0 ? "授权后：自动档完全访问，下一轮生效。" :
                            approvalType == 1 ? "授权后：手动档请求批准，下一轮生效。" :
                            "授权后：自动档完全访问，手动档请求批准；下一轮生效。", comment: ""))
                            .font(.caption).foregroundStyle(.secondary)
                        if isEditingInspector {
                            Button(NSLocalizedString("管理会话权限…", comment: "")) {
                                CodexApprovalSetupController.shared.requestOffer(force: true)
                            }.buttonStyle(.link)
                        }
                    }
                    .task(id: pollsStatus) {
                        guard pollsStatus else { return }
                        while !Task.isCancelled {
                            let status = await agentManager.readCodexDesktopLeverStatus()
                            guard !Task.isCancelled else { break }
                            codexDesktopLeverStatus = status
                            do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { break }
                        }
                    }
                case .kimi:
                    StudioKimiPermissionsView(allowsManagement: isEditingInspector,
                        showsHeading: false, approvalType: approvalType, model: leverKimiPermissionsModel,
                        pollsStatus: pollsStatus)
                }
            }
            .id(leverApprovalIDE)
        }
    }

    @ViewBuilder
    private var codexDesktopStatusText: some View {
        if let status = codexDesktopLeverStatus {
            switch status.phase {
            case .waiting: Text(NSLocalizedString("等待识别会话", comment: ""))
            case .working: Text(NSLocalizedString("正在同步权限", comment: ""))
            case .synchronized: Text(NSLocalizedString("已同步，下一轮生效", comment: ""))
            case .notManaged: Text(NSLocalizedString("未接管，沿用 Codex 当前权限。", comment: ""))
            case .notSynchronized: Text(NSLocalizedString("尚未同步，以 Codex 当前权限为准", comment: ""))
            case .externalChange: Text(NSLocalizedString("已保留你修改的权限", comment: ""))
            }
        } else {
            Text(NSLocalizedString(agentManager.isRunning ? "正在读取权限状态…" : "后台未运行", comment: ""))
        }
    }

    private var statusBar: some View {
        HStack(spacing: 16) {
            Label("\(selectedPart.title) · \(selectedMode.title)", systemImage: selectedPart.systemImage)
                .font(.callout)
            Divider()
                .frame(height: 14)
            Text(syncBaselineSummary)
                .font(.callout)
            Divider()
                .frame(height: 14)
            Text(usesInlineLightEditor ? (lightInspectorModel.message ?? syncStatusMessage) : syncStatusMessage)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            if let lastSyncDate {
                Text("最近同步 \(Self.timeFormatter.string(from: lastSyncDate))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Button(NSLocalizedString("权限诊断", comment: "")) {
                showsDiagnostics = true
            }
            .buttonStyle(.borderless)
            .help(NSLocalizedString("查看语音权限状态与诊断日志", comment: ""))
            .sheet(isPresented: $showsDiagnostics) {
                diagnosticsSheet
                    .modifier(LivePermissionRefresh(bleManager: bleManager, voiceRelay: voiceRelay, nativeSpeech: nativeSpeech))
            }

            Button(NSLocalizedString("新手引导", comment: "")) {
                voiceRelay.showsPermissionOnboarding = false
                unifiedOnboardingCompleted = false
            }
            .buttonStyle(.borderless)
            .help(NSLocalizedString("重新打开 AhaKey Studio 新手引导", comment: ""))

            Button(NSLocalizedString("帮助中心", comment: "")) {
                showsHelpCenter = true
            }
            .buttonStyle(.borderless)
            .help(NSLocalizedString("打开内嵌的帮助中心", comment: ""))
            .sheet(isPresented: $showsHelpCenter) {
                HelpCenterSheet(
                    studioDraft: studioDraft,
                    selectedMode: selectedMode,
                    bleManager: bleManager
                )
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(chromeBarBackground)
    }

    private var chromeBarBackground: Color {
        Color(nsColor: .controlBackgroundColor)
    }

    private var currentModeDraft: AhaKeyModeDraft {
        studioDraft.draft(for: selectedMode)
    }

    private var currentSelectedKey: AhaKeyKeyDraft {
        let role = selectedPart.keyRole ?? .voice
        return currentModeDraft.key(for: role)
    }

    private var currentSwitchTitle: String { bleManager.leverTitleForDisplay }

    /// 取键盘当前实时状态 (lightMode/switchState/workMode)：
    /// - 主 App 已自连 BLE（编辑配置时）→ 用主 App 自己的 BLE 读数
    /// - 主 App 未连，但 agent 仍占用 BLE 在写共享文件 → 读 agent 发布的缓存
    /// - 两者都没有 → nil（画布回落到模拟）
    private var liveKeyboardLightMode: Int? { bleManager.lightModeForDisplay }
    private var liveKeyboardSwitchState: Int? { bleManager.switchStateForDisplay }
    private var liveKeyboardWorkMode: Int? { bleManager.workModeForDisplay }
    private var liveCanvasLightMode: Int? {
        // Inspect the selected draft on canvas; this does not send a preview.
        guard !(isEditingInspector && usesInlineLightEditor) else { return nil }
        guard let workMode = liveKeyboardWorkMode, selectedMode.rawValue == workMode else { return nil }
        return liveKeyboardLightMode
    }
    private var liveCanvasIDEStateValue: Int? {
        guard !(isEditingInspector && usesInlineLightEditor) else { return nil }
        guard let workMode = liveKeyboardWorkMode, selectedMode.rawValue == workMode else { return nil }
        return bleManager.liveIDEStateValue
    }
    private var liveCanvasSwitchState: Int { liveKeyboardSwitchState ?? 1 }

    private func cycleModeForward() {
        let all = AhaKeyModeSlot.allCases
        let next = all[(all.firstIndex(of: selectedMode)! + 1) % all.count]
        selectedMode = next
        syncStatusMessage = "正在浏览本地配置，键盘模式未改变。"
    }

    private var currentOLEDAssetURL: URL? {
        guard let path = currentModeDraft.oled.localAssetPath else { return nil }
        return URL(fileURLWithPath: path)
    }

    private var currentLightEffect: LightEffectStyle {
        currentModeDraft.lightBar.effect(for: lightBarPreview)
    }

    private var isEditingConfiguration: Bool {
        agentManager.bluetoothConnectionOwner == .ahaKeyStudio
    }

    // AhaKeyStudio 直连、Agent 已连上键盘、或正在交还蓝牙的过渡期，任一满足即视为设备已连接。
    private var isEffectivelyConnected: Bool {
        bleManager.isConnected || agentManager.isAgentBLEConnected || isTransitioningToKeyboardControl
    }

    private var shouldShowTopBarInstallStartButton: Bool {
        !agentManager.isInstalled || !agentManager.hooksInstalled
    }

    private var configurationModeDetail: String {
        if isEditingConfiguration {
            if bleManager.isConnected {
                return "AhaKey Studio 正在配置键盘"
            }
            return bleManager.isScanning ? "AhaKey Studio 正在连接键盘" : "AhaKey Studio 等待连接键盘"
        }
        // 蓝牙交给 Agent：若顶栏仍显示「安装启动」，说明 Hook/Agent 未齐备，勿与左侧「已连接」拼成「已可控制」。
        if !isEditingConfiguration && shouldShowTopBarInstallStartButton && isEffectivelyConnected {
            if agentManager.isRunning && agentManager.isAgentBLEConnected {
                return "Agent 正在控制键盘"
            }
            return "安装启动后才能控制键盘"
        }
        // 蓝牙交给 Agent 时：与左侧 infoPill「已连接」口径一致（isEffectivelyConnected），避免出现「已连接」+「等待键盘」的互斥文案。
        if isEffectivelyConnected {
            if agentManager.isRunning && agentManager.isAgentBLEConnected {
                return "Agent 正在控制键盘"
            }
            if agentManager.isRunning {
                return "键盘已连接；正在同步 Agent 连接状态"
            }
            return "键盘已连接"
        }
        if agentManager.isRunning {
            return "Agent 运行中，等待键盘连接"
        }
        if agentManager.isInstalled {
            return "Agent 已安装，正在准备控制"
        }
        return "需要安装 Agent 后才能控制键盘"
    }

    private var voicePresetDetail: String {
        let preset = currentSelectedKey.voicePreset ?? .custom
        return preset.detail
    }

    private func permissionBadge(title: String, granted: Bool, kind: AhaKeyOnboardingPermissionKind, compact: Bool = false) -> some View {
        HStack(spacing: compact ? 4 : 6) {
            Circle()
                .fill(granted ? Color.green : Color.orange)
                .frame(width: 8, height: 8)
            Text(title)
                .font(.caption.weight(.semibold))
            if granted {
                Text(NSLocalizedString("已开启", comment: "")).font(.caption).foregroundStyle(.secondary)
            } else {
                Button(NSLocalizedString("去开启", comment: "")) {
                    requestSingleSystemPermission(kind, bleManager: bleManager, voiceRelay: voiceRelay, nativeSpeech: nativeSpeech)
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, compact ? 6 : 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 999)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }

    private var currentSelectedKeySanitizedDescription: String {
        currentSelectedKey.description.sanitizedASCII(maxLength: 20)
    }

    private var selectedKeyDescriptionBinding: Binding<String> {
        Binding(
            get: { currentSelectedKey.description },
            set: { newValue in
                updateSelectedKey { key in
                    key.description = String(newValue.prefix(20))
                }
            }
        )
    }

    private var selectedKeyShortcutBinding: Binding<ShortcutBinding> {
        Binding(
            get: { currentSelectedKey.shortcut },
            set: { newValue in
                updateSelectedKey { $0.shortcut = newValue }
            }
        )
    }

    private var oledFramesPerSecondBinding: Binding<Int> {
        Binding(
            get: { currentModeDraft.oled.framesPerSecond },
            set: { newValue in
                updateCurrentMode { mode in
                    mode.oled.framesPerSecond = min(30, max(1, newValue))
                }
            }
        )
    }

    private var syncBaselineSummary: String {
        let changes = dirtyCount + (usesLegacyEditor ? 0 : lightInspectorModel.values.dirtyTargets.count)
        let known = baselineDeviceID.map { deviceID in
            AhaKeyModeSlot.allCases.reduce(into: 0) { count, mode in
                count += AhaKeyKeyRole.allCases.filter {
                    keyBaselines.key(deviceID: deviceID, mode: mode, role: $0) != nil
                }.count
            }
        } ?? 0
        let status = String(format: NSLocalizedString("未同步改动 %d", comment: ""), changes)
        let baselineStatus = known == 16 ? status : status + " · " + String(format: NSLocalizedString("%d 键待核对", comment: ""), 16 - known)
        return inlineKeyUnconfirmed.isEmpty ? baselineStatus : baselineStatus + " · " +
            String(format: NSLocalizedString("%d 项写入待确认", comment: ""), inlineKeyUnconfirmed.count)
    }

    private var hasUnsyncedChanges: Bool {
        dirtyCount > 0
    }

    private var dirtyCount: Int {
        AhaKeyModeSlot.allCases.reduce(into: 0) { count, mode in
            let current = studioDraft.draft(for: mode)
            let baseline = lastSyncedDraft.draft(for: mode)
            for role in AhaKeyKeyRole.allCases where current.key(for: role) != baseline.key(for: role) {
                count += 1
            }
            if usesLegacyEditor && (current.oled != baseline.oled || current.oled.needsDeviceUpload) {
                count += 1
            }
            if usesLegacyEditor && current.lightBar != baseline.lightBar {
                count += 1
            }
        } + (deviceThemeModel.hasDraft ? 1 : 0) + (usesLegacyEditor ? 0 :
            resourceInspectorModel.screenDirtyEntries.count + (lcdInspectorModel.hasSettingsDraft ? 1 : 0) + (lightPresentationModel.hasSettingsDraft ? 1 : 0) + (deviceInspectorModel.standbyDirty ? 1 : 0) + (deviceInspectorModel.leverDirty ? 1 : 0))
    }

    private func clearCurrentOLED() {
        updateCurrentMode { mode in
            mode.oled.localAssetPath = nil
            mode.oled.statusLine = AhaKeyOLEDDraft.default(for: selectedMode).statusLine
            mode.oled.needsDeviceUpload = false
        }
    }

    private func applyVoicePreset(_ preset: VoicePreset) {
        if preset == .custom {
            guard (currentSelectedKey.voicePreset ?? .custom).pickerCategory != .custom else { return }
            customVoiceTriggerBinding.wrappedValue = true
            return
        }
        updateSelectedKey { key in
            let isNewCloudPreset = preset == .ahaTypeCloud && key.voicePreset != .ahaTypeCloud
            key.voicePreset = preset
            if preset != .custom && preset != .systemDictation {
                key.shortcut = preset.defaultBinding
                key.macro = []
            }
            if isNewCloudPreset {
                var policy = key.voiceProcessingPolicy ?? selectedVoicePolicy
                policy.shortPressAhaType = true; policy.longPressAhaType = true
                key.voiceProcessingPolicy = policy
            }
            if key.description.isEmpty {
                key.description = key.role.defaultDescription
            }
        }
    }

    // MARK: - 宏编辑

    /// 按键当前处于 "宏" 还是 "快捷键" 录入模式。
    /// 状态仅由 `macro` 是否为空推导，避免多出一个独立 flag。
    private enum KeyBindingMode {
        case shortcut
        case macro
    }

    private var selectedKeyBindingModeBinding: Binding<KeyBindingMode> {
        Binding(
            get: { currentSelectedKey.usesMacro ? .macro : .shortcut },
            set: { newValue in
                switch newValue {
                case .shortcut:
                    updateSelectedKey { key in
                        key.macro = []
                    }
                case .macro:
                    updateSelectedKey { key in
                        guard key.macro.isEmpty else { return }
                        // Mode 0「No」键的 shortcut 故意为空，实际绑定是固件宏 ↓↓⏎；若仍用「空 shortcut → Enter 种子」，
                        // 从「单键」切回「宏」时会被误植成只按 Enter，覆盖用户刚配好的三键宏。
                        if selectedMode == .mode0, key.role == .reject {
                            key.macro = AhaKeyModeDraft.claudeNoMacroSteps.map { step in
                                MacroStep(action: step.action, param: step.param)
                            }
                            return
                        }
                        // 其它键：用当前 shortcut 的主键作种子（没配就用 Enter），避免空白宏列表。
                        let seed: UInt8 = key.shortcut.keyCode == 0 ? HIDUsage.enter : key.shortcut.keyCode
                        key.macro = [
                            MacroStep(action: .downKey, param: seed),
                            MacroStep(action: .upKey, param: seed),
                        ]
                    }
                }
            }
        )
    }

    private func updateSelectedKey(_ transform: (inout AhaKeyKeyDraft) -> Void) {
        guard !componentBusy, let role = selectedPart.keyRole else { return }
        updateCurrentMode { mode in
            var key = mode.key(for: role)
            transform(&key)
            mode.updateKey(key)
        }
    }

    private func updateCurrentMode(_ transform: (inout AhaKeyModeDraft) -> Void) {
        updateMode(selectedMode, transform)
    }

    private func updateMode(_ modeSlot: AhaKeyModeSlot, _ transform: (inout AhaKeyModeDraft) -> Void) {
        var next = studioDraft
        var mode = next.draft(for: modeSlot)
        transform(&mode)
        next.updateMode(mode)
        studioDraft = next
    }

    private func partIsDirty(_ part: AhaKeyStudioPart) -> Bool {
        let current = studioDraft.draft(for: selectedMode)
        let baseline = lastSyncedDraft.draft(for: selectedMode)
        switch part {
        case .key1, .key2, .key3, .key4:
            guard let role = part.keyRole else { return false }
            return current.key(for: role) != baseline.key(for: role)
        case .oledDisplay:
            if !usesLegacyEditor {
                return deviceThemeModel.hasDraft || lcdInspectorModel.hasSettingsDraft || resourceInspectorModel.screenDirtyEntries.contains { $0 / 4 == UInt8(selectedMode.rawValue) || $0 >= 16 }
            }
            return deviceThemeModel.hasDraft || current.oled != baseline.oled || current.oled.needsDeviceUpload
        case .lightBar:
            if !usesLegacyEditor {
                return lightPresentationModel.hasSettingsDraft || lightInspectorModel.values.isDirty(mode: UInt8(selectedMode.rawValue))
            }
            return current.lightBar != baseline.lightBar
        case .toggleSwitch:
            return deviceInspectorModel.leverDirty
        case .modeButton:
            return deviceInspectorModel.standbyDirty
        }
    }

    private func dirtyPartsForCurrentMode() -> Set<AhaKeyStudioPart> {
        Set(AhaKeyStudioPart.allCases.filter(partIsDirty(_:)))
    }

    private func selectOLEDGIF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.gif, .png, .jpeg, .tiff]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                _ = try OLEDFrameEncoder.adaptedFrameCount(at: url)
                try OLEDFrameEncoder.validateDecodableFrames(at: url)
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? NSLocalizedString("图片文件不符合上传限制。", comment: "")
                syncStatusMessage = msg
                updateCurrentMode { mode in
                    mode.oled.statusLine = msg
                }
                return
            }
            let frameCount = min(OLEDFrameEncoder.frameCount(at: url), AhaKeyCommand.oledMaxFramesPerMode)
            updateCurrentMode { mode in
                mode.oled.localAssetPath = url.path
                mode.oled.statusLine = "已选 \(max(frameCount, 1)) 帧图片预览；写入时将上传到 \(selectedMode.title) 固定分区。"
                mode.oled.needsDeviceUpload = true
            }
            syncStatusMessage = "已更新 \(selectedMode.title) 的 LCD 预览；写入设备请使用底部通用按钮。"
        }
    }

    private func installStartAgentFromTopBar() {
        if agentManager.bluetoothConnectionOwner != .agentDaemon {
            agentManager.setBluetoothConnectionOwner(.agentDaemon, bleManager: bleManager)
        }
        if !agentManager.isInstalled || !agentManager.hooksInstalled {
            agentManager.install()
        } else {
            agentManager.start()
        }
    }

    private func enterEditingConfiguration() -> Bool {
        guard inspectorSession.beginEditing(deviceID: bleManager.bleDeviceUUID, isConnected: bleManager.isConnected) else { return false }
        if usesLegacyEditor {
            legacyComponentEditing = true
            if inspectorSession.editingDeviceID == nil { readLegacyEditorIdentity() }
        }
        if usesInlineHardwareEditor {
            clearInlineKeyEditing()
            switch selectedPart {
            case .oledDisplay:
                resourceInspectorModel.select(mode: selectedMode)
                resourceInspectorModel.read(ble: bleManager, session: inspectorSession, onLegacy: {
                    guard isEditingInspector, selectedPart == .oledDisplay else { return }
                    legacyComponentEditing = true
                }) { succeeded in
                    guard succeeded, isEditingInspector, selectedPart == .oledDisplay, !usesLegacyEditor else { return }
                    deviceThemeModel.read(deviceID: resourceInspectorModel.deviceID,
                        using: .production(ble: bleManager, session: inspectorSession)) {
                        if isEditingInspector, selectedPart == .oledDisplay {
                            lcdInspectorModel.read(using: .production(ble: bleManager))
                        }
                    }
                }
            case .toggleSwitch, .modeButton:
                deviceInspectorModel.read(lever: selectedPart == .toggleSwitch, ble: bleManager, session: inspectorSession)
            default: break
            }
            return true
        }
        if usesInlineLightEditor {
            clearInlineKeyEditing()
            return true
        }
        if let role = selectedPart.keyRole,
           !usesLegacyEditor {
            let target = StudioInlineKeyTarget(mode: UInt8(selectedMode.rawValue), index: UInt8(role.rawValue))
            inlineKeyTarget = target
            readInlineKey(target)
            return true
        }
        clearInlineKeyEditing()
        isTransitioningToKeyboardControl = false
        syncStatusMessage = NSLocalizedString("草稿保存在本地，写入时临时连接键盘。", comment: "")
        return true
    }

    private func readLegacyEditorIdentity() {
        isReadingLegacyEditor = true
        isSyncing = true
        legacyComponentTask = Task { @MainActor in
            defer { isReadingLegacyEditor = false; isSyncing = false; legacyComponentTask = nil }
            do {
                try await inspectorSession.withConnection { _ in
                    let profile = try await bleManager.readFirmwareCapabilityProfile(forceStatusReadback: true)
                    guard profile.identity == .legacy else { throw StudioLegacyComponentPlan.Failure.unsupported }
                }
            } catch { syncStatusMessage = error.localizedDescription }
        }
    }

    private func writeToKeyboard() {
        if let setup = selectedVoiceCloudSetup {
            voiceCloudSetupNotice = setup
            return
        }
        voiceCloudSetupNotice = nil
        if canInitializeInlineK1 { confirmsK1Initialization = true; return }
        if inlineKeyTarget != nil { saveInlineKey(); return }
        do {
            guard let deviceID = inspectorSession.editingDeviceID else {
                throw StudioLegacyComponentPlan.Failure.unsupported
            }
            let plan = try StudioLegacyComponentPlan(mode: selectedMode, part: selectedPart, submitted: currentModeDraft, deviceID: deviceID)
            if plan.part.keyRole == .voice { try checkInlineVoiceReady(plan.submitted.key(for: .voice)) }
            legacyWritePlan = plan
        } catch let setup as VoiceHandoffHost.Failure {
            voiceCloudSetupNotice = setup
        } catch { writeOutcome = .init(succeeded: false, message: error.localizedDescription, wrote: false) }
    }

    private var selectedVoiceCloudSetup: VoiceHandoffHost.Failure? {
        guard selectedPart.keyRole == .voice else { return nil }
        return voiceCloudSetupRequired(for: currentSelectedKey)
    }

    private func voiceCloudSetupRequired(for key: AhaKeyKeyDraft) -> VoiceHandoffHost.Failure? {
        guard key.voicePreset == .ahaTypeCloud else { return nil }
        return VoiceHandoffHost.cloudSetupRequired(for: key.voicePreset, policy: key.voiceProcessingPolicy, isLoggedIn: cloudAccount.isLoggedIn,
            hasToken: ahaType.hasConfiguredCloudToken, requiresLogin: ahaType.requiresLogin, isEnabled: ahaType.isEnabled)
    }

    private func voiceCloudSetupToast(_ setup: VoiceHandoffHost.Failure) -> some View {
        let needsLogin = setup == .cloudNotConfigured
        let title = needsLogin ? "请登录 AhaType" : "请开启 AhaType"
        let detail = needsLogin ? "登录或注册后，再写入此语音设置。" : "在云端账号中开启云端整理，再写入此语音设置。"
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle.fill").foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(NSLocalizedString(title, comment: "")).font(.caption.weight(.semibold))
                    Text(NSLocalizedString(detail, comment: "")).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button { voiceCloudSetupNotice = nil } label: {
                    Image(systemName: "xmark").font(.caption)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭提示")
            }
            Button(NSLocalizedString(needsLogin ? "去登录" : "去设置", comment: "")) {
                voiceCloudSetupNotice = nil
                if needsLogin && cloudAccount.isLoggedIn { cloudAccount.prepareForRelogin() }
                opensCloudSettings = !needsLogin
                showsCloudAccount = true
            }
            .buttonStyle(.link)
            .padding(.leading, 21)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.24)))
    }

    private func completeEditingAfterSuccessfulWrite() {
        clearInlineKeyEditing()
        legacyComponentEditing = false
        commitModeNameEdit()
        withAnimation(.easeInOut(duration: 0.18)) {
            isEditingInspector = false
        }
        returnToKeyboardControl()
    }

    private func returnToKeyboardControl() {
        isTransitioningToKeyboardControl = true
        agentManager.setBluetoothConnectionOwner(.agentDaemon, bleManager: bleManager)
        syncStatusMessage = "正在恢复键盘控制，Agent 正在连接键盘…"
        monitorAgentReconnect()
    }

    // 返回键盘控制后每 2s 轮询一次 Agent BLE 状态（等待异步 socket 查询完成后再读值），
    // 最多等待 20s；超时后尝试重启 Agent。过渡期结束时清除 isTransitioningToKeyboardControl。
    private func monitorAgentReconnect() {
        Task { @MainActor in
            for i in 0..<10 {
                // 第一次等短些，让 Agent 有时间启动
                let waitMs: UInt64 = i == 0 ? 1_500_000_000 : 2_000_000_000
                try? await Task.sleep(nanoseconds: waitMs)
                agentManager.refresh()
                // 等待 refresh() 内部的异步 socket 查询写回主线程（最多 2.5s timeout）
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if agentManager.isAgentBLEConnected {
                    syncStatusMessage = "已返回键盘控制，Agent 将接管蓝牙。"
                    isTransitioningToKeyboardControl = false
                    return
                }
                // 约 10s 后 Agent 仍未连上，尝试重启
                if i == 2, !agentManager.isAgentBLEConnected {
                    agentManager.start()
                }
            }
            syncStatusMessage = "已返回键盘控制，Agent 将接管蓝牙。"
            isTransitioningToKeyboardControl = false
        }
    }

    private func applyCursorRejectMacroSelfHealIfNeeded() {
        var next = studioDraft
        var m1 = next.draft(for: .mode1)
        var reject = m1.key(for: .reject)
        let defaultR = AhaKeyModeDraft.default(for: .mode1).key(for: .reject)
        guard !reject.macro.isEmpty, reject.shortcut == defaultR.shortcut else { return }
        reject.macro = []
        m1.updateKey(reject)
        next.updateMode(m1)
        studioDraft = next
    }

    private func writeLegacyComponent(_ plan: StudioLegacyComponentPlan) {
        guard !isSyncing, !inspectorSession.isBusy else { return }
        let submittedVoice: StudioVoiceConfiguration?
        do {
            submittedVoice = plan.part.keyRole == .voice
                ? try voiceConfiguration.committingLegacyAcknowledgement(key: plan.submitted.key(for: .voice), mode: plan.mode) : nil
        } catch {
            writeOutcome = .init(succeeded: false, message: error.localizedDescription, wrote: false)
            return
        }
        isSyncing = true
        let receiptID = "legacy:\(plan.deviceID ?? ""):\(plan.mode.rawValue):\(plan.part.rawValue)"
        var attempted = false
        legacyComponentTask = Task { @MainActor in
            defer { isSyncing = false; legacyComponentTask = nil }
            do {
                let confirmedOLED = try await StudioLegacyComponentWriter.run(plan: plan, userConfirmed: true,
                    session: inspectorSession,
                    verifyLegacy: { try await bleManager.readFirmwareCapabilityProfile(forceStatusReadback: true).identity == .legacy },
                    checkHost: {
                        try plan.validateTransport(maximum: bleManager.legacyCommandWriteLimit())
                        if plan.part.keyRole == .voice {
                            try checkInlineVoiceReady(plan.submitted.key(for: .voice))
                            if let applied = submittedVoice,
                               VoiceRelayService.buildRoutes(from: applied.routeDraft).contains(where: { $0.mode == plan.mode && $0.action.isFunctionRelay }) {
                                guard voiceRelay.inputMonitoringGranted, voiceRelay.accessibilityGranted, voiceRelay.isListening else {
                                    throw ConfirmedVoiceHandoff.Failure.hostNotReady
                                }
                            }
                            guard !voiceRelay.hasActiveFunctionRelayHold else { throw ConfirmedVoiceHandoff.Failure.hostNotReady }
                        }
                    }, verifyLighting: {
                        try await bleManager.verifyConfigurableLightingSupport(brightness: UInt8(plan.submitted.lightBar.brightness))
                    }, upload: {
                        try await uploadLegacyOLED(mode: plan.mode, draft: plan.submitted)
                    }, write: { data in
                        try await bleManager.writeCommandsConfirmingResponses([(data, "Write selected component")])
                    }, writeStarted: {
                        attempted = true
                        if !inlineKeyUnconfirmed.contains(receiptID) { inlineKeyUnconfirmed.insert(receiptID) }
                    })
                if let applied = submittedVoice {
                    try StudioVoiceConfigurationStore.save(applied)
                    voiceConfiguration = applied; voiceRelay.updateRoutes(from: applied.routeDraft)
                    guard voiceRelay.hasPreparedRoutes(for: applied.routeDraft) else { throw ConfirmedVoiceHandoff.Failure.hostNotReady }
                }
                lastSyncedDraft = plan.persistExistingBaseline(lastSyncedDraft, confirmedOLED: confirmedOLED)
                inlineKeyUnconfirmed.remove(receiptID)
                lastSyncDate = Date()
                syncStatusMessage = NSLocalizedString("所选组件已收到键盘确认；其他草稿保留，断电保持尚未验证。", comment: "")
                writeOutcome = .init(succeeded: true, message: syncStatusMessage, wrote: attempted)
            } catch {
                syncStatusMessage = Self.deviceWriteFailureMessage(for: error)
                writeOutcome = .init(succeeded: false, message: syncStatusMessage, wrote: attempted)
            }
        }
    }

    // OLED uploads require an explicit save action; connection/readback must not write resources.
    /// 断连属于「部分写入」：之前已 ACK 的命令可能已生效，但最后的 0x04 保存未确认，需要重连后整体重写。
    static func deviceWriteFailureMessage(for error: Error) -> String {
        if case OLEDUploadError.disconnected = error {
            return "写入中断：键盘在写入过程中断开，配置可能只写入了一部分，且未确认保存。请重新连接后再次点击「写入键盘」完整重写。"
        }
        return "写入键盘失败：\(error.localizedDescription)"
    }

    private func uploadLegacyOLED(mode: AhaKeyModeSlot, draft: AhaKeyModeDraft) async throws -> AhaKeyOLEDDraft {
        let generation = bleManager.configurationSnapshot.generation
        let deviceID = bleManager.bleDeviceUUID
        let ownershipRevision = agentManager.bluetoothOwnershipRevision
        guard let assetPath = draft.oled.localAssetPath else { throw StudioLegacyComponentPlan.Failure.missingArtwork }
        let assetURL = URL(fileURLWithPath: assetPath)
        let preparation = Task.detached(priority: .userInitiated) { try OLEDFrameEncoder.adaptedFrames(at: assetURL) }
        let prepared = try await withTaskCancellationHandler(operation: { try await preparation.value }, onCancel: { preparation.cancel() })
        try Task.checkCancellation()
        guard bleManager.isConnected, bleManager.configurationSnapshot.generation == generation,
              bleManager.bleDeviceUUID == deviceID,
              agentManager.bluetoothOwnershipRevision == ownershipRevision else { throw StudioInspectorSession.Failure.sessionChanged }
        let frames = prepared.frames

        updateMode(mode) { modeDraft in
            modeDraft.oled.statusLine = "\(AhaKeyOLEDDraft.uploadInProgressStatusPrefix)\(mode.title)…"
            modeDraft.oled.needsDeviceUpload = true
        }
        syncStatusMessage = "正在上传 \(mode.title) 的 LCD 动图…"

        let startIndex: Int
        do {
            startIndex = try await resolveOLEDUploadStartIndex(for: mode, frameCount: frames.count)
            try await bleManager.uploadOLEDFrames(
                frames,
                fps: draft.oled.framesPerSecond,
                mode: UInt8(mode.rawValue),
                startIndex: UInt16(startIndex)
            )
        } catch {
            // 不能停在「正在上传…」：给出失败原因与恢复步骤，needsDeviceUpload 保持 true 以便下次重传（AHK-061/082）。
            updateMode(mode) { modeDraft in
                modeDraft.oled.statusLine = "\(mode.title) 动图上传失败：\(error.localizedDescription)。键盘上的动图可能是旧图或新旧帧混杂；请确认键盘已连接后点击「写入键盘」重新上传。"
            }
            throw error
        }

        var confirmed = draft.oled
        confirmed.needsDeviceUpload = false
        confirmed.statusLine = "已上传 \(frames.count) 帧到设备，槽位起点 \(startIndex)；切换模式时会先显示描述，再回到当前模式动图。"
        updateMode(mode) { modeDraft in
            modeDraft.oled = StudioLegacyComponentPlan.reconcilingOLED(current: modeDraft.oled,
                submitted: draft.oled, confirmed: confirmed)
        }
        return confirmed
    }

    private func resolveOLEDUploadStartIndex(for targetMode: AhaKeyModeSlot, frameCount: Int) async throws -> Int {
        guard frameCount <= AhaKeyCommand.oledMaxFramesPerMode else {
            throw OLEDUploadError.tooManyFrames(max: AhaKeyCommand.oledMaxFramesPerMode)
        }

        _ = try? await bleManager.readPictureState(mode: UInt8(targetMode.rawValue))
        return Int(AhaKeyCommand.oledStartIndex(forMode: UInt8(targetMode.rawValue)))
    }

    private func canPlacePictureRange(
        start: Int,
        count: Int,
        occupiedRegions: [(start: Int, end: Int)],
        maxCapacity: Int
    ) -> Bool {
        let end = start + count
        guard start >= 0, end <= maxCapacity else { return false }
        return occupiedRegions.allSatisfy { region in
            end <= region.start || start >= region.end
        }
    }

    private func findFreePictureSpace(
        occupiedRegions: [(start: Int, end: Int)],
        neededCount: Int,
        maxCapacity: Int
    ) -> Int? {
        guard !occupiedRegions.isEmpty else { return 0 }

        if occupiedRegions[0].start >= neededCount {
            return 0
        }

        for index in 0 ..< (occupiedRegions.count - 1) {
            let gapStart = occupiedRegions[index].end
            let gapEnd = occupiedRegions[index + 1].start
            if gapEnd - gapStart >= neededCount {
                return gapStart
            }
        }

        let lastEnd = occupiedRegions.last?.end ?? 0
        if lastEnd + neededCount <= maxCapacity {
            return lastEnd
        }

        return nil
    }

    private func lightEffectBinding(for state: IDEState) -> Binding<LightEffectStyle> {
        Binding(
            get: { currentModeDraft.lightBar.effect(for: state) },
            set: { newEffect in
                var draft = studioDraft
                var mode = draft.draft(for: selectedMode)
                if let idx = mode.lightBar.stateMappings.firstIndex(where: { $0.state == state }) {
                    mode.lightBar.stateMappings[idx].effect = newEffect
                }
                draft.updateMode(mode)
                studioDraft = draft
                AhaKeyStudioStore.save(studioDraft)
                lightBarPreview = state
            }
        )
    }

    private var brightnessBinding: Binding<Double> {
        Binding(
            get: { Double(currentModeDraft.lightBar.brightness) },
            set: { newValue in
                var draft = studioDraft
                for slot in AhaKeyModeSlot.allCases {
                    var mode = draft.draft(for: slot)
                    mode.lightBar.brightness = Int(newValue)
                    draft.updateMode(mode)
                }
                studioDraft = draft
                AhaKeyStudioStore.save(studioDraft)
            }
        )
    }

    private func previewLightEffect(_ effect: LightEffectStyle) {
        guard !isSyncing, !inspectorSession.isBusy, let deviceID = inspectorSession.editingDeviceID else { return }
        isSyncing = true
        Task { @MainActor in
            defer { isSyncing = false }
            do {
                try await inspectorSession.withConnection(expectedDeviceID: deviceID) { context in
                    let profile = try await bleManager.readFirmwareCapabilityProfile(forceStatusReadback: true)
                    guard profile.identity == .legacy else { throw StudioLegacyComponentPlan.Failure.unsupported }
                    try inspectorSession.validate(context)
                    try await bleManager.writeCommandsConfirmingResponses([
                        (AhaKeyCommand.previewLightEffect(effect.firmwareIndex), "Preview selected effect")])
                    try inspectorSession.validate(context)
                }
                syncStatusMessage = NSLocalizedString("已发送灯效预览；未保存灯效或亮度。", comment: "")
            } catch { syncStatusMessage = error.localizedDescription }
        }
    }

    private func infoPill(title: String, subtitle: String, accent: Color, width: CGFloat = 86) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Circle()
                    .fill(accent)
                    .frame(width: 8, height: 8)
                Text(NSLocalizedString(subtitle, comment: ""))
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(width: width, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }

    private func manualCallout(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(detail)
                .font(.callout)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private func openNativeSpeechPrivacySettings() {
        openNativeSpeechPrivacySettingsURL()
    }

    private var nativeSpeechPermissionsReady: Bool {
        nativeSpeech.microphoneGranted &&
            nativeSpeech.speechRecognitionGranted &&
            nativeSpeech.siriEnabled &&
            nativeSpeech.dictationEnabled
    }

    private var startupPermissionsReady: Bool {
        bleManager.bluetoothPermissionGranted &&
            bleManager.bluetoothPoweredOn &&
            voiceRelay.inputMonitoringGranted &&
            voiceRelay.accessibilityGranted &&
            nativeSpeech.microphoneGranted &&
            nativeSpeech.speechRecognitionGranted &&
            nativeSpeech.siriEnabled &&
            nativeSpeech.dictationEnabled
    }

    private var hasMissingPermissions: Bool {
        !bleManager.bluetoothPermissionGranted || !voiceRelay.inputMonitoringGranted ||
        !voiceRelay.accessibilityGranted || !nativeSpeech.microphoneGranted ||
        !nativeSpeech.speechRecognitionGranted || !nativeSpeech.siriEnabled || !nativeSpeech.dictationEnabled
    }

    private func scheduleStartupPermissionOnboarding() {
        voiceRelay.showsPermissionOnboarding = false
        PermissionPanelRefresh.refresh(ble: bleManager, voice: voiceRelay, speech: nativeSpeech)
    }

    private func refreshStartupPermissionOnboarding() {
        voiceRelay.showsPermissionOnboarding = false
    }
}

private struct VoicePermissionOnboardingSheet: View {
    @ObservedObject var bleManager: AhaKeyBLEManager
    @ObservedObject var voiceRelay: VoiceRelayService
    @ObservedObject var nativeSpeech: NativeSpeechTranscriptionService
    @Environment(\.dismiss) private var dismiss

    @State private var fixInProgress = false
    @State private var fixAlertTitle = ""
    @State private var fixAlertMessage = ""
    @State private var fixAlertIsSuccess = false
    @State private var showFixAlert = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(NSLocalizedString("新手权限引导", comment: ""))
                .font(.system(size: 24, weight: .semibold))

            Text("AhaKey Studio 首次使用需要完成几项系统授权：连接键盘需要蓝牙，后台接管语音键需要输入监控与辅助功能，macOS 原生语音需要麦克风、语音转写、Siri 与听写。")
                .font(.callout)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                permissionRow(title: "蓝牙", granted: bleManager.bluetoothPermissionGranted && bleManager.bluetoothPoweredOn, detail: bleManager.bluetoothPermissionGranted ? "打开系统蓝牙，用于发现、连接和同步 AhaKey 键盘。" : "在「隐私与安全性 > 蓝牙」中允许 AhaKey Studio 使用蓝牙。")
                permissionRow(title: NSLocalizedString("麦克风", comment: ""), granted: nativeSpeech.microphoneGranted, detail: NSLocalizedString("允许 AhaKey Studio 使用苹果原生语音采集。", comment: ""))
                permissionRow(title: NSLocalizedString("语音转写", comment: ""), granted: nativeSpeech.speechRecognitionGranted, detail: NSLocalizedString("允许 AhaKey Studio 使用苹果原生语音识别。", comment: ""))
                permissionRow(title: "Siri", granted: nativeSpeech.siriEnabled, detail: NSLocalizedString("在「系统设置 > Siri 与聚焦」里开启 Siri，供 macOS 原生语音能力使用。", comment: ""))
                permissionRow(title: NSLocalizedString("听写", comment: ""), granted: nativeSpeech.dictationEnabled, detail: NSLocalizedString("在「系统设置 > 键盘 > 听写」里开启听写，保证系统语音组件完整可用。", comment: ""))
                permissionRow(title: NSLocalizedString("辅助功能", comment: ""), granted: voiceRelay.accessibilityGranted, detail: NSLocalizedString("允许 AhaKey Studio 把语音键转换成苹果原生转写或 Fn/Globe。", comment: ""))
                permissionRow(title: NSLocalizedString("输入监控", comment: ""), granted: voiceRelay.inputMonitoringGranted, detail: NSLocalizedString("允许 AhaKey Studio 在后台监听实体语音键；设置完成后通常需要退出并重新打开。", comment: ""))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(NSLocalizedString("授权步骤", comment: ""))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("1. 点「现在申请权限」，按系统弹窗允许蓝牙、麦克风和语音转写。")
                Text(NSLocalizedString("2. 自动打开系统设置后，依次开启 Siri、听写、辅助功能。", comment: ""))
                Text(NSLocalizedString("3. 最后开启输入监控；系统提示重启时退出并重新打开。", comment: ""))
                Text(NSLocalizedString("4. 回到这里点「我已完成，重新检查」继续体验输入。", comment: ""))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text(NSLocalizedString("若系统里已勾选允许，本应用仍显示未开启：请完全退出 AhaKey Studio 并再启动一次。输入监控、辅助功能等常按进程生效，只点「重新检查」或从后台切回，有时读到的仍是旧状态，重启后即可与系统设置一致。", comment: ""))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(NSLocalizedString("外发 / DMG / Xcode：默认正式包在系统「隐私与安全性」里显示为「AhaKey Studio」；用 Xcode 以 Debug 运行本工程时显示为「AhaKey Studio（调试）」，请按名称分别授权。路径或签名不同也会被系统当成另一款 App。", comment: ""))
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text("蓝牙 \(bleManager.bluetoothPermissionGranted ? (bleManager.bluetoothPoweredOn ? "已开启" : "已授权但蓝牙关闭") : "未授权")")
                Text(voiceRelay.lastPermissionCheckSummary)
                Text(nativeSpeech.lastPermissionCheckSummary)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button(NSLocalizedString("现在申请权限", comment: "")) {
                    requestPermissionsThenOpenPrivacySettingsIfNeeded(
                        bleManager: bleManager,
                        voiceRelay: voiceRelay,
                        nativeSpeech: nativeSpeech
                    )
                }
                .buttonStyle(.borderedProminent)

                Button(NSLocalizedString("我已完成，重新检查", comment: "")) {
                    bleManager.refreshBluetoothAuthorization()
                    voiceRelay.refreshPermissions(deferredTCCRequery: true)
                    nativeSpeech.refreshPermissions(deferredTCCRequery: true)
                }
                .buttonStyle(.bordered)

                RestartToApplyPermissionsButton(title: NSLocalizedString("退出并重新打开", comment: ""))

                if !allPermissionsReady {
                    Button(NSLocalizedString("打开系统设置", comment: "")) {
                        openCombinedVoicePrivacySettingsURL()
                    }
                    .buttonStyle(.bordered)
                }

                if DebugSigningFixer.isAvailable {
                    Button(fixInProgress ? NSLocalizedString("重置中…", comment: "") : NSLocalizedString("⚙️ 重置开发环境签名（通常不需要）", comment: "")) {
                        runDebugSigningFix()
                    }
                    .buttonStyle(.bordered)
                    .tint(.purple)
                    .disabled(fixInProgress)
                    .help(NSLocalizedString("仅在异常情况下使用：证书过期 / 换 Mac / Team ID 变化 / 钥匙串损坏导致权限失效时，点一下会重新签名 app 并重置 TCC 授权。正式发行版（无源码目录）看不到此按钮。", comment: ""))
                }

                Spacer()

                Button(NSLocalizedString("稍后再说", comment: "")) {
                    voiceRelay.dismissPermissionOnboarding()
                    dismiss()
                }
                .buttonStyle(.borderless)
            }

            if allPermissionsReady {
                Text(NSLocalizedString("新手权限已经齐了。关闭这个弹窗后，AhaKey Studio 可以连接键盘、后台监听语音键，macOS 原生语音也可以正常使用。", comment: ""))
                    .font(.caption)
                    .foregroundStyle(.green)
            } else {
                Text(NSLocalizedString("仍有权限未开启。请按上方状态逐项处理，全部变为绿色后再关闭弹窗。", comment: ""))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(24)
        .frame(width: 560)
        .onChange(of: voiceRelay.inputMonitoringGranted) { _ in
            closeIfReady()
        }
        .onChange(of: voiceRelay.accessibilityGranted) { _ in
            closeIfReady()
        }
        .onChange(of: bleManager.bluetoothPermissionGranted) { _ in
            closeIfReady()
        }
        .onChange(of: bleManager.bluetoothPoweredOn) { _ in
            closeIfReady()
        }
        .alert(fixAlertTitle, isPresented: $showFixAlert) {
            if fixAlertIsSuccess {
                Button(NSLocalizedString("立即退出 App", comment: "")) { NSApp.terminate(nil) }
                Button(NSLocalizedString("稍后再退", comment: ""), role: .cancel) {}
            } else {
                Button(NSLocalizedString("好", comment: ""), role: .cancel) {}
            }
        } message: {
            Text(fixAlertMessage)
        }
    }

    private func runDebugSigningFix() {
        fixInProgress = true
        DebugSigningFixer.run { result in
            fixInProgress = false
            fixAlertIsSuccess = result.success
            fixAlertTitle = result.success ? NSLocalizedString("修复完成", comment: "") : NSLocalizedString("修复失败", comment: "")
            fixAlertMessage = result.output
            showFixAlert = true
        }
    }

    private func closeIfReady() {
        guard allPermissionsReady else { return }
        voiceRelay.dismissPermissionOnboarding()
        dismiss()
    }

    private var allPermissionsReady: Bool {
        bleManager.bluetoothPermissionGranted &&
            bleManager.bluetoothPoweredOn &&
            voiceRelay.inputMonitoringGranted &&
            voiceRelay.accessibilityGranted &&
            nativeSpeech.microphoneGranted &&
            nativeSpeech.speechRecognitionGranted &&
            nativeSpeech.siriEnabled &&
            nativeSpeech.dictationEnabled
    }

    private func permissionRow(title: String, granted: Bool, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(granted ? Color.green : Color.orange)
                .frame(width: 10, height: 10)
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.headline)
                    Text(granted ? NSLocalizedString("已开启", comment: "") : NSLocalizedString("未开启", comment: ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }
}

private struct VoicePresetPicker: View {
    let selectedPreset: VoicePreset
    let onSelect: (VoicePreset) -> Void

    private let visiblePresets = VoicePreset.visibleCases
    var body: some View {
        // All three choices must stay mounted while the surrounding editor
        // scrolls or changes height (e.g. Fn/Globe -> ordinary shortcut).
        // LazyVGrid can leave recycled first-row cards blank on macOS.
        Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 10) {
            ForEach(0..<((visiblePresets.count + 1) / 2), id: \.self) { row in
                GridRow(alignment: .top) {
                    card(visiblePresets[row * 2])
                    if row * 2 + 1 < visiblePresets.count {
                        card(visiblePresets[row * 2 + 1])
                    } else {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    }
                }
            }
        }
    }

    private func card(_ preset: VoicePreset) -> some View {
        Button {
            if preset.availableInV1 {
                onSelect(preset)
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(preset.title)
                        .font(.callout.weight(.semibold))
                    Spacer()
                    if !preset.availableInV1 {
                        Text(NSLocalizedString("开发中", comment: ""))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(preset.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(cardFill(for: preset))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(cardStroke(for: preset), lineWidth: preset == selectedPreset ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!preset.availableInV1)
    }

    private func cardFill(for preset: VoicePreset) -> Color {
        if preset == selectedPreset {
            return Color.accentColor.opacity(0.16)
        }
        if !preset.availableInV1 {
            return Color(nsColor: .controlBackgroundColor).opacity(0.65)
        }
        return Color(nsColor: .controlBackgroundColor)
    }

    private func cardStroke(for preset: VoicePreset) -> Color {
        if preset == selectedPreset {
            return .accentColor
        }
        return Color.black.opacity(0.08)
    }
}

struct ShortcutBindingEditor: View {
    @Binding var shortcut: ShortcutBinding
    @State private var isRecordingPrimaryKey = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(NSLocalizedString("修饰键", comment: ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(ShortcutModifier.allCases) { modifier in
                        Toggle(isOn: modifierBinding(modifier)) {
                            Text(modifier.symbol)
                                .font(.system(.headline, design: .rounded))
                        }
                        .toggleStyle(.button)
                        .help(modifier.title)
                    }
                    if !shortcut.modifiers.isEmpty {
                        Button(NSLocalizedString("清除修饰键", comment: "")) {
                            var next = shortcut
                            next.modifiers = []
                            shortcut = next
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(NSLocalizedString("主键", comment: ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                PrimaryKeyInputField(
                    shortcut: $shortcut,
                    isRecording: $isRecordingPrimaryKey
                )
            }

            if !shortcut.modifiers.isEmpty {
                Text("当前为组合键（\(shortcut.displayLabel)）。若你只想发单键 Enter，勿打开 ⌘/⌃ 等，或点「清除修饰键」后再选 Enter。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: isEnabled) { enabled in
            if !enabled { isRecordingPrimaryKey = false }
        }
    }

    private func modifierBinding(_ modifier: ShortcutModifier) -> Binding<Bool> {
        Binding(
            get: { shortcut.modifiers.contains(modifier) },
            set: { on in
                var next = shortcut
                next.setModifier(modifier, enabled: on)
                shortcut = next
            }
        )
    }

}

private struct PrimaryKeyInputField: View {
    @Binding var shortcut: ShortcutBinding
    @Binding var isRecording: Bool

    private var displayText: String {
        shortcut.keyCode == 0 ? NSLocalizedString("直接按下键盘快捷键即可", comment: "") : HIDUsage.name(for: shortcut.keyCode)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(isRecording ? Color.accentColor : Color.black.opacity(0.12), lineWidth: isRecording ? 1.5 : 1)
                )

            KeyCaptureOverlay(
                shortcut: $shortcut,
                isRecording: $isRecording,
                onActivate: {
                    isRecording = true
                }
            )
            .padding(.trailing, 38)

            HStack(spacing: 8) {
                Image(systemName: isRecording ? "keyboard.badge.ellipsis" : "keyboard")
                    .foregroundStyle(isRecording ? Color.accentColor : Color.secondary)
                Text(displayText)
                    .font(.callout)
                    .foregroundStyle(shortcut.keyCode == 0 && !isRecording ? Color.secondary : Color.primary)
                    .lineLimit(1)
                Spacer()

                Menu {
                    Button(NSLocalizedString("直接按下键盘快捷键即可", comment: "")) {
                        shortcut = ShortcutBinding()
                        isRecording = false
                    }
                    Divider()
                    ForEach(HIDUsage.allOptions, id: \.code) { option in
                        Button(option.name) {
                            var next = shortcut
                            next.keyCode = option.code
                            shortcut = next
                            isRecording = false
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(NSLocalizedString("展开下拉列表", comment: ""))
            }
            .padding(.horizontal, 10)
        }
        .frame(height: 36)
        .contentShape(Rectangle())
        .help(NSLocalizedString("直接按键设置主键，点击箭头展开下拉列表。", comment: ""))
    }
}

private struct CanvasKeyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1.0)
            .animation(.spring(response: 0.12, dampingFraction: 0.65), value: configuration.isPressed)
    }
}

private enum StudioCanvasScreen {
    case image(NSImage)
    case bundled(String)
    case status(String)
}

private struct AhaKeyKeyboardCanvasView: View {
    let modeDraft: AhaKeyModeDraft
    let selectedPart: AhaKeyStudioPart
    let lightBarPreview: IDEState
    let switchTitle: String
    let dirtyParts: Set<AhaKeyStudioPart>
    let onSelect: (AhaKeyStudioPart) -> Void
    let onModeSwitch: () -> Void
    var multitaskSnapshot: WS3TaskLightAnimation? = nil
    var multitaskMockStartedAt: TimeInterval? = nil
    var liveLightMode: Int? = nil
    var liveIDEStateValue: Int? = nil
    var switchState: Int = 1   // 0=auto, 1=manual; firmware uses for color/effect overrides
    /// 0x83 查询出的当前 mode flash 帧数：nil=尚未查询/未连接；0=用户没上传；>0=已上传 N 帧
    var keyboardPictureFrameCount: Int? = nil
    var managedScreen: StudioCanvasScreen? = nil
    var previewState: StudioKeyboardPreviewState? = nil
    var previewBattery: Int? = nil
    var onPowerLongPress: (() -> Void)? = nil

    @State private var modeSwitchPressed = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let baseWidth: CGFloat = 109
    private let baseHeight: CGFloat = 54

    var body: some View {
        GeometryReader { proxy in
            let drawingWidth = min(proxy.size.width, proxy.size.height * (baseWidth / baseHeight))
            let drawingHeight = drawingWidth * (baseHeight / baseWidth)

            ZStack {
                keyboardFrame(width: drawingWidth, height: drawingHeight)
            }
            .frame(width: drawingWidth, height: drawingHeight)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
    }

    @ViewBuilder
    private func keyboardFrame(width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.95), Color(red: 0.92, green: 0.95, blue: 0.98)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.black.opacity(0.1), lineWidth: 1.2)
                )
                .shadow(color: .black.opacity(0.08), radius: 18, y: 14)

            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.black.opacity(0.06), lineWidth: 1)
                .padding(12)

            VStack {
                Spacer()
            }

            // 螺丝挪到真正的"边角内侧" + 缩小直径 4.8 → 3.6：
            // 旧位置 (8,8)/(8,46) 会被按键灰底矩形和灯条/Key1 边线擦边或交叠。
            // 新位置每颗距离灯条/按键灰底/Key 边都留出 ≥ 3 个基线单位。
            ForEach(Array([CGPoint(x: 5.5, y: 5.5), CGPoint(x: 103.5, y: 5.5), CGPoint(x: 5.5, y: 48.5), CGPoint(x: 103.5, y: 48.5)].enumerated()), id: \.offset) { _, point in
                Circle()
                    .stroke(Color.black.opacity(0.14), lineWidth: 1.2)
                    .background(Circle().fill(Color.white.opacity(0.4)))
                    .frame(width: scaled(3.6, in: width), height: scaled(3.6, in: width))
                    .position(position(point.x, point.y, width: width, height: height))
            }

            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.black.opacity(0.12), lineWidth: 1)
                .frame(width: scaled(4.2, in: width), height: scaled(12, in: width))
                .position(position(3.8, 28, width: width, height: height))

            // 按键灰底：略收一点尺寸，使它显著低于灯条选中态阴影的影响范围（≥ 5 个基线单位）
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.035))
                .frame(width: scaled(67, in: width), height: scaled(21, in: width))
                .position(position(43.8, 38.5, width: width, height: height))

            ledBarButton(width: width, height: height)
            oledButton(width: width, height: height)
            keyButton(for: .voice, width: width, height: height)
            keyButton(for: .approve, width: width, height: height)
            keyButton(for: .reject, width: width, height: height)
            keyButton(for: .submit, width: width, height: height)
            modeSwitchKey(width: width, height: height)
            switchButton(width: width, height: height)
        }
    }

    // 固件 ws2812_mode_e (psk_ws2812.h) → Swift 灯效样式
    private func lightModeToEffect(_ mode: Int) -> LightEffectStyle {
        switch mode {
        case 1: return .singleMove
        case 2: return .rainbowMove
        case 3: return .rainbowWave
        case 4: return .rainbowWaveSlow
        case 5: return .breathing
        case 6: return .middleLight
        default: return .off
        }
    }

    private static let firmwareRed = Color(red: 240 / 255, green: 32 / 255, blue: 41 / 255)
    private static let firmwareBlue = Color(red: 32 / 255, green: 80 / 255, blue: 255 / 255)

    private func firmwareLEDState(ideState: IDEState?, modeData: Int, switchState: Int) -> (LightEffectStyle, Color) {
        guard let s = ideState else {
            return (.off, Self.firmwareRed)
        }
        let effect = modeDraft.lightBar.effect(for: s)
        let color: Color = s == .preToolUse && switchState != 0 ? Self.firmwareBlue : Self.firmwareRed
        return (effect, color)
    }

    private func ledBarButton(width: CGFloat, height: CGFloat) -> some View {
        let part = AhaKeyStudioPart.lightBar
        // 略向上、宽度往里收：让选中态阴影（radius 10pt）跟键盘内描边、按键灰底、LCD 都有 ≥ 5 个基线单位的余量
        let rect = frame(13.0, 4.5, 53.5, 8.6, width: width, height: height)
        let modeData = modeDraft.mode.rawValue
        let effect: LightEffectStyle
        let baseColor: Color
        if let live = liveLightMode {
            // BLE 连接且 mode tab 与物理 workMode 一致：直接信任固件回报的 ws2812_mode + claude_state
            effect = lightModeToEffect(live)
            let liveIDE: IDEState? = liveIDEStateValue.flatMap { IDEState(rawValue: UInt8($0)) }
            // 颜色：仅 preToolUse + manual 是蓝，其他均红（与固件 ws2812_single_color 设定一致）
            if let s = liveIDE, s == .preToolUse, switchState != 0 {
                baseColor = Self.firmwareBlue
            } else {
                baseColor = Self.firmwareRed
            }
        } else {
            // 离线/查看非物理档位：按固件逻辑模拟 update_claude_ws2812()
            let previewIDE = lightBarPreview
            (effect, baseColor) = firmwareLEDState(ideState: previewIDE, modeData: modeData, switchState: switchState)
        }
        return Button {
            onSelect(part)
        } label: {
            VStack(spacing: rect.height * 0.12) {
                Text(NSLocalizedString("灯条", comment: ""))
                    .font(.system(size: max(rect.height * 0.18, 10), weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.72))
                    .frame(maxWidth: .infinity, alignment: .center)

                Group {
                    if multitaskSnapshot != nil || multitaskMockStartedAt != nil {
                        MultitaskLightCanvas(animation: multitaskSnapshot, mockStartedAt: multitaskMockStartedAt,
                            animates: scenePhase == .active && controlActiveState != .inactive && !reduceMotion)
                    } else {
                        LightBarCanvas(
                            effect: effect,
                            baseColor: baseColor,
                            framesPerSecond: effect.isAnimated
                                && scenePhase == .active
                                && controlActiveState != .inactive
                                && !reduceMotion
                                ? (selectedPart == .lightBar ? 10 : 5)
                                : nil
                        )
                    }
                }
                .frame(height: rect.height * 0.48)
            }
            .frame(width: rect.width, height: rect.height)
            .modifier(HotspotChrome(part: part, selectedPart: selectedPart, dirtyParts: dirtyParts))
        }
        .buttonStyle(.plain)
        .position(x: rect.midX, y: rect.midY)
    }

    private func oledButton(width: CGFloat, height: CGFloat) -> some View {
        let part = AhaKeyStudioPart.oledDisplay
        let rect = frame(71.2, 7.7, 24.2, 13.4, width: width, height: height)
        return Button {
            onSelect(part)
        } label: {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.black.opacity(0.92))
                    oledInnerContent(rect: rect)
                }
                // 右上角徽章：反映键盘 flash 真实状态
                pictureStateBadge(rect: rect)
            }
            .frame(width: rect.width, height: rect.height)
            .modifier(HotspotChrome(part: part, selectedPart: selectedPart, dirtyParts: dirtyParts))
        }
        .buttonStyle(.plain)
        .position(x: rect.midX, y: rect.midY)
    }

    @ViewBuilder
    private func pictureStateBadge(rect: CGRect) -> some View {
        if let count = keyboardPictureFrameCount {
            let isUploaded = count > 0
            let label = isUploaded ? "✓ 已上传 \(count) 帧" : "未上传"
            Text(label)
                .font(.system(size: max(rect.height * 0.11, 8), weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, rect.width * 0.04)
                .padding(.vertical, rect.height * 0.02)
                .background(
                    Capsule()
                        .fill(isUploaded ? Color.green.opacity(0.85) : Color.gray.opacity(0.85))
                )
                .padding(rect.width * 0.025)
        }
    }

    /// 真实 LCD 是 160×80（2:1）。在 slot 中央用一个 2:1 的"屏幕区"渲染内容，
    /// 周围留键盘黑壳作为外框；图片 / 占位都在屏幕区内 .fit，不会撑出范围、不会被裁切。
    private func screenInnerSize(for rect: CGRect) -> CGSize {
        let screenAspect: CGFloat = 2.0
        if rect.width / rect.height >= screenAspect {
            let h = rect.height * 0.86
            return CGSize(width: h * screenAspect, height: h)
        } else {
            let w = rect.width * 0.86
            return CGSize(width: w, height: w / screenAspect)
        }
    }

    private func oledInnerContent(rect: CGRect) -> some View {
        let size = screenInnerSize(for: rect)
        return ZStack {
            Color.clear
            screenBody(screenWidth: size.width, screenHeight: size.height)
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func screenBody(screenWidth: CGFloat, screenHeight: CGFloat) -> some View {
        ZStack {
            artworkScreenBody(screenWidth: screenWidth, screenHeight: screenHeight)
                .opacity(previewState.map { $0.scene == .artwork ? 1 : 0 } ?? 1)
            if let previewState, previewState.scene != .artwork {
                StudioDeviceScreenView(state: previewState, battery: previewBattery,
                    labels: AhaKeyKeyRole.allCases.map { modeDraft.key(for: $0).description })
            }
        }
    }

    @ViewBuilder
    private func artworkScreenBody(screenWidth: CGFloat, screenHeight: CGFloat) -> some View {
        if let managedScreen {
            switch managedScreen {
            case .image(let image):
                Image(nsImage: image).resizable().scaledToFit()
            case .bundled(let path):
                AnimatedGIFView(path: path, fps: 10, isFocused: selectedPart == .oledDisplay).id(path)
            case .status(let title):
                Text(title)
                    .font(.system(size: max(9, screenHeight * 0.17), weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .padding(4)
            }
        } else if let gifPath = modeDraft.oled.localAssetPath {
            // .id(gifPath) 强制 SwiftUI 在路径切换时销毁并重建播放器，
            // 否则旧路径的图片源与新路径可能短暂错位，
            // 导致 Mode 切换瞬间画布渲染上一档 GIF 的某一帧（claude / cursor 互窜）。
            AnimatedGIFView(
                path: gifPath,
                fps: modeDraft.oled.framesPerSecond,
                isFocused: selectedPart == .oledDisplay
            )
                .id(gifPath)
        } else {
            ZStack {
                LinearGradient(
                    colors: [Color.black.opacity(0.6), Color.black.opacity(0.85)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                VStack(alignment: .center, spacing: 2) {
                    if modeDraft.mode == .mode0 {
                        HStack(spacing: 4) {
                            Image(systemName: "cloud.fill")
                                .font(.system(size: screenHeight * 0.24, weight: .semibold))
                                .foregroundStyle(Color.orange.opacity(0.92))
                            Text(modeDraft.mode.title)
                                .font(.system(size: screenHeight * 0.20, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        Text("默认动图")
                            .font(.system(size: screenHeight * 0.18))
                            .foregroundStyle(.white.opacity(0.55))
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: {
                                if #available(macOS 13, *) { "sparkles.rectangle.stack" } else { "rectangle.stack" }
                            }())
                                .font(.system(size: screenHeight * 0.22, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.78))
                            Text(NSLocalizedString("未上传", comment: ""))
                                .font(.system(size: screenHeight * 0.20, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        Text(NSLocalizedString("等待自定义", comment: ""))
                            .font(.system(size: screenHeight * 0.18))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
                .padding(screenWidth * 0.04)
                .multilineTextAlignment(.center)
            }
        }
    }

    private func keyButton(for role: AhaKeyKeyRole, width: CGFloat, height: CGFloat) -> some View {
        let part = role.part
        let keyDraft = modeDraft.key(for: role)
        let specs: (x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat)
        switch role {
        case .voice:
            specs = (10.2, 29.2, 16.2, 16.8)
        case .approve:
            specs = (27.2, 29.2, 16.2, 16.8)
        case .reject:
            specs = (44.2, 29.2, 16.2, 16.8)
        case .submit:
            specs = (61.2, 29.2, 16.2, 16.8)
        }
        let rect = frame(specs.x, specs.y, specs.w, specs.h, width: width, height: height)
        return Button {
            onSelect(part)
        } label: {
            VStack(spacing: rect.height * 0.07) {
                ZStack {
                    RoundedRectangle(cornerRadius: rect.width * 0.18, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white, Color(red: 0.95, green: 0.96, blue: 0.98)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)

                    keyIcon(for: role, size: rect.height * 0.28)
                }
                .frame(width: rect.width * 0.8, height: rect.height * 0.76)

                Text(keyDraft.description.isEmpty ? keyDraft.displaySummary : keyDraft.description)
                    .font(.system(size: rect.height * 0.11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            .frame(width: rect.width, height: rect.height)
            .modifier(HotspotChrome(part: part, selectedPart: selectedPart, dirtyParts: dirtyParts))
        }
        .buttonStyle(CanvasKeyButtonStyle())
        .position(x: rect.midX, y: rect.midY)
    }

    @ViewBuilder
    private func keyIcon(for role: AhaKeyKeyRole, size: CGFloat) -> some View {
        Image(systemName: role.systemImage)
            .font(.system(size: size, weight: .regular))
            .foregroundStyle(Color.black.opacity(0.88))
    }

    private func modeSwitchKey(width: CGFloat, height: CGFloat) -> some View {
        let rect = frame(78.9, 40.9, 8.0, 10.2, width: width, height: height)
        return Group {
            if let onPowerLongPress {
                modeSwitchVisual(rect: rect)
                    .contentShape(Rectangle())
                    .gesture(LongPressGesture(minimumDuration: 2).exclusively(before: TapGesture())
                        .onEnded { value in
                            switch value {
                            case .first: onPowerLongPress()
                            case .second: onModeSwitch()
                            }
                        })
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(NSLocalizedString("虚拟电源键", comment: ""))
                    .accessibilityAction { onModeSwitch() }
                    .accessibilityAction(named: Text(NSLocalizedString("模拟长按关机", comment: ""))) { onPowerLongPress() }
            } else {
                Button(action: onModeSwitch) { modeSwitchVisual(rect: rect) }
                    .buttonStyle(CanvasKeyButtonStyle())
            }
        }
        .position(x: rect.midX, y: rect.midY)
        .help(NSLocalizedString(onPowerLongPress == nil ? "模式与待机" : "短按开机／切换 Mode，长按 2 秒模拟关机。", comment: ""))
    }

    private func modeSwitchVisual(rect: CGRect) -> some View {
        VStack(spacing: rect.height * 0.08) {
            ZStack {
                RoundedRectangle(cornerRadius: rect.width * 0.2, style: .continuous)
                    .fill(Color.white)
                    .overlay(RoundedRectangle(cornerRadius: rect.width * 0.2)
                        .stroke(Color.black.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                Image(systemName: "power")
                    .font(.system(size: rect.height * 0.18, weight: .semibold))
                    .foregroundStyle(Color.accentColor.opacity(0.72))
            }
            .frame(width: rect.width * 0.78, height: rect.height * 0.5)
            Text("Mode").font(.system(size: rect.height * 0.1, weight: .medium))
                .foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: rect.width, height: rect.height)
        .modifier(HotspotChrome(part: .modeButton, selectedPart: selectedPart, dirtyParts: dirtyParts))
    }

    private func switchButton(width: CGFloat, height: CGFloat) -> some View {
        let part = AhaKeyStudioPart.toggleSwitch
        let rect = frame(87.8, 35.6, 6.8, 10.6, width: width, height: height)
        return Button {
            onSelect(part)
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: rect.width * 0.18, style: .continuous)
                        .fill(Color.black.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: rect.width * 0.18, style: .continuous)
                                .stroke(Color.black.opacity(0.12), lineWidth: 1)
                        )
                    Capsule()
                        .fill(Color.white)
                        .frame(width: rect.width * 0.36, height: rect.height * 0.65)
                        .overlay(Circle().fill(Color.gray.opacity(0.24)).frame(width: rect.width * 0.28, height: rect.width * 0.28))
                        .offset(y: switchTitle == NSLocalizedString("自动批准", comment: "") ? -rect.height * 0.08 : rect.height * 0.12)
                }
                .frame(width: rect.width * 0.58, height: rect.height * 0.78)

                Text(switchTitle)
                    .font(.system(size: rect.height * 0.12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: rect.width, height: rect.height)
            .modifier(HotspotChrome(part: part, selectedPart: selectedPart, dirtyParts: dirtyParts))
        }
        .buttonStyle(CanvasKeyButtonStyle())
        .position(x: rect.midX, y: rect.midY)
        .help("仅查看实体拨杆状态；请在键盘上切换档位")
    }

    private func frame(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(
            x: x / baseWidth * width,
            y: y / baseHeight * height,
            width: w / baseWidth * width,
            height: h / baseHeight * height
        )
    }

    private func position(_ x: CGFloat, _ y: CGFloat, width: CGFloat, height: CGFloat) -> CGPoint {
        CGPoint(x: x / baseWidth * width, y: y / baseHeight * height)
    }

    private func scaled(_ value: CGFloat, in width: CGFloat) -> CGFloat {
        value / baseWidth * width
    }

    private struct LightBarCanvas: NSViewRepresentable {
        let effect: LightEffectStyle
        let baseColor: Color
        let framesPerSecond: Double?

        func makeNSView(context: Context) -> LightBarLayerView { LightBarLayerView() }

        func updateNSView(_ view: LightBarLayerView, context: Context) {
            let effect = effect, baseColor = baseColor
            view.configure(framesPerSecond: framesPerSecond) { time in
                AhaKeyKeyboardCanvasView.lightBarColors(effect: effect, time: time, count: 10,
                                                      baseColor: baseColor).map { NSColor($0).cgColor }
            }
        }

        static func dismantleNSView(_ view: LightBarLayerView, coordinator: ()) { view.dismantle() }
    }

    private static func lightBarColors(effect: LightEffectStyle, time: TimeInterval, count: Int,
                                       baseColor: Color = Self.firmwareRed) -> [Color] {
        switch effect {
        case .off:
            return Array(repeating: Color.gray.opacity(0.15), count: count)
        case .middleLight:
            let center = Double(count - 1) / 2.0
            return (0..<count).map { i in
                let dist = abs(Double(i) - center) / center
                return baseColor.opacity(0.2 + (1.0 - dist) * 0.65)
            }
        case .singleMove:
            let period = 2.4
            let t = time.truncatingRemainder(dividingBy: period) / period
            let pos = t < 0.5 ? t * 2.0 * Double(count - 1) : (1.0 - (t - 0.5) * 2.0) * Double(count - 1)
            return (0..<count).map { i in
                let dist = abs(Double(i) - pos)
                let brightness = max(0.0, 1.0 - dist * 0.75)
                return baseColor.opacity(0.12 + brightness * 0.82)
            }
        case .breathing:
            let breath = (sin(time * Double.pi * 0.9) + 1.0) / 2.0
            return Array(repeating: baseColor.opacity(0.12 + breath * 0.78), count: count)
        case .rainbowMove:
            let period = 2.4
            let t = time.truncatingRemainder(dividingBy: period) / period
            let pos = t < 0.5 ? t * 2.0 * Double(count - 1) : (1.0 - (t - 0.5) * 2.0) * Double(count - 1)
            return (0..<count).map { i in
                let dist = abs(Double(i) - pos)
                let brightness = max(0.0, 1.0 - dist * 0.7)
                let hue = (Double(i) / Double(count) + time * 0.25).truncatingRemainder(dividingBy: 1.0)
                return Color(hue: hue, saturation: 1.0, brightness: 0.15 + brightness * 0.85)
            }
        case .rainbowWave:
            return (0..<count).map { i in
                let hue = (Double(i) / Double(count) + time * 0.4).truncatingRemainder(dividingBy: 1.0)
                return Color(hue: hue, saturation: 1.0, brightness: 0.9)
            }
        case .rainbowWaveSlow:
            return (0..<count).map { i in
                let hue = (Double(i) / Double(count) + time * 0.14).truncatingRemainder(dividingBy: 1.0)
                return Color(hue: hue, saturation: 1.0, brightness: 0.9)
            }
        case .typingRipple:
            let center = Double(count - 1) / 2.0
            let phase = time.truncatingRemainder(dividingBy: 1.6) / 1.6
            let rippleRadius = phase * center * 1.8
            return (0..<count).map { i in
                let dist = abs(Double(i) - center)
                let wave = max(0, 1.0 - abs(dist - rippleRadius) * 0.8)
                return baseColor.opacity(0.1 + wave * 0.85)
            }
        case .comet:
            let period = 1.8
            let t = time.truncatingRemainder(dividingBy: period) / period
            let pos = t * Double(count + 3) - 1.5
            return (0..<count).map { i in
                let dist = Double(i) - pos
                let tail = dist >= 0 ? 0.0 : max(0, 1.0 + dist * 0.25)
                let head = dist >= 0 && dist < 1.5 ? max(0, 1.0 - dist * 0.65) : 0.0
                return baseColor.opacity(0.08 + max(tail, head) * 0.88)
            }
        case .scanBar:
            let period = 2.0
            let t = time.truncatingRemainder(dividingBy: period) / period
            let pos = t < 0.5 ? t * 2.0 * Double(count - 1) : (1.0 - (t - 0.5) * 2.0) * Double(count - 1)
            return (0..<count).map { i in
                let dist = abs(Double(i) - pos)
                let brightness = dist < 1.5 ? 1.0 - dist * 0.3 : 0.0
                return baseColor.opacity(0.08 + max(0, brightness) * 0.88)
            }
        case .pulseCenter:
            let center = Double(count - 1) / 2.0
            let pulse = (sin(time * Double.pi * 2.5) + 1.0) / 2.0
            return (0..<count).map { i in
                let dist = abs(Double(i) - center) / center
                let intensity = pulse * max(0, 1.0 - dist * 0.8)
                return baseColor.opacity(0.08 + intensity * 0.88)
            }
        case .warningBlink:
            let blink = sin(time * Double.pi * 4.0) > 0 ? 0.9 : 0.1
            let orange = Color(red: 1.0, green: 0.6, blue: 0.0)
            return Array(repeating: orange.opacity(blink), count: count)
        case .successSweep:
            let green = Color(red: 0.1, green: 0.85, blue: 0.3)
            let progress = time.truncatingRemainder(dividingBy: 2.0) / 2.0
            let fillPos = progress * Double(count + 2) - 1
            return (0..<count).map { i in
                let lit = Double(i) <= fillPos ? 1.0 : 0.0
                return green.opacity(0.08 + lit * 0.88)
            }
        case .blueThinking:
            let blue = Color(red: 0.2, green: 0.5, blue: 1.0)
            return (0..<count).map { i in
                let wave = (sin(time * Double.pi * 0.8 + Double(i) * 0.6) + 1.0) / 2.0
                return blue.opacity(0.15 + wave * 0.75)
            }
        case .lowBattery:
            let red = Color(red: 1.0, green: 0.15, blue: 0.1)
            let pulse = (sin(time * Double.pi * 0.5) + 1.0) / 2.0
            return Array(repeating: red.opacity(0.1 + pulse * 0.6), count: count)
        case .chargingFlow:
            let green = Color(red: 0.1, green: 0.85, blue: 0.3)
            let period = 3.0
            let progress = time.truncatingRemainder(dividingBy: period) / period
            let fillPos = progress * Double(count)
            return (0..<count).map { i in
                let lit = Double(i) < fillPos ? 0.85 : 0.08
                return green.opacity(lit)
            }
        case .approvalWait:
            let amber = Color(red: 1.0, green: 0.75, blue: 0.2)
            let center = Double(count - 1) / 2.0
            let breath = (sin(time * Double.pi * 1.2) + 1.0) / 2.0
            let centerBlink = sin(time * Double.pi * 3.0) > 0 ? 1.0 : 0.4
            return (0..<count).map { i in
                let dist = abs(Double(i) - center) / center
                let isCenter = dist < 0.2
                let intensity = isCenter ? centerBlink : breath * (1.0 - dist * 0.5)
                return amber.opacity(0.1 + intensity * 0.8)
            }
        }
    }

    private func openNativeSpeechPrivacySettings() {
        openNativeSpeechPrivacySettingsURL()
    }
}

private struct AnimatedGIFView: NSViewRepresentable {
    let path: String
    let fps: Int
    var isFocused: Bool = true
    var maxPixelSize: Int = 320

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> AnimatedGIFLayerView {
        AnimatedGIFLayerView()
    }

    func updateNSView(_ nsView: AnimatedGIFLayerView, context: Context) {
        let effectiveFPS = isFocused ? max(fps, 1) : min(max(fps, 1), 2)
        nsView.configure(
            path: path,
            fps: effectiveFPS,
            maxPixelSize: maxPixelSize,
            plays: scenePhase == .active
                && controlActiveState != .inactive
                && !reduceMotion
        )
    }

    static func dismantleNSView(_ nsView: AnimatedGIFLayerView, coordinator: ()) {
        nsView.stopPlayback()
    }
}

/// Updates only a backing layer's contents. Keeping the GIF clock out of SwiftUI state
/// prevents every frame from invalidating the surrounding keyboard layout tree.
@MainActor
final class AnimatedGIFLayerView: NSView {
    private let frames = GIFPreviewFrames()
    private var requestedPlayback = false
    private var requestedFPS = 1
    private var currentFrame = 0
    private var gifTimer: Timer?
    private var playbackFPS = 0
    private var observers: [NSObjectProtocol] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.contentsGravity = .resizeAspect
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        layer?.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        if let window {
            for name in [NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                         NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] note in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if note.name == NSWindow.willCloseNotification { self.stopPlayback() }
                        else { self.refreshPlayback() }
                    }
                })
            }
            for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                         NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshPlayback() }
                })
            }
        }
        refreshFrameSizing()
        refreshPlayback()
    }

    override func layout() {
        super.layout()
        refreshFrameSizing()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layer?.contentsScale = window?.backingScaleFactor ?? 2
        refreshFrameSizing()
    }

    private func refreshFrameSizing() {
        if frames.updateViewport(size: bounds.size, backingScale: window?.backingScaleFactor ?? 2) {
            layer?.contents = frames.image(at: currentFrame)
        }
    }

    func configure(path: String, fps: Int, maxPixelSize: Int, plays: Bool) {
        if frames.load(path: path, maximumPixelSize: maxPixelSize) {
            stopPlayback()
            currentFrame = 0
            refreshFrameSizing()
            layer?.contents = frames.image(at: 0)
        }

        requestedPlayback = plays
        requestedFPS = fps
        refreshPlayback()
    }

    private func refreshPlayback() {
        if requestedPlayback, frames.count > 1, let window,
           window.isVisible, !window.isMiniaturized, NSApp.isActive {
            startPlayback(fps: requestedFPS)
        } else {
            stopPlayback()
        }
    }

    private func startPlayback(fps: Int) {
        let fps = max(fps, 1)
        guard gifTimer == nil || playbackFPS != fps else { return }
        stopPlayback()
        playbackFPS = fps
        let timer = Timer(timeInterval: 1.0 / Double(fps), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advanceFrame() }
        }
        RunLoop.main.add(timer, forMode: .common)
        gifTimer = timer
    }

    private func advanceFrame() {
        guard frames.count > 0 else { return }
        currentFrame = (currentFrame + 1) % frames.count
        layer?.contents = frames.image(at: currentFrame)
    }

    deinit {
        gifTimer?.invalidate()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func stopPlayback() {
        gifTimer?.invalidate()
        gifTimer = nil
        playbackFPS = 0
    }
}

@MainActor
private func openNativeSpeechPrivacySettingsURL() {
    let candidates = [
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition",
        "x-apple.systempreferences:com.apple.Siri-Settings.extension",
        "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
        "x-apple.systempreferences:com.apple.preference.security?Privacy"
    ]

    openFirstAvailableSystemSettingsURL(candidates)
}

/// 输入监控 / 辅助功能 / 麦克风和语音转写：系统在「已拒绝」或部分版本下不会再弹权限窗。主动申请后打开「隐私与安全性」相关页，保证有可操作反馈。
@MainActor
private func openCombinedVoicePrivacySettingsURL() {
    // 勿用未文档化的 `x-apple.systemsettings` + `.extension` 等组合；在部分系统上会被当成「文稿」，
    // 连续弹出「在 App Store 搜索… / 选取应用程序」而非进入设置。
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
    if openFirstAvailableSystemSettingsURL(candidates) { return }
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
private func openFirstAvailableSystemSettingsURL(_ candidates: [String]) -> Bool {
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

@MainActor
private func openFirstMissingVoicePermissionSettings(
    bleManager: AhaKeyBLEManager,
    voiceRelay: VoiceRelayService,
    nativeSpeech: NativeSpeechTranscriptionService
) {
    if !bleManager.bluetoothPermissionGranted || !bleManager.bluetoothPoweredOn {
        if openFirstAvailableSystemSettingsURL(["x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"]) { return }
    }
    if !nativeSpeech.microphoneGranted {
        if openFirstAvailableSystemSettingsURL(["x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"]) { return }
    }
    if !nativeSpeech.speechRecognitionGranted {
        if openFirstAvailableSystemSettingsURL(["x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"]) { return }
    }
    if !nativeSpeech.siriEnabled {
        if openFirstAvailableSystemSettingsURL(["x-apple.systempreferences:com.apple.Siri-Settings.extension"]) { return }
    }
    if !nativeSpeech.dictationEnabled {
        if openFirstAvailableSystemSettingsURL(["x-apple.systempreferences:com.apple.Keyboard-Settings.extension"]) { return }
    }
    if !voiceRelay.accessibilityGranted {
        if openFirstAvailableSystemSettingsURL(["x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]) { return }
    }
    if !voiceRelay.inputMonitoringGranted {
        if openFirstAvailableSystemSettingsURL(["x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"]) { return }
    }
    openCombinedVoicePrivacySettingsURL()
}

/// 先走系统 API 申请；随后在桌面端打开「隐私与安全性」相关页。输入监控 / 辅助功能在多数 macOS 版本上**不会**像 iOS 那样弹窗，麦克风和语音在「已选择过」后也不再弹窗，因此必须配合系统设置界面。
@MainActor
private func requestPermissionsThenOpenPrivacySettingsIfNeeded(
    bleManager: AhaKeyBLEManager,
    voiceRelay: VoiceRelayService,
    nativeSpeech: NativeSpeechTranscriptionService,
    delay: TimeInterval = 0.45
) {
    bleManager.refreshBluetoothAuthorization()
    voiceRelay.refreshPermissions(requestIfNeeded: true)
    nativeSpeech.refreshPermissions(requestIfNeeded: true)
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
        bleManager.refreshBluetoothAuthorization()
        openFirstMissingVoicePermissionSettings(bleManager: bleManager, voiceRelay: voiceRelay, nativeSpeech: nativeSpeech)
    }
}

/// 先启动一个延迟重开助手，再退出当前进程。不要在旧进程仍存活时 `open -n`：
/// AppDelegate 有单实例保护，新实例会发现旧实例还在并立即退出，造成"新程序闪退、旧程序不关"。
private func relaunchApplicationForPermissionRefresh() {
    let bundlePath = Bundle.main.bundleURL.path
    let script = "sleep 0.8; /usr/bin/open \(shellQuoted(bundlePath))"

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", script]
    do {
        try process.run()
    } catch {
        // 即使自动重开助手启动失败，也要让当前进程正常退出；用户可手动再打开。
    }

    NSApp.windows.forEach { $0.close() }
    NSApp.terminate(nil)

    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
        if NSApp.isRunning {
            exit(0)
        }
    }
}

private func shellQuoted(_ value: String) -> String {
    "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
}

@MainActor
private func activateAhaKeyWindowForTextInput() {
    NSApp.activate(ignoringOtherApps: true)
    NSApp.keyWindow?.makeKeyAndOrderFront(nil)
    NSApp.mainWindow?.makeKeyAndOrderFront(nil)
}

/// 在系统「隐私与安全性」中改完权限后，用确认框引导用户：退出后由 `open -n` 自动拉起同一份 .app。
private struct RestartToApplyPermissionsButton: View {
    var title: String = NSLocalizedString("退出并重新打开…", comment: "")
    @State private var showConfirm = false

    var body: some View {
        Button(title) { showConfirm = true }
            .buttonStyle(.bordered)
            .help(NSLocalizedString("权限状态会自动刷新；仍无法使用时，可尝试重启应用。", comment: ""))
            .alert(NSLocalizedString("重新启动应用", comment: ""), isPresented: $showConfirm) {
                Button(NSLocalizedString("取消", comment: ""), role: .cancel) {}
                Button(NSLocalizedString("立即重启", comment: "")) { relaunchApplicationForPermissionRefresh() }
            } message: {
                Text(NSLocalizedString("将先退出本应用，再自动重新打开。权限状态也可自动刷新或手动重新检查。", comment: ""))
            }
    }
}

private struct DeviceInfoSheetContainer: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var bleManager: AhaKeyBLEManager
    @ObservedObject var inspectorSession: StudioInspectorSession

    var body: some View {
        VStack(spacing: 0) {
            deviceInfoTitleChrome
            sheetFormContent
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            activateAhaKeyWindowForTextInput()
        }
    }

    @ViewBuilder
    private var sheetFormContent: some View {
        DeviceInfoView(bleManager: bleManager, inspectorSession: inspectorSession)
            .disabled(inspectorSession.isBusy)
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
            .padding(.top, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var deviceInfoTitleChrome: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Text("设备信息")
                    .font(.headline)
                Spacer(minLength: 0)
                Button(NSLocalizedString("关闭", comment: "")) { dismiss() }
                .buttonStyle(.bordered)
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(inspectorSession.isBusy)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            Divider()
        }
        .layoutPriority(1)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: 48)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct CloudAccountView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var account = CloudAccountManager.shared
    @StateObject private var optimizer = AhaTypeTextOptimizer.shared
    @FocusState private var focusedLoginField: LoginField?
    var opensCloudSettings = false

    private enum LoginField {
        case phone
        case password
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(NSLocalizedString("云端账号 · AhaType", comment: ""))
                    .font(.headline)
                Spacer()
                Button(NSLocalizedString("关闭", comment: "")) { dismiss() }
            }
            .padding(16)

            Divider()

            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if account.isLoggedIn {
                            profileSection
                        } else {
                            loginSection
                        }

                        Divider()
                        ahaTypeSection.id("ahaTypeSettings")
                    }
                    .padding(18)
                }
                .task {
                    if opensCloudSettings && account.isLoggedIn {
                        scroll.scrollTo("ahaTypeSettings", anchor: .top)
                    }
                }
            }
        }
        .alert(NSLocalizedString("云端账号", comment: ""), isPresented: Binding(
            get: { account.alertMessage != nil },
            set: { if !$0 { account.alertMessage = nil } }
        )) {
            Button(NSLocalizedString("好", comment: ""), role: .cancel) { account.alertMessage = nil }
        } message: {
            Text(account.alertMessage ?? "")
        }
        .onChange(of: account.isLoggedIn) { loggedIn in
            if !loggedIn { focusedLoginField = .phone }
        }
        .onAppear {
            activateAhaKeyWindowForTextInput()
            optimizer.refreshFromDisk()
            if account.isLoggedIn {
                account.refreshProfile()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    activateAhaKeyWindowForTextInput()
                    focusedLoginField = .phone
                }
            }
        }
    }

    private var loginSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(NSLocalizedString("登录后可使用 AhaType 云端大模型整理。", comment: ""))
                .font(.callout)
                .foregroundStyle(.secondary)

            TextField(NSLocalizedString("手机号", comment: ""), text: $account.phone)
                .textFieldStyle(.roundedBorder)
                .focused($focusedLoginField, equals: .phone)
                .onTapGesture {
                    activateAhaKeyWindowForTextInput()
                    focusedLoginField = .phone
                }
                .onSubmit { focusedLoginField = .password }

            SecureField(NSLocalizedString("密码", comment: ""), text: $account.password)
                .textFieldStyle(.roundedBorder)
                .focused($focusedLoginField, equals: .password)
                .onTapGesture {
                    activateAhaKeyWindowForTextInput()
                    focusedLoginField = .password
                }
                .onSubmit { account.login() }

            Toggle(NSLocalizedString("记住密码", comment: ""), isOn: $account.rememberPassword)

            HStack(spacing: 10) {
                Button(NSLocalizedString("登录", comment: "")) { account.login() }
                    .buttonStyle(.borderedProminent)
                    .disabled(account.isBusy)
                Button(NSLocalizedString("注册", comment: "")) { account.register() }
                    .buttonStyle(.bordered)
                    .disabled(account.isBusy)
            }

            Text(account.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var profileSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(account.profileSummary)
                .font(.callout)
                .textSelection(.enabled)

            VStack(alignment: .leading, spacing: 8) {
                quotaRow(title: NSLocalizedString("每日", comment: ""), value: account.quotaText("daily"))
                quotaRow(title: NSLocalizedString("每周", comment: ""), value: account.quotaText("weekly"))
                quotaRow(title: NSLocalizedString("每月", comment: ""), value: account.quotaText("monthly"))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )

            HStack(spacing: 10) {
                Button(NSLocalizedString("刷新", comment: "")) { account.refreshProfile() }
                    .buttonStyle(.borderedProminent)
                    .disabled(account.isBusy)
                Button(NSLocalizedString("切换账号", comment: "")) {
                    account.prepareForRelogin()
                    focusedLoginField = .phone
                }
                .buttonStyle(.bordered)
                .disabled(account.isBusy)
                Button(NSLocalizedString("退出登录", comment: "")) { account.logout() }
                    .buttonStyle(.bordered)
                    .disabled(account.isBusy)
            }

            rechargeSection

            HStack(spacing: 10) {
                TextField(NSLocalizedString("免费券兑换码", comment: ""), text: $account.couponCode)
                    .textFieldStyle(.roundedBorder)
                Button(NSLocalizedString("兑换", comment: "")) { account.redeemCoupon() }
                    .buttonStyle(.bordered)
                    .disabled(account.isBusy)
            }

            Text(account.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var rechargeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(NSLocalizedString("充值订阅", comment: ""))
                .font(.callout.weight(.semibold))

            HStack(spacing: 8) {
                ForEach(CloudRechargePlan.allCases) { plan in
                    Button {
                        account.createWechatOrder(plan: plan)
                    } label: {
                        VStack(spacing: 3) {
                            Text(plan.title)
                                .font(.caption.weight(.semibold))
                            Text(account.priceText(for: plan))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(plan.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .disabled(account.isBusy)
                }
            }

            if let order = account.paymentOrder {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 12) {
                        if let image = makeQRCodeImage(from: order.paymentURL) {
                            Image(nsImage: image)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 132, height: 132)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(order.plan.title) · \(order.amountText)")
                                .font(.caption.weight(.semibold))
                            Text(NSLocalizedString("微信扫码完成支付，支付成功后会自动刷新额度。", comment: ""))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("订单：\(order.outTradeNo)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .textSelection(.enabled)
                            Text("状态：\(order.status)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }

                    HStack(spacing: 8) {
                        Button(NSLocalizedString("复制支付链接", comment: "")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(order.paymentURL, forType: .string)
                        }
                        .buttonStyle(.bordered)

                        Button(NSLocalizedString("刷新到账", comment: "")) {
                            account.refreshCurrentPaymentOrder()
                        }
                        .buttonStyle(.bordered)
                        .disabled(account.isBusy)

                        Button(NSLocalizedString("关闭订单", comment: "")) {
                            account.clearPaymentOrder()
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
            }
        }
    }

    private var ahaTypeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(
                get: { optimizer.isEnabled },
                set: { optimizer.setEnabled($0) }
            )) {
                Text(NSLocalizedString("启用 AhaType 云端整理", comment: ""))
                    .font(.callout.weight(.semibold))
            }
            .toggleStyle(.switch)

            Text(NSLocalizedString("开启后，macOS 原生语音转写完成后会先请求云端整理，再粘贴整理后的文本。未登录、过期或网络失败时会自动回退原始转写。", comment: ""))
                .font(.caption)
                .foregroundStyle(.secondary)

            Text(optimizer.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)

            Text(optimizer.lastQuotaSummary)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private func quotaRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.caption.weight(.semibold))
            Spacer()
            Text(value)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func makeQRCodeImage(from text: String) -> NSImage? {
        guard let data = text.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let representation = NSCIImageRep(ciImage: scaled)
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
    }
}

private struct HotspotChrome: ViewModifier {
    let part: AhaKeyStudioPart
    let selectedPart: AhaKeyStudioPart
    let dirtyParts: Set<AhaKeyStudioPart>

    func body(content: Content) -> some View {
        let isSelected = selectedPart == part
        content
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    // 非选中时几乎隐形，避免每个 hotspot 都画一圈灰线和邻近元件视觉打架
                    .strokeBorder(
                        isSelected ? Color.accentColor : Color.black.opacity(0.015),
                        lineWidth: isSelected ? 2 : 1
                    )
            )
            .overlay(alignment: .topTrailing) {
                if dirtyParts.contains(part) {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 8, height: 8)
                        .padding(8)
                }
            }
            // 选中态阴影从 10 收到 6，减少向邻近元件溢出的发光半径
            .shadow(color: isSelected ? Color.accentColor.opacity(0.18) : .clear, radius: 6)
    }
}

private struct OLEDMotionPreviewSheet: View {
    let modeTitle: String
    let assetPath: String?
    let fps: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(modeTitle) 动图预览")
                        .font(.system(size: 20, weight: .semibold))
                    Text("这里展示的是你刚选中的 GIF 动图文件。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(NSLocalizedString("关闭", comment: "")) {
                    dismiss()
                }
                .buttonStyle(.bordered)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.black.opacity(0.92))

                if let assetPath {
                    DraggableAnimatedGIFPreview(path: assetPath, fps: fps)
                        .padding(12)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: {
                            if #available(macOS 14, *) { "film.stack" } else { "film" }
                        }())
                            .font(.system(size: 34, weight: .regular))
                            .foregroundStyle(.secondary)
                        Text("还没有选择动图")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                        .frame(minWidth: 480, minHeight: 240)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 240, maxHeight: 460)
            .clipped()
        }
        .padding(24)
        .frame(minWidth: 620, minHeight: 380)
    }
}

/// 支持鼠标按住拖拽（上下左右）查看大图，避免仅靠滚轮导致横向浏览困难。
private struct DraggableAnimatedGIFPreview: View {
    let path: String
    let fps: Int
    @State private var imageSize = CGSize(width: 480, height: 240)
    @State private var offset: CGSize = .zero
    @State private var dragStartOffset: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            let viewportSize = proxy.size
            AnimatedGIFView(path: path, fps: fps, maxPixelSize: 1_200)
                .frame(width: imageSize.width, height: imageSize.height)
                .position(
                    x: viewportSize.width / 2 + offset.width,
                    y: viewportSize.height / 2 + offset.height
                )
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            let proposed = CGSize(
                                width: dragStartOffset.width + value.translation.width,
                                height: dragStartOffset.height + value.translation.height
                            )
                            offset = clampOffset(proposed, imageSize: imageSize, viewportSize: viewportSize)
                        }
                        .onEnded { _ in
                            dragStartOffset = offset
                        }
                )
                .onAppear {
                    reloadImageSizeAndResetOffset()
                }
                .onChange(of: path) { _ in
                    reloadImageSizeAndResetOffset()
                }
        }
    }

    private func reloadImageSizeAndResetOffset() {
        if let image = NSImage(contentsOfFile: path), image.size.width > 0, image.size.height > 0 {
            imageSize = image.size
        } else {
            imageSize = CGSize(width: 480, height: 240)
        }
        offset = .zero
        dragStartOffset = .zero
    }

    private func clampOffset(_ proposed: CGSize, imageSize: CGSize, viewportSize: CGSize) -> CGSize {
        let maxX = max(0, (imageSize.width - viewportSize.width) / 2)
        let maxY = max(0, (imageSize.height - viewportSize.height) / 2)
        return CGSize(
            width: min(max(proposed.width, -maxX), maxX),
            height: min(max(proposed.height, -maxY), maxY)
        )
    }
}

// MARK: - 帮助中心（内嵌弹窗）

private enum HelpTopic: String, CaseIterable, Identifiable {
    case overview = "总览"
    case modes = "四个 Mode"
    case canvas = "画布与按键"
    case toggleSwitch = "实体拨杆"
    case oled = "LCD 屏幕"
    case lightBar = "灯条颜色"
    case voice = "语音输入"
    case diagnostics = "权限诊断"
    case faq = "常见问题"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .overview: return "sparkles"
        case .modes: return "square.grid.3x1.below.line.grid.1x2"
        case .canvas: return "keyboard"
        case .toggleSwitch: return "switch.2"
        case .oled: return "play.tv"
        case .lightBar: return "rainbow"
        case .voice: return "mic.circle"
        case .diagnostics: return "stethoscope"
        case .faq: return "questionmark.bubble"
        }
    }
}

private struct HelpCenterSheet: View {
    let studioDraft: AhaKeyStudioDraft
    let selectedMode: AhaKeyModeSlot
    @ObservedObject var bleManager: AhaKeyBLEManager
    @Environment(\.dismiss) private var dismiss
    @State private var topic: HelpTopic = .overview

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "book.closed.fill")
                    .font(.title3)
                    .foregroundStyle(.tint)
                Text(NSLocalizedString("AhaKey Studio 帮助中心", comment: ""))
                    .font(.title3.weight(.semibold))
                Spacer()
                Button(NSLocalizedString("关闭", comment: "")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.thinMaterial)

            Divider()

            HStack(spacing: 0) {
                sidebar
                    .frame(width: 188)
                    .background(Color(nsColor: .controlBackgroundColor))

                Divider()

                ScrollView {
                    contentForTopic
                        .padding(.horizontal, 28)
                        .padding(.vertical, 24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(topic)
            }
        }
        .frame(width: 880, height: 620)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(HelpTopic.allCases) { t in
                Button {
                    topic = t
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: t.iconName)
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 18)
                        Text(t.rawValue)
                            .font(.callout)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(t == topic ? Color.accentColor.opacity(0.16) : Color.clear)
                    )
                    .foregroundStyle(t == topic ? Color.accentColor : Color.primary)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
    }

    @ViewBuilder
    private var contentForTopic: some View {
        switch topic {
        case .overview:      OverviewTopicView()
        case .modes:         ModesTopicView(selectedMode: selectedMode)
        case .canvas:        CanvasTopicView()
        case .toggleSwitch:  PhysicalSwitchTopicView(bleManager: bleManager)
        case .oled:          OLEDTopicView(studioDraft: studioDraft, bleManager: bleManager)
        case .lightBar:      LightBarTopicView()
        case .voice:         VoiceTopicView()
        case .diagnostics:   DiagnosticsTopicView()
        case .faq:           FAQTopicView()
        }
    }
}

// MARK: 帮助中心 - 通用排版

private struct HelpTitle: View {
    let icon: String
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(.tint)
                Text(title).font(.title2.weight(.semibold))
            }
            if let subtitle {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 12)
    }
}

private struct HelpSection: View {
    let title: String
    let text: String

    init(title: String, body text: String) {
        self.title = title
        self.text = text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 14)
    }
}

private struct HelpNote: View {
    let icon: String
    let tint: Color
    let text: String

    init(_ icon: String, tint: Color = .orange, body text: String) {
        self.icon = icon
        self.tint = tint
        self.text = text
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .padding(.top, 2)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(tint.opacity(0.25), lineWidth: 1)
                )
        )
        .padding(.vertical, 6)
    }
}

private struct HelpSwatch: View {
    let color: Color
    let label: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(color)
                .frame(width: 22, height: 22)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.black.opacity(0.12), lineWidth: 0.5)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.callout.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: 帮助中心 - 各章节

private struct OverviewTopicView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HelpTitle(
                icon: "sparkles",
                title: NSLocalizedString("总览", comment: ""),
                subtitle: NSLocalizedString("AhaKey Studio 是 AhaKey 小键盘的 macOS 配置中心", comment: "")
            )

            HelpSection(
                title: NSLocalizedString("三件套是怎么协同的", comment: ""),
                body: """
                • 主 App（你正在用的）— 看配置、改键位、上传 LCD 动图、查诊断
                • Agent 守护进程 — 后台常驻；监听 IDE 的 Hook（Claude / Cursor / Codex / Kimi），并在 BLE 上向键盘转发当前 AI 状态
                • 键盘固件 — 收到 BLE 状态后驱动灯条颜色、LCD 显示、按键映射
                """
            )

            HelpSection(
                title: "BLE 占用是一道单行道",
                body: """
                同一时刻只有一个进程能持有键盘的 BLE 连接：
                • 默认 Agent 占用 → Hook 状态实时上键盘、自动批准链可用
                • 你在画布点「修改」时 → 主 App 临时接管，能上传 LCD 动图、改键位、读图片元信息
                • 点「返回」 → 主 App 释放，Agent 自动接回
                """
            )

            HelpNote("info.circle.fill", tint: .blue, body: NSLocalizedString("首次连接，可以先打开「权限诊断」过一遍权限项；任何 Hook 不生效的问题大多在权限里。", comment: ""))
        }
    }
}

private struct ModesTopicView: View {
    let selectedMode: AhaKeyModeSlot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HelpTitle(
                icon: "square.grid.3x1.below.line.grid.1x2",
                title: NSLocalizedString("四个 Mode", comment: ""),
                subtitle: NSLocalizedString("硬件物理键码 + 软件配置同步切换", comment: "")
            )

            ForEach(AhaKeyModeSlot.allCases) { mode in
                modeCard(mode)
            }

            HelpNote("hand.tap.fill", tint: .accentColor, body: NSLocalizedString("切换方式：键盘上的 Mode 拨杆，或主 App 顶部 Picker，或点画布上的 Mode 按钮。三处任一改动会同步另外两个。", comment: ""))
        }
    }

    @ViewBuilder
    private func modeCard(_ mode: AhaKeyModeSlot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(mode.title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(modeChipColor(mode), in: Capsule())
                Text(mode.name).font(.headline)
                if mode == selectedMode {
                    Text(NSLocalizedString("当前", comment: "")).font(.caption2)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                }
                Spacer(minLength: 0)
            }
            Text(mode.subtitle).font(.callout).foregroundStyle(.secondary)
            Text(mode.guidance).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.black.opacity(0.08), lineWidth: 1)
        )
        .padding(.bottom, 6)
    }

    private func modeChipColor(_ mode: AhaKeyModeSlot) -> Color {
        switch mode {
        case .mode0: return Color.orange
        case .mode1: return Color.purple
        case .mode2: return Color.green
        case .mode3: return Color.blue
        }
    }
}

private struct CanvasTopicView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HelpTitle(
                icon: "keyboard",
                title: NSLocalizedString("画布与按键", comment: ""),
                subtitle: NSLocalizedString("中间那个像键盘的图就是你的小键盘 1:1 镜像，所有元件可点", comment: "")
            )

            HelpSection(title: NSLocalizedString("六大热区", comment: ""), body: NSLocalizedString("灯条、LCD 屏幕、Key1（语音）、Key2、Key3、Key4、拨杆。点哪个就在右侧 Inspector 看到那个元件的配置。", comment: ""))

            VStack(alignment: .leading, spacing: 10) {
                hotspotRow("rainbow", NSLocalizedString("灯条", comment: ""), NSLocalizedString("点亮键盘顶端 8 颗 WS2812 LED；颜色和效果跟随 IDE Hook 状态。", comment: ""))
                hotspotRow("play.tv", "LCD 屏幕", "0.96\" IPS 显示；可上传 GIF 动图（160×80, RGB565）。")
                hotspotRow("mic", NSLocalizedString("Key 1 / 语音键", comment: ""), NSLocalizedString("macOS 原生语音默认 F18；Typeless / 微信的 Fn 触发使用 F19。", comment: ""))
                hotspotRow("checkmark.circle", NSLocalizedString("Key 2 / 通过键", comment: ""), NSLocalizedString("依 Mode 默认：Y / ↵ / ↵。可改成宏序列。", comment: ""))
                hotspotRow("xmark.circle", NSLocalizedString("Key 3 / 拒绝键", comment: ""), NSLocalizedString("依 Mode 默认：N / ⌫ / Esc。可改成宏序列。", comment: ""))
                hotspotRow("delete.left", "Key 4 / 删除键", "默认 Backspace，可改任意短按 / 长按。")
                hotspotRow("switch.2", "拨杆", "实体档位决定 auto / manual 批准；客户端仅显示状态。")
            }

            HelpNote("hand.point.up.left", tint: .accentColor, body: """
                点完元件 → Inspector 显示「修改」按钮。点「修改」会接管 BLE 进入编辑态；改完点「写入键盘」写入配置，点「返回」退出编辑。
                """)
        }
    }

    private func hotspotRow(_ icon: String, _ title: String, _ desc: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .frame(width: 22)
                .foregroundStyle(.tint)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(desc).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }
}

private struct PhysicalSwitchTopicView: View {
    @ObservedObject var bleManager: AhaKeyBLEManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HelpTitle(
                icon: "switch.2",
                title: "实体拨杆",
                subtitle: "这里仅显示键盘上报的档位"
            )

            HelpSection(title: "两档分别管什么", body: """
                • 自动批准绑定：Hook 拦截每次工具调用 / 命令请求时直接放行
                • 手动批准绑定：Hook 把决定交回终端，由你手动按 Key2/Key3 通过或拒绝
                """)

            HelpNote("info.circle", tint: .blue, body: "请使用键盘上的实体拨杆切换档位。点画布中的拨杆只打开说明，不会改变批准行为。")

            VStack(alignment: .leading, spacing: 8) {
                Text(NSLocalizedString("现状一览", comment: "")).font(.subheadline.weight(.medium))
                stateRow("键盘上报档位", (bleManager.isConnected ? bleManager.switchState : bleManager.agentSwitchState).map(String.init) ?? "未知")
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }

    private func stateRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.callout.monospaced())
        }
    }
}

private struct OLEDTopicView: View {
    let studioDraft: AhaKeyStudioDraft
    @ObservedObject var bleManager: AhaKeyBLEManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HelpTitle(
                icon: "play.tv",
                title: NSLocalizedString("LCD 屏幕", comment: ""),
                subtitle: NSLocalizedString("0.96\" IPS · 160×80 · RGB565 · 内置 16 Mbit Flash 存帧", comment: "")
            )

            HelpSection(title: "默认动图（连接即自动同步）", body: """
                Mode 1 → claude_0.gif（出厂内置）
                Mode 2 → cursor.gif
                Mode 3 → codex.gif
                Mode 4 → 预留/自定义

                首次连接键盘且发现某个 Mode 的 flash slot 为空时，主 App 会自动把对应 bundle GIF 推到键盘上。
                """)

            HelpSection(title: "替换成自己的 GIF", body: """
                1. 画布点 LCD 屏幕 → Inspector 显示「修改」
                2. 点「修改」进入编辑态（接管 BLE）
                3. 选择你的 .gif（推荐 ≤200 帧、≤2MB），可先在虚拟屏幕里预览
                4. 确认后点底部「写入键盘」统一写入设备
                """)

            HelpSection(title: "LCD 角标的含义", body: """
                • 绿色「✓ 已上传 N 帧」：键盘 flash 真有 N 帧（你或自动同步推的）
                • 灰色「未上传」：键盘 flash 空，正显示固件默认或留空
                • 没有徽章：还没自占 BLE 查到（点过一次「修改」就有了）
                """)

            VStack(alignment: .leading, spacing: 6) {
                Text(NSLocalizedString("现在键盘 flash 各 Mode 状态", comment: "")).font(.subheadline.weight(.medium))
                ForEach(AhaKeyModeSlot.allCases) { mode in
                    HStack {
                        Text(mode.title + " · " + mode.name).font(.callout)
                        Spacer()
                        if let s = bleManager.keyboardPictureStates[mode.rawValue] {
                            if s.frameCount > 0 {
                                Label("\(s.frameCount) 帧", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                    .font(.callout)
                            } else {
                                Label("空", systemImage: "tray").foregroundStyle(.secondary).font(.callout)
                            }
                        } else {
                            Text("尚未查询").font(.callout).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))

            HelpNote("info.circle.fill", tint: .blue, body: "切换 Mode 时 LCD 会先闪一下当前按键 description 文本（机械感效果），约 1 秒后回到该 Mode 的动图。")
        }
    }
}

private struct LightBarTopicView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HelpTitle(
                icon: "rainbow",
                title: NSLocalizedString("灯条颜色", comment: ""),
                subtitle: NSLocalizedString("8 颗 WS2812B，颜色由固件 update_claude_ws2812() 决定，1:1 还原在画布上", comment: "")
            )

            HelpSection(title: NSLocalizedString("颜色对照表", comment: ""), body: NSLocalizedString("下面是 Mode 1（Claude）下，固件按 IDE state 的实际行为：", comment: ""))

            VStack(alignment: .leading, spacing: 8) {
                HelpSwatch(
                    color: Color(red: 240/255, green: 32/255, blue: 41/255),
                    label: NSLocalizedString("0xF02029 (红)", comment: ""),
                    detail: "SessionStart / Stop / PostToolUse / PermissionRequest / UserPromptSubmit"
                )
                HelpSwatch(
                    color: Color(red: 32/255, green: 80/255, blue: 255/255),
                    label: NSLocalizedString("0x2050FF (蓝)", comment: ""),
                    detail: NSLocalizedString("PreToolUse — 工具开始执行（manual 档专属）", comment: "")
                )
                HelpSwatch(
                    color: Color.gray.opacity(0.3),
                    label: NSLocalizedString("OFF (熄灭)", comment: ""),
                    detail: NSLocalizedString("SessionEnd — Claude 会话结束", comment: "")
                )
            }

            HelpSection(title: "Auto 档的彩虹覆盖", body: """
                当拨杆 = auto (switchState=0) 时，固件把部分 state 强制改成彩虹效果：
                • PreToolUse / PermissionRequest → 整条彩虹波浪
                • PostToolUse / UserPromptSubmit → 单点彩虹流水
                这就是你看到「Cursor 一跑灯条变彩虹」的原因——是 auto 档的视觉提示，不是 Cursor 专属。
                """)

            HelpNote("exclamationmark.triangle.fill", tint: .orange, body: NSLocalizedString("Mode 1 / Mode 2 时，固件的 update_claude_ws2812() 直接 return，**灯条不再随 IDE state 变**，会停在上一次设定的颜色上。这是固件设计，不是 bug。", comment: ""))
        }
    }
}

private struct VoiceTopicView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HelpTitle(
                icon: "mic.circle",
                title: NSLocalizedString("语音输入", comment: ""),
                subtitle: NSLocalizedString("macOS 原生语音走 F18；Fn / Globe 触发走 F19", comment: "")
            )

            HelpSection(title: "几种预设的差别", body: """
                • macOS 原生转写：在地化语言识别，识别完 ⌘V 写回光标。适合任何输入框
                • Fn/Globe：用于 Typeless、微信语音、豆包输入法，在对应软件内把快捷键设为 Fn/Globe
                • 自定义快捷键：只写入键盘，不接管为固定语音预设
                • AhaType：先识别再优化提示词（需登录）
                """)

            HelpSection(title: "短按 vs 长按", body: """
                • 短按（Toggle）：第一次按开始，第二次按结束 — 适合长段话
                • 长按（Hold-to-speak）：按住时录音，松开停 — 适合微信、豆包等需要"按住"的输入法

                两种模式在 Key 1 Inspector 的「触发方式」Tab 里切换。
                """)

            HelpNote("hand.raised.fill", tint: .red, body: NSLocalizedString("麦克风 + 输入监控 + 辅助功能三个权限都得给。打开「权限诊断」可以一键跳到系统设置对应页。", comment: ""))
        }
    }
}

private struct DiagnosticsTopicView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HelpTitle(
                icon: "stethoscope",
                title: NSLocalizedString("权限诊断", comment: ""),
                subtitle: NSLocalizedString("点底栏的「权限诊断」按钮打开（不是这里的页面）", comment: "")
            )

            HelpSection(title: "权限清单", body: """
                • 蓝牙：连接键盘必须
                • 麦克风：苹果原生转写、AhaType、按住说话所有语音功能都需要
                • 输入监控：捕获语音键的按下/松开事件
                • 辅助功能：模拟键盘按键（用于 ⌘V 写回文本、注入 Fn/Globe 等）
                • 语音识别：苹果原生转写
                • Siri 与听写（macOS 13+）：原生转写依赖项
                """)

            HelpSection(title: "Agent 健康检查", body: """
                打开「权限诊断」可以看到 Agent 自检结果：
                • LaunchAgent 已注册：login item 装好
                • 进程在跑：launchd 拉起了 ahakeyconfig-agent
                • Hook 已配置：Claude/Cursor/Codex/Kimi 的 .json / settings 都加好了 ahakey-hook 引用
                """)

            HelpSection(title: NSLocalizedString("转写测试在哪", comment: ""), body: NSLocalizedString("权限诊断弹窗里。可以不连键盘就验证 macOS 原生转写是否能识别。如果转写失败，多半是麦克风权限或没装语言模型（系统设置 → Siri 与听写 → 听写语言）。", comment: ""))
        }
    }
}

private struct FAQTopicView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HelpTitle(
                icon: "questionmark.bubble",
                title: NSLocalizedString("常见问题", comment: ""),
                subtitle: NSLocalizedString("如果下面没你的问题，可以提 issue 到 GitHub 仓库", comment: "")
            )

            faq(
                q: "Hook 拦不住，AI 还是会停下来问我",
                a: """
                按这顺序排查：
                1. Agent 在跑吗？打开「权限诊断」看
                2. Agent 是否占着蓝牙？画布顶部应显示已连接，且不在编辑态
                3. 实体拨杆在 auto 档？看顶部状态栏；不是的话拨动实体拨杆，画布仅展示状态
                4. IDE 的 Hook 文件配了吗？「权限诊断」会列出 Claude/Cursor/Codex/Kimi 各自的 Hook 安装状态
                5. 装完后是否重启过 IDE？尤其 Kimi 安装/升级后必须完全关闭再重开
                """
            )

            faq(
                q: NSLocalizedString("画布上灯条不变色", comment: ""),
                a: """
                • 检查右上角是否「已连接」
                • 切到正在用的 Mode
                • 触发一次工具调用让 Hook 真的发 0x90 给键盘
                • 如果是手动批准档 + Mode 1：preToolUse 是蓝、其他状态是红
                """
            )

            faq(
                q: NSLocalizedString("LCD 自动同步没触发", comment: ""),
                a: """
                自动同步只在主 App 自占 BLE 时才查图片元信息。流程：
                1. 至少点一次「修改」让主 App 接管 BLE
                2. 四个 Mode 的 0x83 查询完成后才会触发
                3. 只对 flash 为空（picLength=0）的 Mode 生效
                4. 如果你曾经手动改过 Inspector 里的「上传 GIF」路径，自动同步会跳过那个 Mode（不覆盖你的选择）
                """
            )

            faq(
                q: NSLocalizedString("拨杆我点了，但键盘灯效没切", comment: ""),
                a: """
                最新固件中 0x91 已用于灯效预览。批准档位只由实体拨杆决定，客户端不会写入键盘 sw_state。
                """
            )

            faq(
                q: NSLocalizedString("OTA 升级有吗？", comment: ""),
                a: NSLocalizedString("打开顶部“更多”菜单：选择“检查更新”查看客户端新版本并下载安装包；选择“固件升级”查看固件升级入口与 USB ISP 操作说明。当前固件仍通过 USB ISP 升级。", comment: "")
            )
        }
    }

    private func faq(q: String, a: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "questionmark.circle.fill")
                    .foregroundStyle(.tint)
                    .padding(.top, 1)
                Text(q).font(.callout.weight(.medium))
            }
            Text(a)
                .font(.callout)
                .foregroundStyle(.primary)
                .padding(.leading, 26)
                .fixedSize(horizontal: false, vertical: true)
            Divider().padding(.leading, 26).padding(.top, 4)
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Current-component ordinary-key transactions
private extension AhaKeyStudioView {
    var inlineCurrentK1Route: K1OutputRoute? { inlineKeyTarget?.index == 0 ? inlineKeyFact?.k1Route : nil }

    var inlineKeyIsEditable: Bool {
        guard let fact = inlineKeyFact, let target = inlineKeyTarget,
              fact.value.mode == target.mode, fact.value.keyIndex == target.index else { return false }
        if let route = fact.k1Route, target.index == 0 {
            return StudioK1VoiceProposal.importing(route: route, actual: fact.value,
                configuration: voiceConfiguration, preserving: currentSelectedKey) != nil
        }
        if target.index == 0, inlineVoiceState == nil { return false }
        return StudioKeyWriteProposal.draft(from: fact.value, preserving: currentSelectedKey) != nil
    }

    var inlineKeyControlsDisabled: Bool {
        inlineKeyTarget != nil && (componentBusy || !inlineKeyIsEditable)
    }

    @ViewBuilder
    var inlineKeyStatus: some View {
        if let target = inlineKeyTarget {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if inspectorSession.isBusy {
                        ProgressView().controlSize(.small)
                        Text(NSLocalizedString("处理中…", comment: ""))
                    } else if let route = inlineCurrentK1Route, let fact = inlineKeyFact {
                        Text(String(format: NSLocalizedString("已读取当前设置：%@", comment: ""), StudioK1VoiceProposal.summary(route: route, actual: fact.value)))
                    } else if target.index == 0, currentSelectedKey.voicePreset == .systemDictation,
                              let voiceState = inlineVoiceState {
                        Text(NSLocalizedString(voiceState == 2 ? "已读取当前设置：Consumer（系统听写）" : "未启用 Consumer，当前为普通键绑定", comment: ""))
                    } else if let fact = inlineKeyFact {
                        Text(String(format: NSLocalizedString("已读取当前设置：%@", comment: ""), StudioKeyWriteProposal.actionSummary(fact.value)))
                            .textSelection(.enabled)
                    } else {
                        Text(NSLocalizedString("尚未读取", comment: ""))
                    }
                    Spacer(minLength: 0)
                    Button { readInlineKey(target) } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help(NSLocalizedString("重新读取此键", comment: ""))
                    .accessibilityLabel(NSLocalizedString("重新读取此键", comment: ""))
                    .disabled(inspectorSession.isBusy)
                }
                .font(.caption).foregroundStyle(.secondary)
                if let fact = inlineKeyFact {
                    if !inlineKeyIsEditable {
                        Text(NSLocalizedString("此动作无法在当前编辑器中完整表示，保持只读。", comment: ""))
                            .font(.caption).foregroundStyle(.orange)
                    }
                    if inlineKeyUnconfirmed.contains(inlineKeyReceiptID(fact)) {
                        Text(NSLocalizedString("上次保存未确认，已发出的修改可能生效；请重新读取并核对。", comment: ""))
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                if let inlineKeyMessage { StudioFirmwareSupportMessage(message: inlineKeyMessage) }
                if target.index == 0, inlineK1InitializationNeeded {
                    StudioK1InitializationView(fact: inlineK1InitializationFact,
                        selected: $inlineK1InitializationSelected, busy: inspectorSession.isBusy,
                        modeTitle: { index in modeCustomNames[index] ?? AhaKeyModeSlot(rawValue: index)!.defaultName },
                        read: readInlineK1Initialization)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func inlineKeyReceiptID(_ fact: StudioInlineKeyFact) -> String {
        "\(fact.deviceID):\(fact.value.mode):\(fact.value.keyIndex)"
    }

    func clearInlineKeyEditing() {
        inlineKeyOperationID = UUID()
        inlineKeyReadID = nil
        inlineKeyTask?.cancel()
        inlineKeyTask = nil
        inlineKeyTarget = nil
        inlineKeyFact = nil
        inlineVoiceState = nil
        inlineKeyConflict = nil
        voiceGlobalChange = nil
        inlineKeyMessage = nil
        clearInlineK1Initialization()
    }

    func setInlineDraft(_ key: AhaKeyKeyDraft, target: StudioInlineKeyTarget) {
        guard let mode = AhaKeyModeSlot(rawValue: Int(target.mode)) else { return }
        var draft = studioDraft.draft(for: mode)
        draft.updateKey(key)
        var next = studioDraft
        next.updateMode(draft)
        studioDraft = next
    }

    func readInlineKey(_ target: StudioInlineKeyTarget) {
        guard !inspectorSession.isBusy else { return }
        inlineKeyTask?.cancel()
        clearInlineK1Initialization()
        let ticket = UUID()
        inlineKeyOperationID = ticket
        inlineKeyMessage = nil
        let retainDraft = partIsDirty(selectedPart)
        let original = currentSelectedKey
        let expectedDevice = inlineKeyFact?.deviceID
        if target.index == 0 { inlineVoiceState = nil; inlineKeyFact = nil }
        inlineKeyReadID = ticket
        inlineKeyTask = Task { @MainActor in
            defer { if inlineKeyReadID == ticket { inlineKeyReadID = nil } }
            guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
            do {
                let readback = try await inspectorSession.withConnection(expectedDeviceID: expectedDevice) { context -> (StudioInlineKeyFact, UInt8?)? in
                    do {
                        if target.index == 0 {
                            return try await readInlineK1Fact(mode: target.mode, deviceID: context.deviceID, allowsLegacy: true)
                        }
                        let actual = try await bleManager.readOrdinaryKeyForEditing(mode: target.mode, index: target.index)
                        return (StudioInlineKeyFact(deviceID: context.deviceID, value: actual), nil)
                    } catch OLEDUploadError.unsupportedReadOnlyProfile where bleManager.firmwareCapabilityProfile?.identity == .legacy {
                        // Carry the verified legacy result across lease release, which clears the live profile.
                        return nil
                    }
                }
                guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
                guard let (fact, voiceState) = readback else {
                    legacyComponentEditing = true
                    clearInlineKeyEditing()
                    return
                }
                inlineKeyFact = fact
                inlineVoiceState = voiceState
                if let mode = AhaKeyModeSlot(rawValue: Int(target.mode)),
                   !retainDraft, !keyBaselines.preservesDraft(original, deviceID: fact.deviceID, mode: mode),
                   let imported = importedInlineKey(fact.value, preserving: original, route: fact.k1Route) {
                    setInlineDraft(imported, target: target)
                }
                recordInlineKeyBaseline(fact)
                inlineKeyTask = nil
            } catch {
                guard inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
                if target.index == 0, error as? K1OutputRouteTransaction.Failure == .rejected {
                    inlineK1InitializationNeeded = true
                }
                inlineKeyMessage = KeyboardSettingsFeedback.message(for: error)
                inlineKeyTask = nil
            }
        }
    }

    func saveInlineKey(overwrite: StudioInlineKeyConflict? = nil) {
        if inlineCurrentK1Route != nil { saveInlineK1Voice(overwrite: overwrite); return }
        if inlineKeyTarget?.index == 0 {
            let key = overwrite?.voiceDraft ?? currentSelectedKey
            if key.voicePreset == .systemDictation { confirmExistingConsumer(); return }
            if pendingGlobalVoiceChange || (inlineVoiceState != nil && inlineVoiceState != 3 && inlineVoiceState != 4) {
                requestGlobalVoiceChange(overwrite: overwrite); return
            }
        }
        guard !inspectorSession.isBusy, let target = inlineKeyTarget,
              let baselineFact = inlineKeyFact, let mode = AhaKeyModeSlot(rawValue: Int(target.mode)) else { return }
        let submittedKey: AhaKeyKeyDraft
        let desired: OrdinaryKeyReadback
        do {
            let draft = overwrite?.voiceDraft ?? currentSelectedKey
            submittedKey = target.index == 0 ? try voiceConfiguration.preparing(draft, mode: mode) : draft
            desired = try overwrite?.desired ?? StudioKeyWriteProposal.make(key: submittedKey, mode: mode)
            if target.index == 0, overwrite == nil { setInlineDraft(submittedKey, target: target) }
        }
        catch { inlineKeyMessage = error.localizedDescription; return }
        let expected = overwrite?.actual ?? baselineFact.value
        let deviceID = overwrite?.deviceID ?? baselineFact.deviceID
        guard desired.mode == target.mode, desired.keyIndex == target.index,
              expected.mode == target.mode, expected.keyIndex == target.index else { return }
        inlineKeyTask?.cancel()
        let ticket = UUID()
        inlineKeyOperationID = ticket
        inlineKeyMessage = nil
        inlineKeyTask = Task { @MainActor in
            guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
            var attemptedWrite = false
            do {
                let result = try await StudioInlineKeySave.run(session: inspectorSession,
                    baseline: .init(deviceID: deviceID, value: expected), desired: desired,
                    read: { mode, index in try await bleManager.readOrdinaryKeyForEditing(mode: mode, index: index) },
                    save: { actual, target, generation in
                        try await bleManager.setOrdinaryKeyConfirmed(baseline: actual, target: target, expectedGeneration: generation)
                    }, writeStarted: { attemptedWrite = true }, validate: {
                        if target.index == 0 {
                            inlineVoiceState = try await bleManager.readVoiceOnboardingState()
                            guard inlineVoiceState == 3 || inlineVoiceState == 4 else {
                                throw ConfirmedOrdinaryKeySetting.Failure.voicePresetOwnsKey
                            }
                            try checkInlineVoiceReady(submittedKey)
                        }
                    })
                guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else {
                    if attemptedWrite { inlineKeyUnconfirmed.insert("\(deviceID):\(target.mode):\(target.index)") }
                    return
                }
                switch result {
                case .conflict(var conflict):
                    if target.index == 0 { conflict.voiceDraft = submittedKey }
                    inlineKeyConflict = conflict
                case .readOnly(let fact):
                    inlineKeyFact = fact
                    inlineKeyMessage = NSLocalizedString("此动作无法在当前编辑器中完整表示，保持只读。", comment: "")
                case .unchanged(let fact):
                    if target.index == 0 { try commitInlineVoice(submittedKey, mode: mode, actual: fact.value) }
                    inlineKeyFact = fact
                    inlineKeyMessage = NSLocalizedString(target.index == 0
                        ? "当前模式语音方案已启用，键位本次未写入；此前未确认的保存记录仍保留。"
                        : "草稿与读回值一致，本次未写入；此前未确认的保存记录仍保留。", comment: "")
                    if !inlineKeyUnconfirmed.contains(inlineKeyReceiptID(fact)) {
                        writeOutcome = .init(succeeded: true, message: NSLocalizedString("当前配置已核对并生效。", comment: ""), wrote: false)
                    }
                case .saved(let fact):
                    if target.index == 0 { try commitInlineVoice(submittedKey, mode: mode, actual: fact.value) }
                    inlineKeyFact = fact
                    inlineKeyUnconfirmed.remove(inlineKeyReceiptID(fact))
                    if target.index != 0 {
                        lastSyncedDraft = StudioKeyWriteProposal.reconcile(baseline: lastSyncedDraft, current: studioDraft, actual: fact.value)
                    }
                    inlineKeyMessage = NSLocalizedString("此键改动已保存并读回一致；断电保持性尚未验证。", comment: "")
                    syncStatusMessage = target.title + " · " + NSLocalizedString("已保存并读回一致", comment: "")
                    writeOutcome = .init(succeeded: true, message: target.title + " · " + NSLocalizedString("当前按键已写入键盘。", comment: ""))
                }
                if let fact = inlineKeyFact { recordInlineKeyBaseline(fact) }
                inlineKeyTask = nil
            } catch {
                let failure = error as? ConfirmedOrdinaryKeySetting.Failure
                if attemptedWrite && failure != .invalidValue && failure != .changedSinceRead && failure != .voicePresetOwnsKey {
                    inlineKeyUnconfirmed.insert("\(deviceID):\(target.mode):\(target.index)")
                }
                guard inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
                if target.index == 0 { reportVoiceFailure(error) }
                else { inlineKeyMessage = KeyboardSettingsFeedback.message(for: error) }
                inlineKeyTask = nil
            }
        }
    }

    func adoptInlineKeyConflict(_ conflict: StudioInlineKeyConflict) {
        guard let target = inlineKeyTarget, target.mode == conflict.actual.mode,
              target.index == conflict.actual.keyIndex,
              let imported = importedInlineKey(conflict.actual, preserving: currentSelectedKey, route: conflict.k1Route) else {
            inlineKeyMessage = NSLocalizedString("此动作无法在当前编辑器中完整表示，保持只读。", comment: "")
            return
        }
        inlineKeyFact = .init(deviceID: conflict.deviceID, value: conflict.actual, k1Route: conflict.k1Route)
        setInlineDraft(imported, target: target)
        if let fact = inlineKeyFact { recordInlineKeyBaseline(fact) }
        inlineKeyMessage = NSLocalizedString("已采用这次读回值，未写入键盘。", comment: "")
    }
}

// MARK: - Confirmed host voice configuration
private extension AhaKeyStudioView {
    var selectedVoicePolicy: VoiceProcessingPolicy {
        currentSelectedKey.voiceProcessingPolicy ?? voiceConfiguration.key(for: selectedMode).voiceProcessingPolicy ?? .legacy()
    }

    func voicePolicyBinding<Value>(_ path: WritableKeyPath<VoiceProcessingPolicy, Value>) -> Binding<Value> {
        Binding(get: { selectedVoicePolicy[keyPath: path] }, set: { value in
            var policy = selectedVoicePolicy
            policy[keyPath: path] = value
            updateSelectedKey { $0.voiceProcessingPolicy = policy }
        })
    }

    func importedInlineKey(_ actual: OrdinaryKeyReadback, preserving original: AhaKeyKeyDraft, route: K1OutputRoute? = nil) -> AhaKeyKeyDraft? {
        if let route { return StudioK1VoiceProposal.importing(route: route, actual: actual, configuration: voiceConfiguration, preserving: original) }
        return voiceConfiguration.importing(actual, preserving: original)
    }

    func recordInlineKeyBaseline(_ fact: StudioInlineKeyFact) {
        guard let mode = AhaKeyModeSlot(rawValue: Int(fact.value.mode)),
              let role = AhaKeyKeyRole(rawValue: Int(fact.value.keyIndex)) else { return }
        if baselineDeviceID != fact.deviceID {
            lastSyncedDraft = keyBaselines.overlay(on: studioDraft, deviceID: fact.deviceID)
            baselineDeviceID = fact.deviceID
        }
        let current = studioDraft.draft(for: mode).key(for: role)
        let reference = role == .voice ? voiceConfiguration.key(for: mode) : current
        guard let imported = importedInlineKey(fact.value, preserving: reference, route: fact.k1Route) else { return }
        // Retain macro UI IDs when the actual wire action already matches.
        let observed = role != .voice && (try? StudioKeyWriteProposal.make(key: current, mode: mode)) == fact.value
            ? current : imported
        var baseline = lastSyncedDraft.draft(for: mode)
        baseline.updateKey(observed); lastSyncedDraft.updateMode(baseline)
        keyBaselines.observe(observed, deviceID: fact.deviceID, mode: mode)
        keyBaselines.save()
    }

    func reconcileInlineReadback(_ actual: OrdinaryKeyReadback) {
        lastSyncedDraft = StudioVoiceConfiguration.reconcileHardware(baseline: lastSyncedDraft, current: studioDraft, actual: actual)
    }

    func checkInlineVoiceReady(_ key: AhaKeyKeyDraft) throws {
        if let setup = voiceCloudSetupRequired(for: key) { throw setup }
        guard !nativeSpeech.isRecording, !nativeSpeech.isStartingRecording else { throw ConfirmedVoiceHandoff.Failure.hostNotReady }
        guard key.voicePreset != .custom else { return }
        guard voiceRelay.inputMonitoringGranted, voiceRelay.accessibilityGranted, voiceRelay.isListening else {
            throw ConfirmedVoiceHandoff.Failure.hostNotReady
        }
        if (key.voicePreset ?? .custom).usesAppTranscription {
            guard nativeSpeech.microphoneGranted, nativeSpeech.speechRecognitionGranted,
                  nativeSpeech.siriEnabled, nativeSpeech.dictationEnabled else {
                throw ConfirmedVoiceHandoff.Failure.hostNotReady
            }
            let policy = key.voiceProcessingPolicy ?? .legacy()
            if ahaType.isEnabled && (policy.shortPressAhaType || policy.longPressAhaType), !ahaType.hasConfiguredCloudToken {
                throw VoiceHandoffHost.Failure.cloudNotConfigured
            }
        }
    }

    func commitInlineVoice(_ key: AhaKeyKeyDraft, mode: AhaKeyModeSlot, actual: OrdinaryKeyReadback) throws {
        let applied = try voiceConfiguration.committing(key: key, mode: mode, actual: actual)
        try StudioVoiceConfigurationStore.save(applied)
        voiceConfiguration = applied
        voiceConfigurationError = nil
        var baseline = lastSyncedDraft.draft(for: mode)
        baseline.updateKey(applied.key(for: mode))
        lastSyncedDraft.updateMode(baseline)
    }
}

// MARK: - CP2.6 per-mode Voice route
private extension AhaKeyStudioView {
    func inlineConflictSummary(_ conflict: StudioInlineKeyConflict, desired: Bool) -> String {
        let value = desired ? conflict.desired : conflict.actual
        if let route = desired ? conflict.desiredK1Route : conflict.k1Route {
            return StudioK1VoiceProposal.summary(route: route, actual: value)
        }
        return StudioKeyWriteProposal.summary(value)
    }

    func readInlineK1Fact(mode: UInt8, deviceID: String, allowsLegacy: Bool) async throws -> (StudioInlineKeyFact, UInt8?) {
        guard mode < 4 else { throw K1OutputRouteTransaction.Failure.invalidTarget }
        let route: K1OutputRoute?
        do { route = try await bleManager.readK1RoutesForEditing().routes[Int(mode)] }
        catch K1OutputRouteTransaction.Failure.unsupported where allowsLegacy { route = nil }
        let actual = try await bleManager.readOrdinaryKeyForEditing(mode: mode, index: 0)
        if let route {
            guard StudioK1VoiceProposal.projection(route, mode: mode, description: actual.description) == actual else {
                throw K1OutputRouteTransaction.Failure.verificationMismatch
            }
            return (.init(deviceID: deviceID, value: actual, k1Route: route), nil)
        }
        return (.init(deviceID: deviceID, value: actual), try await bleManager.readVoiceOnboardingState())
    }

    func checkInlineK1Ready(_ key: AhaKeyKeyDraft) throws {
        if key.voicePreset == .systemDictation {
            guard !nativeSpeech.isRecording, !nativeSpeech.isStartingRecording else { throw ConfirmedVoiceHandoff.Failure.hostNotReady }
        } else { try checkInlineVoiceReady(key) }
    }

    func saveInlineK1Voice(overwrite: StudioInlineKeyConflict?) {
        guard !inspectorSession.isBusy, let target = inlineKeyTarget, target.index == 0,
              let old = inlineKeyFact, let route = overwrite?.k1Route ?? old.k1Route,
              let mode = AhaKeyModeSlot(rawValue: Int(target.mode)) else { return }
        let submitted: AhaKeyKeyDraft
        do {
            submitted = try voiceConfiguration.preparing(overwrite?.voiceDraft ?? currentSelectedKey, mode: mode)
            _ = try StudioK1VoiceProposal.route(for: submitted)
            _ = try StudioK1VoiceProposal.description(for: submitted)
            try checkInlineK1Ready(submitted)
        } catch { reportVoiceFailure(error); return }
        let baseline = StudioInlineKeyFact(deviceID: overwrite?.deviceID ?? old.deviceID,
            value: overwrite?.actual ?? old.value, k1Route: route)
        guard baseline.value.mode == target.mode, baseline.value.keyIndex == 0 else { return }
        setInlineDraft(submitted, target: target)
        inlineKeyTask?.cancel()
        let ticket = UUID(); inlineKeyOperationID = ticket; inlineKeyMessage = nil
        inlineKeyTask = Task { @MainActor in
            guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
            var wrote = false
            do {
                let result = try await StudioK1VoiceSave.run(session: inspectorSession, baseline: baseline,
                    key: submitted, configuration: voiceConfiguration,
                    read: { mode in try await readInlineK1Fact(mode: mode, deviceID: baseline.deviceID, allowsLegacy: false).0 },
                    saveDescription: { actual, description, generation in
                        let expected = OrdinaryKeyReadback(mode: actual.mode, keyIndex: 0, actionType: actual.actionType,
                            action: actual.action, description: description)
                        let confirmed = try await bleManager.setOrdinaryKeyConfirmed(baseline: actual, target: expected, expectedGeneration: generation)
                        guard confirmed == expected else { throw K1OutputRouteTransaction.Failure.verificationMismatch }
                    }, saveRoute: { actual, desired, generation in
                        _ = try await bleManager.setK1RouteConfirmed(mode: target.mode, baseline: actual, target: desired,
                            expectedGeneration: generation, prepareHost: { try checkInlineK1Ready(submitted) }, writeStarted: { wrote = true })
                    }, checkHostReady: { try checkInlineK1Ready(submitted) }, prepareHost: {
                        guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else { throw CancellationError() }
                        let desired = try StudioK1VoiceProposal.route(for: submitted)
                        let projection = StudioK1VoiceProposal.projection(desired, mode: target.mode,
                            description: try StudioK1VoiceProposal.description(for: submitted))
                        let prepared = try voiceConfiguration.committingK1(key: submitted, mode: mode, route: desired, actual: projection)
                        try StudioVoiceConfigurationStore.save(prepared)
                        voiceConfiguration = prepared
                        voiceRelay.updateRoutes(from: prepared.routeDraft)
                        guard voiceRelay.hasPreparedRoutes(for: prepared.routeDraft) else { throw ConfirmedVoiceHandoff.Failure.hostNotReady }
                    }, writeStarted: { wrote = true })
                guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else {
                    if wrote { inlineKeyUnconfirmed.insert("\(baseline.deviceID):\(target.mode):0") }; return
                }
                switch result {
                case .conflict(let conflict): inlineKeyConflict = conflict
                case .readOnly(let fact):
                    inlineKeyFact = fact
                    inlineKeyMessage = NSLocalizedString("此动作无法在当前编辑器中完整表示，保持只读。", comment: "")
                case .saved(let fact), .unchanged(let fact):
                    guard let actualRoute = fact.k1Route else { throw K1OutputRouteTransaction.Failure.invalidReply }
                    let applied = try voiceConfiguration.committingK1(key: submitted, mode: mode, route: actualRoute, actual: fact.value)
                    try StudioVoiceConfigurationStore.save(applied)
                    voiceConfiguration = applied; voiceConfigurationError = nil
                    inlineKeyFact = fact
                    var confirmedMode = lastSyncedDraft.draft(for: mode)
                    confirmedMode.updateKey(applied.key(for: mode)); lastSyncedDraft.updateMode(confirmedMode)
                    recordInlineKeyBaseline(fact)
                    if case .saved = result { inlineKeyUnconfirmed.remove(inlineKeyReceiptID(fact)) }
                    let message = NSLocalizedString("当前模式语音设置已确认生效，其他模式未修改。", comment: "")
                    inlineKeyMessage = message
                    if !inlineKeyUnconfirmed.contains(inlineKeyReceiptID(fact)) {
                        writeOutcome = .init(succeeded: true, message: message, wrote: wrote)
                    }
                }
            } catch {
                if wrote { inlineKeyUnconfirmed.insert("\(baseline.deviceID):\(target.mode):0") }
                if inlineKeyOperationID == ticket { reportVoiceFailure(error) }
            }
            if inlineKeyOperationID == ticket { inlineKeyTask = nil }
        }
    }
}

// MARK: - Legacy global Consumer exit, selected-mode binding only
private extension AhaKeyStudioView {
    var inlineKeyCanSave: Bool {
        inlineKeyIsEditable && !(inlineCurrentK1Route == nil && inlineKeyTarget?.index == 0 && currentSelectedKey.voicePreset == .systemDictation && inlineVoiceState != 2)
    }

    var customVoiceTriggerBinding: Binding<Bool> {
        Binding(get: { [.typeless, .wechat, .doubao].contains(currentSelectedKey.voicePreset ?? .custom) }, set: { useFn in
            updateSelectedKey { key in
                key.voicePreset = useFn ? .typeless : .custom
                key.shortcut = useFn ? VoicePreset.typeless.defaultBinding : ShortcutBinding()
                key.macro = []
            }
        })
    }

    func globalVoiceWarning(_ request: StudioVoiceGlobalChange) -> String {
        let scope = request.exitsGlobalPreset
            ? NSLocalizedString("请先松开语音键并结束正在进行的语音输入。退出 Consumer 将对全部模式生效；仅修改当前模式键位，其他模式改发各自原有普通键位，可能不再触发语音。当前固件不能从客户端一键恢复 Consumer。", comment: "")
            : NSLocalizedString("核对上次未确认的切换；仅修改当前模式的语音键，其他模式键位不变。", comment: "")
        let values = request.baseline.keys.filter { $0.mode != request.target.mode }.map {
            "Mode \($0.mode + 1)：" + String(StudioKeyWriteProposal.actionSummary($0).prefix(100))
        }.joined(separator: "\n")
        let selected = String(format: NSLocalizedString("当前模式：%@，快捷键：%@", comment: ""),
            request.key.voicePreset?.title ?? "", StudioKeyWriteProposal.actionSummary(request.target))
        return scope + "\n\n" + selected + "\n" + values
    }

    func reportVoiceFailure(_ error: Error) {
        if let setup = error as? VoiceHandoffHost.Failure {
            voiceCloudSetupNotice = setup
        } else {
            inlineKeyMessage = KeyboardSettingsFeedback.message(for: error)
        }
    }

    func requestGlobalVoiceChange(overwrite: StudioInlineKeyConflict?) {
        guard !inspectorSession.isBusy, let target = inlineKeyTarget, target.index == 0,
              let fact = inlineKeyFact, let mode = AhaKeyModeSlot(rawValue: Int(target.mode)) else { return }
        let submitted: AhaKeyKeyDraft
        let desired: OrdinaryKeyReadback
        do {
            submitted = try voiceConfiguration.preparing(overwrite?.voiceDraft ?? currentSelectedKey, mode: mode)
            desired = try StudioKeyWriteProposal.make(key: submitted, mode: mode)
            try checkInlineVoiceReady(submitted)
        } catch { reportVoiceFailure(error); return }
        let expected = overwrite?.actual ?? fact.value
        let device = overwrite?.deviceID ?? fact.deviceID
        let ticket = UUID(); inlineKeyOperationID = ticket
        inlineKeyMessage = nil
        inlineKeyReadID = ticket
        inlineKeyTask = Task { @MainActor in
            defer { if inlineKeyReadID == ticket { inlineKeyReadID = nil } }
            guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
            do {
                let snapshot = try await inspectorSession.withConnection(expectedDeviceID: device) { _ in
                    try await bleManager.readVoiceHandoffForEditing()
                }
                guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
                inlineVoiceState = snapshot.onboardingState
                let actual = snapshot.keys[Int(target.mode)]
                guard StudioKeyWriteProposal.draft(from: actual, preserving: submitted) != nil else {
                    inlineKeyFact = .init(deviceID: device, value: actual)
                    inlineKeyMessage = NSLocalizedString("此动作无法在当前编辑器中完整表示，保持只读。", comment: "")
                    inlineKeyTask = nil; return
                }
                guard actual == expected else {
                    var conflict = StudioInlineKeyConflict(deviceID: device, actual: actual, desired: desired)
                    conflict.voiceDraft = submitted; inlineKeyConflict = conflict
                    inlineKeyTask = nil; return
                }
                setInlineDraft(submitted, target: target)
                voiceGlobalChange = .init(deviceID: device, operationID: ticket, baseline: snapshot, key: submitted, target: desired)
            } catch { if inlineKeyOperationID == ticket { reportVoiceFailure(error) } }
            if inlineKeyOperationID == ticket { inlineKeyTask = nil }
        }
    }

    func applyGlobalVoiceChange(_ request: StudioVoiceGlobalChange) {
        guard !inspectorSession.isBusy, inlineKeyOperationID == request.operationID,
              let target = inlineKeyTarget, target.mode == request.target.mode, target.index == 0,
              let mode = AhaKeyModeSlot(rawValue: Int(target.mode)) else { return }
        let untouchedModes = AhaKeyModeSlot.allCases.filter {
            $0 != mode && studioDraft.draft(for: $0).key(for: .voice) == voiceConfiguration.key(for: $0)
        }
        let ticket = UUID(); inlineKeyOperationID = ticket
        inlineKeyMessage = nil
        inlineKeyTask = Task { @MainActor in
            guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
            var wrote = false
            do {
                let actual = try await inspectorSession.withConnection(expectedDeviceID: request.deviceID) { context in
                    try VoiceHandoffHost.backup(request.baseline)
                    return try await bleManager.changeVoiceModeConfirmed(baseline: request.baseline, target: request.target,
                        expectedGeneration: context.generation,
                        checkHostReady: { try checkInlineVoiceReady(request.key) }, prepareHost: {
                            var keys = request.baseline.keys; keys[Int(request.target.mode)] = request.target
                            let prepared = try voiceConfiguration.afterGlobalExit(key: request.key, mode: mode,
                                actual: .init(onboardingState: 3, keys: keys))
                            pendingGlobalVoiceChange = true
                            try StudioVoiceConfigurationStore.save(prepared)
                            voiceConfiguration = prepared
                            voiceRelay.updateRoutes(from: prepared.routeDraft)
                            guard voiceRelay.hasPreparedRoutes(for: prepared.routeDraft) else {
                                throw ConfirmedVoiceHandoff.Failure.hostNotReady
                            }
                        }, writeStarted: { wrote = true })
                }
                guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else {
                    if wrote { inlineKeyUnconfirmed.insert("\(request.deviceID):\(target.mode):0") }
                    return
                }
                let confirmed = try voiceConfiguration.afterGlobalExit(key: request.key, mode: mode, actual: actual)
                try StudioVoiceConfigurationStore.save(confirmed)
                voiceConfiguration = confirmed
                pendingGlobalVoiceChange = false
                voiceConfigurationError = nil
                inlineVoiceState = actual.onboardingState
                inlineKeyFact = .init(deviceID: request.deviceID, value: actual.keys[mode.rawValue])
                lastSyncedDraft = confirmed.overlay(on: lastSyncedDraft)
                for value in actual.keys {
                    recordInlineKeyBaseline(.init(deviceID: request.deviceID, value: value))
                }
                for slot in untouchedModes {
                    setInlineDraft(confirmed.key(for: slot), target: .init(mode: UInt8(slot.rawValue), index: 0))
                }
                inlineKeyUnconfirmed.remove("\(request.deviceID):\(target.mode):0")
                inlineKeyMessage = NSLocalizedString("已核对：全局退出 Consumer，仅当前模式键位改变；其他模式保留原普通键位。", comment: "")
                writeOutcome = .init(succeeded: true, message: NSLocalizedString("当前语音设置已确认生效。", comment: ""), wrote: wrote)
            } catch {
                if wrote { inlineKeyUnconfirmed.insert("\(request.deviceID):\(target.mode):0") }
                if inlineKeyOperationID == ticket { reportVoiceFailure(error) }
            }
            if inlineKeyOperationID == ticket { inlineKeyTask = nil }
        }
    }

    func confirmExistingConsumer() {
        guard !inspectorSession.isBusy, let target = inlineKeyTarget, target.index == 0,
              let fact = inlineKeyFact else { return }
        let cleanModes = AhaKeyModeSlot.allCases.filter {
            studioDraft.draft(for: $0).key(for: .voice) == voiceConfiguration.key(for: $0)
        }
        let ticket = UUID(); inlineKeyOperationID = ticket
        inlineKeyReadID = ticket
        inlineKeyTask = Task { @MainActor in
            defer { if inlineKeyReadID == ticket { inlineKeyReadID = nil } }
            guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
            do {
                let actual = try await inspectorSession.withConnection(expectedDeviceID: fact.deviceID) { _ in
                    try await bleManager.readVoiceHandoffForEditing()
                }
                guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
                let confirmed = try voiceConfiguration.confirmingConsumer(actual)
                try StudioVoiceConfigurationStore.save(confirmed)
                voiceConfiguration = confirmed
                pendingGlobalVoiceChange = false
                voiceConfigurationError = nil
                lastSyncedDraft = confirmed.overlay(on: lastSyncedDraft)
                for value in actual.keys {
                    recordInlineKeyBaseline(.init(deviceID: fact.deviceID, value: value))
                }
                for slot in cleanModes { setInlineDraft(confirmed.key(for: slot), target: .init(mode: UInt8(slot.rawValue), index: 0)) }
                inlineVoiceState = 2
                inlineKeyFact = .init(deviceID: fact.deviceID, value: actual.keys[Int(target.mode)])
                inlineKeyMessage = NSLocalizedString("已确认键盘当前的系统听写，本次未写入键位或描述。", comment: "")
                writeOutcome = .init(succeeded: true, message: NSLocalizedString("当前系统听写设置已确认。", comment: ""), wrote: false)
            } catch { if inlineKeyOperationID == ticket { reportVoiceFailure(error) } }
            if inlineKeyOperationID == ticket { inlineKeyTask = nil }
        }
    }
}

// MARK: - Explicit four-mode bootstrap for missing/unavailable CP2.6 records
private extension AhaKeyStudioView {
    var canInitializeInlineK1: Bool {
        inlineKeyTarget?.index == 0 && inlineK1InitializationSelected && inlineK1InitializationFact != nil &&
            inlineKeyTask == nil && !componentBusy
    }
    func clearInlineK1Initialization() {
        inlineK1InitializationNeeded = false
        inlineK1InitializationFact = nil
        inlineK1InitializationSelected = false
        confirmsK1Initialization = false
    }
    func readInlineK1Initialization() {
        guard !inspectorSession.isBusy, let target = inlineKeyTarget, target.index == 0 else { return }
        inlineKeyTask?.cancel()
        let expectedDevice = inlineK1InitializationFact?.deviceID ?? inlineKeyFact?.deviceID
        inlineK1InitializationFact = nil; inlineK1InitializationSelected = false
        let ticket = UUID(); inlineKeyOperationID = ticket
        inlineKeyMessage = nil
        inlineKeyReadID = ticket
        inlineKeyTask = Task { @MainActor in
            defer { if inlineKeyReadID == ticket { inlineKeyReadID = nil } }
            guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
            do {
                let fact = try await inspectorSession.withConnection(expectedDeviceID: expectedDevice) { context in
                    StudioK1InitializationFact(deviceID: context.deviceID,
                        preparation: try await bleManager.prepareK1RouteInitialization())
                }
                guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
                inlineK1InitializationFact = fact
                inlineKeyMessage = NSLocalizedString("已读取当前设置：四模式初始化方案，尚未写入键盘。", comment: "")
            } catch {
                guard inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
                inlineKeyMessage = error.localizedDescription
                if let failure = error as? K1RouteInitialization.Failure,
                   failure == .alreadyAvailable || failure == .restoreUnfinished {
                    inlineK1InitializationNeeded = false
                }
            }
            if inlineKeyOperationID == ticket { inlineKeyTask = nil }
        }
    }
    func initializeInlineK1Routes() {
        guard canInitializeInlineK1, let target = inlineKeyTarget, let fact = inlineK1InitializationFact else { return }
        let ticket = UUID(); inlineKeyOperationID = ticket
        inlineK1InitializationSelected = false
        inlineKeyMessage = NSLocalizedString("正在初始化并核对四模式语音路由…", comment: "")
        var attempted = false
        inlineKeyTask = Task { @MainActor in
            guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
            do {
                _ = try await inspectorSession.withConnection(expectedDeviceID: fact.deviceID) { context in
                    try await bleManager.initializeK1RoutesConfirmed(baseline: fact.preparation,
                        userConfirmed: true, expectedGeneration: context.generation, prepareHost: {
                            guard !nativeSpeech.isRecording, !nativeSpeech.isStartingRecording,
                                  !voiceRelay.hasActiveFunctionRelayHold else { throw K1RouteInitialization.Failure.hostBusy }
                        }, writeStarted: { attempted = true })
                }
                guard !Task.isCancelled, inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
                for mode in 0..<4 { inlineKeyUnconfirmed.remove("\(fact.deviceID):\(mode):0") }
                clearInlineK1Initialization()
                inlineKeyFact = nil
                inlineKeyMessage = NSLocalizedString("四模式语音路由已建立并读回一致。按键草稿保留，请重新读取当前模式后编辑。", comment: "")
                writeOutcome = .init(succeeded: true, message: inlineKeyMessage ?? "")
            } catch {
                if attempted {
                    for mode in 0..<4 { inlineKeyUnconfirmed.insert("\(fact.deviceID):\(mode):0") }
                }
                guard inlineKeyOperationID == ticket, inlineKeyTarget == target else { return }
                inlineKeyMessage = error.localizedDescription
                if attempted {
                    inlineK1InitializationFact = nil
                    inlineKeyMessage = (inlineKeyMessage ?? "") + "\n" + NSLocalizedString("请重新读取键盘状态，不要直接重复初始化。", comment: "")
                }
                writeOutcome = .init(succeeded: false, message: inlineKeyMessage ?? "", wrote: attempted)
            }
            if inlineKeyOperationID == ticket { inlineKeyTask = nil }
        }
    }
}
