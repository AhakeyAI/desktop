import SwiftUI

enum UnifiedOnboardingStorage {
    static let completedKey = "AhaKey.UnifiedOnboarding.v2.completed"
    static let micGrantedKey = "AhaKey.UnifiedOnboarding.v2.micPreGranted"
    static let pasteGrantedKey = "AhaKey.UnifiedOnboarding.v2.pastePreGranted"
    static let currentStepKey = "AhaKey.UnifiedOnboarding.v2.currentStep"
}

struct AhaKeyOnboardingPermissionState: Equatable {
    var bluetoothPermissionGranted: Bool
    var bluetoothPoweredOn: Bool
    var bluetoothSetupState: BluetoothSetupState = .checking
    var inputMonitoringGranted: Bool
    var inputMonitoringStatus: String?
    var accessibilityLimited = false
    var accessibilityGranted: Bool
    var microphoneGranted: Bool
    var speechRecognitionGranted: Bool
    var microphoneAuthorizationNeedsRestart: Bool = false
    var speechAuthorizationNeedsRestart: Bool = false
    var siriEnabled: Bool
    var dictationEnabled: Bool
    var voiceSummary: String
    var speechSummary: String
    var isRecording: Bool
    var isStartingRecording: Bool = false
    var transcriptPreview: String
    var lastCommittedText: String
    var speechStatusMessage: String

    var bluetoothReady: Bool {
        bluetoothPermissionGranted && bluetoothPoweredOn
    }

    var backgroundPermissionsGranted: Bool {
        inputMonitoringGranted && accessibilityGranted
    }

    var nativeSpeechPermissionsGranted: Bool {
        microphoneGranted && speechRecognitionGranted && !microphoneAuthorizationNeedsRestart &&
            !speechAuthorizationNeedsRestart && dictationEnabled
    }

    var allPermissionsGranted: Bool {
        bluetoothPermissionGranted && backgroundPermissionsGranted && nativeSpeechPermissionsGranted
    }

    var canTrySpeechInput: Bool {
        microphoneGranted && speechRecognitionGranted &&
            !microphoneAuthorizationNeedsRestart && !speechAuthorizationNeedsRestart
    }

    var dictationActionTitle: String {
        NSLocalizedString(dictationEnabled ? "打开设置" : "申请开启", comment: "")
    }
}

struct AhaKeyOnboardingActions {
    var requestPermissions: () -> Void
    var requestPermission: (AhaKeyOnboardingPermissionKind) -> Void
    var recheckPermissions: () async -> Bool
    var openSystemSettings: () -> Void
    var toggleTryExperience: () -> Void
}

enum AhaKeyOnboardingPermissionKind {
    case bluetooth
    case inputMonitoring
    case accessibility
    case microphone
    case speechRecognition
    case siri
    case dictation
}

struct UnifiedAhaKeyOnboardingView: View {
    var permissionState: AhaKeyOnboardingPermissionState
    var actions: AhaKeyOnboardingActions
    var onCompleted: (_ micGranted: Bool, _ pasteGranted: Bool) -> Void

    @State private var step: AhaKeyOnboardingStep = .restoredProgress
    @StateObject private var recheckStatus = PermissionRecheckStatus()
    @State private var didRunTryExperience = false
    @State private var tryInputFieldText = ""
    @FocusState private var tryInputFieldFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 980
            let contentMinHeight = max(420, geometry.size.height - 128)
            VStack(spacing: 0) {
                topBar
                Divider().opacity(0.45)
                if compact {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            mainPanel
                            guidePanel
                        }
                        .padding(24)
                        .padding(.bottom, 12)
                    }
                } else {
                    HStack(alignment: .top, spacing: 0) {
                        mainPanel
                            .frame(width: max(500, geometry.size.width * 0.48), alignment: .topLeading)
                            .padding(.horizontal, 48)
                            .padding(.vertical, 28)
                            .background(Color(nsColor: .textBackgroundColor))

                        Divider().opacity(0.45)

                        guidePanel
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(.horizontal, 46)
                            .padding(.vertical, 24)
                            .background(Color(nsColor: .windowBackgroundColor))
                    }
                    .frame(maxWidth: .infinity, minHeight: contentMinHeight, alignment: .topLeading)
                }
                Divider().opacity(0.45)
                bottomNavigationBar
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
        }
        .onAppear {
            resumeProgressIfReady()
        }
        .onChange(of: step) { newValue in
            UserDefaults.standard.set(newValue.rawValue, forKey: UnifiedOnboardingStorage.currentStepKey)
        }
        .onChange(of: permissionState) { _ in
            resumeProgressIfReady()
        }
        .onChange(of: permissionState.transcriptPreview) { newValue in
            if !newValue.isEmpty {
                didRunTryExperience = true
            }
        }
        .onChange(of: permissionState.lastCommittedText) { newValue in
            if !newValue.isEmpty {
                didRunTryExperience = true
            }
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 18) {
            Spacer(minLength: 0)
            stepper
            Spacer(minLength: 0)
            Button(NSLocalizedString("跳过", comment: "")) {
                finish()
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.trailing, 22)
        }
        .padding(.vertical, 12)
        .background(Color(nsColor: .textBackgroundColor))
    }

    // 顶部步骤导航，所有步骤均可点击跳转
    private var stepper: some View {
        HStack(spacing: 12) {
            ForEach(AhaKeyOnboardingStep.allCases) { item in
                HStack(spacing: 12) {
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                            moveToStep(item)
                        }
                    } label: {
                        Text(item.title)
                            .font(.system(size: 15, weight: step == item ? .semibold : .medium))
                            .foregroundStyle(step == item ? Color.primary : Color.secondary)
                            .frame(width: 78, height: 34)
                            .contentShape(Rectangle())
                            .overlay(alignment: .bottom) {
                                Rectangle()
                                    .fill(step == item ? Color.primary : Color.clear)
                                    .frame(height: 2)
                            }
                    }
                    .buttonStyle(.plain)

                    if item != AhaKeyOnboardingStep.allCases.last {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    // MARK: - Main Panel

    @ViewBuilder
    private var mainPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch step {
            case .welcome:
                welcomePanel
            case .dialogPermissions:
                dialogPermissionsPanel
            case .settingsPermissions:
                settingsPermissionsPanel
            case .tryInput:
                tryInputPanel
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var welcomePanel: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 12) {
                Text(NSLocalizedString("在这台 Mac 上设置 AhaKey", comment: ""))
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(NSLocalizedString("完成键盘连接、后台语音键接管、macOS 原生语音和一次真实输入体验。", comment: ""))
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 14) {
                onboardingCard(systemImage: "keyboard", title: NSLocalizedString("连接与控制", comment: ""), detail: NSLocalizedString("开启蓝牙后，AhaKey Studio 会接管出厂语音键并同步当前 Mode。", comment: ""))
                onboardingCard(systemImage: "lock.shield", title: NSLocalizedString("分步授权", comment: ""), detail: NSLocalizedString("先完成蓝牙、麦克风、语音转写授权，再依次开启辅助功能、输入监控和听写。", comment: ""))
                onboardingCard(systemImage: "mic", title: NSLocalizedString("体验输入", comment: ""), detail: NSLocalizedString("最后可以直接口述一句话，确认识别和写入链路都已准备好。", comment: ""))
            }
        }
    }

    private var dialogPermissionsPanel: some View {
        VStack(alignment: .leading, spacing: 24) {
            sectionHeader(
                title: NSLocalizedString("第一步：弹窗确认授权", comment: ""),
                detail: NSLocalizedString("以下权限点击「申请」后会弹出系统对话框，直接点允许即可。", comment: "")
            )

            VStack(spacing: 12) {
                PermissionStatusRow(
                    title: NSLocalizedString("蓝牙", comment: ""),
                    detail: bluetoothDetail,
                    granted: permissionState.bluetoothSetupState == .ready,
                    statusTitle: permissionState.bluetoothSetupState.statusText,
                    actionTitle: permissionState.bluetoothSetupState == .permissionNeeded ? NSLocalizedString("申请开启", comment: "") :
                        (permissionState.bluetoothSetupState == .ready ? NSLocalizedString("打开设置", comment: "") :
                        permissionState.bluetoothSetupState.actionTitle),
                    usesLinkButton: true,
                    action: {
                        if permissionState.bluetoothSetupState == .powerOff {
                            openOnboardingPermissionSettings(.bluetooth, bluetoothState: .powerOff)
                        } else if permissionState.bluetoothSetupState == .restartRequired {
                            relaunchApplicationForPermissionRefresh()
                        } else {
                            actions.requestPermission(.bluetooth)
                        }
                    }
                )
                PermissionStatusRow(
                    title: NSLocalizedString("麦克风", comment: ""),
                    detail: NSLocalizedString("允许 AhaKey Studio 使用苹果原生语音采集。", comment: ""),
                    granted: permissionState.microphoneGranted && !permissionState.microphoneAuthorizationNeedsRestart,
                    statusTitle: permissionState.microphoneAuthorizationNeedsRestart ? NSLocalizedString("待重启生效", comment: "") : nil,
                    actionTitle: permissionState.microphoneAuthorizationNeedsRestart ? NSLocalizedString("重启生效", comment: "") :
                        NSLocalizedString(permissionState.microphoneGranted ? "打开设置" : "申请开启", comment: ""),
                    usesLinkButton: true,
                    action: {
                        if permissionState.microphoneAuthorizationNeedsRestart {
                            relaunchApplicationForPermissionRefresh()
                        } else {
                            actions.requestPermission(.microphone)
                        }
                    }
                )
                PermissionStatusRow(
                    title: NSLocalizedString("语音转写", comment: ""),
                    detail: NSLocalizedString("允许 AhaKey Studio 使用苹果原生语音识别。", comment: ""),
                    granted: permissionState.speechRecognitionGranted && !permissionState.speechAuthorizationNeedsRestart,
                    statusTitle: permissionState.speechAuthorizationNeedsRestart ? NSLocalizedString("待重启生效", comment: "") : nil,
                    actionTitle: permissionState.speechAuthorizationNeedsRestart ? NSLocalizedString("重启生效", comment: "") :
                        NSLocalizedString(permissionState.speechRecognitionGranted ? "打开设置" : "申请开启", comment: ""),
                    usesLinkButton: true,
                    action: {
                        if permissionState.speechAuthorizationNeedsRestart {
                            relaunchApplicationForPermissionRefresh()
                        } else {
                            actions.requestPermission(.speechRecognition)
                        }
                    }
                )
            }

            HStack(spacing: 10) {
                recheckButton
            }

        }
    }

    private var recheckButton: some View {
        Button {
            Task { await recheckStatus.run(actions.recheckPermissions) }
        } label: {
            Label(NSLocalizedString(recheckStatus.title, comment: ""), systemImage: recheckStatus.symbol)
                .frame(minWidth: 92)
        }
        .buttonStyle(OnboardingSecondaryButtonStyle())
        .disabled(recheckStatus.isChecking)
    }

    private var settingsPermissionsPanel: some View {
        VStack(alignment: .leading, spacing: 24) {
            sectionHeader(
                title: NSLocalizedString("第二步：系统设置授权", comment: ""),
                detail: NSLocalizedString("请按顺序开启辅助功能、输入监控和听写，点击「打开设置」后在系统设置中操作。", comment: "")
            )

            VStack(spacing: 12) {
                PermissionStatusRow(
                    title: NSLocalizedString("辅助功能", comment: ""),
                    detail: GuidedSystemPermission.accessibilityHint,
                    granted: permissionState.accessibilityGranted,
                    statusTitle: permissionState.accessibilityLimited ? NSLocalizedString("权限受限", comment: "") : nil,
                    actionTitle: NSLocalizedString("打开设置", comment: ""),
                    usesLinkButton: true,
                    action: { PermissionSetupGuideController.shared.open(.accessibility) }
                )
                PermissionStatusRow(
                    title: NSLocalizedString("输入监控", comment: ""),
                    detail: NSLocalizedString("用于在后台识别键盘的实体语音键。", comment: ""),
                    granted: permissionState.inputMonitoringGranted,
                    statusTitle: permissionState.inputMonitoringStatus,
                    actionTitle: NSLocalizedString("打开设置", comment: ""),
                    usesLinkButton: true,
                    action: { PermissionSetupGuideController.shared.open(.inputMonitoring) }
                )
                PermissionStatusRow(
                    title: NSLocalizedString("听写", comment: ""),
                    detail: NSLocalizedString("在系统设置 > 键盘 > 听写里开启听写。", comment: ""),
                    granted: permissionState.dictationEnabled,
                    actionTitle: permissionState.dictationActionTitle,
                    usesLinkButton: true,
                    action: {
                        if permissionState.dictationEnabled {
                            openOnboardingPermissionSettings(.dictation)
                        } else {
                            actions.requestPermission(.dictation)
                        }
                    }
                )
            }

            HStack(spacing: 10) {
                recheckButton
            }

        }
    }

    private var tryInputPanel: some View {
        VStack(alignment: .leading, spacing: 24) {
            sectionHeader(
                title: NSLocalizedString("第三步：体验输入", comment: ""),
                detail: NSLocalizedString("请蓝牙连接小键盘后，将光标放在这里，按下麦克风键开始说话。", comment: "")
            )

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(permissionState.isStartingRecording ? Color.orange : (permissionState.isRecording ? Color.red : (permissionState.canTrySpeechInput ? Color.green : Color.orange)))
                        .frame(width: 10, height: 10)
                    Text(permissionState.isStartingRecording ? NSLocalizedString("正在启动麦克风", comment: "") : (permissionState.isRecording ? NSLocalizedString("录音中", comment: "") : (permissionState.canTrySpeechInput ? NSLocalizedString("语音已准备", comment: "") : NSLocalizedString("仍缺语音权限", comment: ""))))
                        .font(.system(size: 15, weight: .semibold))
                }

                ZStack(alignment: .topLeading) {
                    if tryInputFieldText.isEmpty {
                        Text(NSLocalizedString("请蓝牙连接小键盘后，将光标放在这里，按下麦克风键开始说话", comment: ""))
                            .font(.system(size: 16))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 8)
                    }
                    TextEditor(text: $tryInputFieldText)
                        .font(.system(size: 18, weight: .medium))
                        .focused($tryInputFieldFocused)
                        .modifier(HideScrollContentBackgroundModifier())
                }
                .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .onAppear { tryInputFieldFocused = true }

                Text(permissionState.speechStatusMessage)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button(permissionState.isStartingRecording ? NSLocalizedString("取消启动", comment: "") : (permissionState.isRecording ? NSLocalizedString("结束并写入", comment: "") : NSLocalizedString("开始试说", comment: ""))) {
                    didRunTryExperience = true
                    actions.toggleTryExperience()
                }
                .buttonStyle(OnboardingPrimaryButtonStyle())
                .disabled(!permissionState.canTrySpeechInput)

                recheckButton
            }

        }
    }

    // MARK: - Guide Panel（右侧，分组高亮）

    private var guidePanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(step.guideTitle)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.primary)
            Text(step.guideDetail)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                PermissionGroupSection(
                    groupLabel: NSLocalizedString("弹窗授权", comment: ""),
                    isHighlighted: step == .dialogPermissions,
                    items: [
                        (NSLocalizedString("蓝牙", comment: ""), permissionState.bluetoothSetupState == .ready),
                        (NSLocalizedString("麦克风", comment: ""), permissionState.microphoneGranted),
                        (NSLocalizedString("语音转写", comment: ""), permissionState.speechRecognitionGranted),
                    ]
                )

                PermissionGroupSection(
                    groupLabel: NSLocalizedString("系统设置授权", comment: ""),
                    isHighlighted: step == .settingsPermissions || step == .tryInput,
                    inputMonitoringStatus: permissionState.inputMonitoringStatus,
                    accessibilityLimited: permissionState.accessibilityLimited,
                    items: [
                        (NSLocalizedString("辅助功能", comment: ""), permissionState.accessibilityGranted),
                        (NSLocalizedString("输入监控", comment: ""), permissionState.inputMonitoringGranted),
                        (NSLocalizedString("听写", comment: ""), permissionState.dictationEnabled),
                    ]
                )
            }

            Divider().opacity(0.45)

            VStack(alignment: .leading, spacing: 6) {
                Text(NSLocalizedString("当前状态", comment: ""))
                    .font(.system(size: 15, weight: .semibold))
                Text(permissionState.voiceSummary)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text(permissionState.speechSummary)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: - Bottom Navigation（文字次级按钮）

    private var bottomNavigationBar: some View {
        HStack(spacing: 0) {
            Spacer()

            if step != .welcome {
                Button(NSLocalizedString("上一步", comment: "")) {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        moveToStep(step.previous)
                    }
                }
                .buttonStyle(OnboardingTextButtonStyle())
            }

            Button(bottomNextTitle) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    goForward()
                }
            }
            .buttonStyle(OnboardingPrimaryButtonStyle())
            .padding(.leading, step == .welcome ? 0 : 8)

            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .padding(.bottom, 20)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var bottomNextTitle: String {
        switch step {
        case .welcome: return NSLocalizedString("开始设置", comment: "")
        case .tryInput: return NSLocalizedString("进入工作台", comment: "")
        default: return NSLocalizedString("下一步", comment: "")
        }
    }

    // MARK: - Helpers

    private var bluetoothDetail: String {
        switch permissionState.bluetoothSetupState {
        case .permissionNeeded:
            return NSLocalizedString("允许 AhaKey Studio 扫描并连接 AhaKey 键盘。", comment: "")
        case .restartRequired:
            return NSLocalizedString("系统设置中的蓝牙权限已更改，重启 AhaKey Studio 后生效。", comment: "")
        case .powerOff:
            return NSLocalizedString("蓝牙权限已允许，但系统蓝牙已关闭。打开蓝牙后才能连接键盘。", comment: "")
        case .checking:
            return NSLocalizedString("正在读取蓝牙权限和系统蓝牙开关状态。", comment: "")
        case .ready:
            return NSLocalizedString("蓝牙可用，可以扫描并连接键盘。", comment: "")
        }
    }

    private var manualSettingsPermissionsGranted: Bool {
        permissionState.dictationEnabled &&
            permissionState.accessibilityGranted &&
            permissionState.inputMonitoringGranted
    }

    private var tryPreviewText: String {
        if !permissionState.transcriptPreview.isEmpty {
            return permissionState.transcriptPreview
        }
        if !permissionState.lastCommittedText.isEmpty {
            return permissionState.lastCommittedText
        }
        return NSLocalizedString("这里会显示实时识别或最近写入的内容。", comment: "")
    }

    private func sectionHeader(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.primary)
            Text(detail)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func onboardingCard(systemImage: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }

    private func moveToStep(_ next: AhaKeyOnboardingStep) {
        step = next
        UserDefaults.standard.set(next.rawValue, forKey: UnifiedOnboardingStorage.currentStepKey)
    }

    private func resumeProgressIfReady() {
        guard step == .settingsPermissions, manualSettingsPermissionsGranted else { return }
        moveToStep(.tryInput)
    }

    private func goForward() {
        if step == .tryInput {
            finish()
            return
        }
        moveToStep(AhaKeyOnboardingStep(rawValue: min(AhaKeyOnboardingStep.tryInput.rawValue, step.rawValue + 1)) ?? .tryInput)
    }

    private func finish() {
        UserDefaults.standard.set(permissionState.microphoneGranted, forKey: UnifiedOnboardingStorage.micGrantedKey)
        UserDefaults.standard.set(permissionState.backgroundPermissionsGranted, forKey: UnifiedOnboardingStorage.pasteGrantedKey)
        UserDefaults.standard.removeObject(forKey: UnifiedOnboardingStorage.currentStepKey)
        onCompleted(permissionState.microphoneGranted, permissionState.backgroundPermissionsGranted)
    }
}

// MARK: - Permission Group Section（右侧分组视窗）

private struct PermissionGroupSection: View {
    var groupLabel: String
    var isHighlighted: Bool
    var inputMonitoringStatus: String?
    var accessibilityLimited = false
    var items: [(String, Bool)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(groupLabel)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isHighlighted ? Color.accentColor : Color.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(items, id: \.0) { title, granted in
                    summaryRow(title: title, granted: granted)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isHighlighted ? Color.accentColor.opacity(0.06) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isHighlighted ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1.5)
        )
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: isHighlighted)
    }

    private func summaryRow(title: String, granted: Bool) -> some View {
        let status: String
        if title == NSLocalizedString("输入监控", comment: ""), let inputMonitoringStatus {
            status = inputMonitoringStatus
        } else if title == NSLocalizedString("辅助功能", comment: ""), accessibilityLimited {
            status = NSLocalizedString("权限受限", comment: "")
        } else {
            status = NSLocalizedString(granted ? "已开启" : "待开启", comment: "")
        }
        return HStack(spacing: 9) {
            Circle()
                .fill(granted ? Color.green : Color.orange)
                .frame(width: 9, height: 9)
            Text(title)
                .font(.system(size: 14, weight: .medium))
            Spacer()
            Text(status)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(granted ? Color.green : Color.orange)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Permission Status Row

private struct PermissionStatusRow: View {
    var title: String
    var detail: String
    var granted: Bool
    var statusTitle: String? = nil
    var actionTitle: String? = nil
    var usesLinkButton = false
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Circle()
                .fill(granted ? Color.green : Color.orange)
                .frame(width: 10, height: 10)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                    Text(statusTitle ?? (granted ? NSLocalizedString("已开启", comment: "") : NSLocalizedString("待开启", comment: "")))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(granted ? Color.green : Color.orange)
                }
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let actionTitle, let action {
                if usesLinkButton {
                    Button(actionTitle) { action() }
                        .buttonStyle(.link)
                        .foregroundStyle(.blue)
                        .font(.system(size: 13, weight: .medium))
                        .padding(.top, 1)
                } else if granted {
                    Button(actionTitle) {
                        action()
                    }
                    .buttonStyle(OnboardingSecondaryButtonStyle())
                    .padding(.top, 1)
                } else {
                    Button(actionTitle) {
                        action()
                    }
                    .buttonStyle(OnboardingPrimaryButtonStyle())
                    .padding(.top, 1)
                }
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Onboarding Steps

private enum AhaKeyOnboardingStep: Int, CaseIterable, Identifiable {
    static var restoredProgress: AhaKeyOnboardingStep {
        let rawValue = UserDefaults.standard.integer(forKey: UnifiedOnboardingStorage.currentStepKey)
        return AhaKeyOnboardingStep(rawValue: rawValue) ?? .welcome
    }

    case welcome
    case dialogPermissions
    case settingsPermissions
    case tryInput

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .welcome: return NSLocalizedString("欢迎", comment: "")
        case .dialogPermissions: return NSLocalizedString("弹窗授权", comment: "")
        case .settingsPermissions: return NSLocalizedString("系统设置", comment: "")
        case .tryInput: return NSLocalizedString("开始体验", comment: "")
        }
    }

    var previous: AhaKeyOnboardingStep {
        AhaKeyOnboardingStep(rawValue: max(0, rawValue - 1)) ?? .welcome
    }

    var guideTitle: String {
        switch self {
        case .welcome: return NSLocalizedString("设置路线", comment: "")
        case .dialogPermissions: return NSLocalizedString("先完成弹窗确认的权限", comment: "")
        case .settingsPermissions: return NSLocalizedString("再到系统设置中开启", comment: "")
        case .tryInput: return NSLocalizedString("最后试一次真实输入", comment: "")
        }
    }

    var guideDetail: String {
        switch self {
        case .welcome:
            return NSLocalizedString("引导分两步授权：先完成系统弹窗确认的权限，再前往系统设置开启其余权限，最后体验输入。", comment: "")
        case .dialogPermissions:
            return NSLocalizedString("蓝牙、麦克风和语音转写可以直接弹窗确认，点击「申请」后在弹窗中允许即可。", comment: "")
        case .settingsPermissions:
            return NSLocalizedString("请依次开启辅助功能、输入监控，再开启听写。授权后会自动检查，也可手动重新检查。", comment: "")
        case .tryInput:
            return NSLocalizedString("这里使用软件内同一套语音链路测试，不再只是展示授权状态。", comment: "")
        }
    }
}

// MARK: - Button Styles

private struct OnboardingPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(height: 34)
            .background(Color.accentColor.opacity(configuration.isPressed ? 0.82 : 1.0), in: RoundedRectangle(cornerRadius: 7))
    }
}

private struct OnboardingSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .frame(height: 34)
            .background(Color(nsColor: .controlBackgroundColor).opacity(configuration.isPressed ? 0.7 : 1.0), in: RoundedRectangle(cornerRadius: 7))
    }
}

// 次级文字按钮（底部导航"上一步"使用）
private struct OnboardingTextButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(configuration.isPressed ? Color.secondary : Color.primary)
            .padding(.horizontal, 16)
            .frame(height: 34)
            .contentShape(Rectangle())
    }
}

private struct HideScrollContentBackgroundModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 13.0, *) {
            content.scrollContentBackground(.hidden)
        } else {
            content
        }
    }
}
