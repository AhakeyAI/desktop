import AppKit
import ApplicationServices
import Carbon
import Combine
import CoreGraphics
import Darwin
import Foundation
import IOKit.hidsystem
import os.log

private let voiceRelayLog = Logger(subsystem: "labs.aha.ahakeyconfig", category: "VoiceRelay")

extension VoiceTriggerBinding {
    var displayLabel: String {
        let modifierLabel = ShortcutModifier.displayOrder
            .filter { modifiers.contains($0) }.map(\.symbol).joined()
        return modifierLabel + macKeyName(for: keyCode)
    }
}

final class VoiceRelayService: ObservableObject {
    static let shared = VoiceRelayService()

    @Published private(set) var isListening = false
    @Published private(set) var hasActiveTranscriptionRoute = false
    @Published private(set) var monitoringState: InputMonitoringPermissionPolicy.State = .denied
    var inputMonitoringGranted: Bool { monitoringState.usable }
    @Published private(set) var accessibilityLimited = false
    @Published private(set) var accessibilityGranted = false
    @Published private(set) var postEventAccessGranted = false
    @Published private(set) var statusMessage = NSLocalizedString("等待语音路由初始化。", comment: "")
    @Published private(set) var activeRouteSummary = NSLocalizedString("未配置语音软件。", comment: "")
    @Published var showsPermissionOnboarding = false
    @Published private(set) var lastPermissionCheckSummary = NSLocalizedString("尚未检查权限。", comment: "")
    @Published private(set) var lastInspectorSimulateHint: String?

    private let routeQueue = DispatchQueue(label: "labs.aha.ahakeyconfig.voiceRelay.routes")
    private var routes: [VoiceRoute] = []
    private let hidFnBridge = HIDFunctionKeyBridge()
    private var routesDeviceID: String?
    private var keyboardDeviceID: String?
    private var hidFnActive = false
    private var pressRouter = VoicePressRouter()
    private var keyboardWorkMode: AhaKeyModeSlot?
    private var routingGeneration: UInt64 = 0
    private var activeHardwareMode: AhaKeyModeSlot? {
        guard let keyboardDeviceID, routesDeviceID == keyboardDeviceID else { return nil }
        return keyboardWorkMode
    }

    /// 我们用 CGEventTap（不是 NSEvent.addGlobalMonitor），因为只有 CGEventTap 能真正
    /// "吞掉"键盘事件，防止硬件语音键漏到前台 App（比如 Claude Code CLI / iTerm 等终端
    /// 会把 F17/F18 翻译成 xterm CSI 转义序列，用户看起来就是"乱码")。
    private var lastMonitorAttempt = -Double.infinity
    private var reportedMonitorCreationFailure = false
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private var suppressPermissionOnboardingUntil: Date?
    private var shadowSuppressUntil: TimeInterval = 0

    /// 当 route.action 是 .functionRelay 时用来模拟「按住 Fn/Globe」；触发键可为 F18/F19 等，与物理键 keyDown/keyUp 跟手。
    private var holdingRoute: VoiceRoute?
    /// 硬件语音键常为极短脉冲（down/up 间隔几毫秒）；若立刻跟手 Fn up，Typeless/微信往往来不及进入「按住说话」。满足最短「物理按下时长」后再 Fn up（长按则仍立即跟手）。
    private var functionRelayKeyDownUptime: TimeInterval?
    private var pendingFnReleaseWorkItem: DispatchWorkItem?
    /// 当前是否已向系统发出尚未配对的 Fn keyDown（用于短脉冲 cancel 延后 release 后避免重复 keyDown）。
    private var syntheticFnRelayHeld: Bool = false
    var hasActiveFunctionRelayHold: Bool {
        routeQueue.sync { holdingRoute != nil || syntheticFnRelayHeld || pendingFnReleaseWorkItem != nil }
    }

    private let syntheticEventUserData: Int64 = 0x4148414B
    private let emojiShadowKeyCode: CGKeyCode = 179
    private let shadowSuppressSeconds: TimeInterval = 0.06
    /// 物理按下若短于此值，则 Fn keyUp 延后到整段不少于该时长（IME 启动「按住说话」往往需要更长的合成 Fn）。
    private let minFunctionRelayPhysicalHoldSeconds: TimeInterval = 0.45

    private init() {
        NotificationCenter.default.addObserver(
            forName: .ahaKeyKeyboardWorkModeChanged,
            object: nil,
            queue: .main
        ) { [weak self] note in
            self?.updateHardwareMode(note.userInfo?["workMode"] as? Int,
                                     deviceID: note.userInfo?["deviceID"] as? String)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                               queue: nil) { [weak self] _ in
            guard let self else { return }
            self.routeQueue.sync { self.hidFnBridge.reconcile(enabled: false) }
        }
    }

    // MARK: - Public

    func start() {
        refreshPermissions(requestIfNeeded: false)
    }

    /// Delayed reads never request authorization. Visible panels also refresh
    /// the shared status snapshot through PermissionPanelRefresh.
    func refreshPermissions(requestIfNeeded: Bool = false, deferredTCCRequery: Bool = false, onlyIfChanged: Bool = false) {
        if requestIfNeeded {
            if Thread.isMainThread {
                performPermissionRead(requestIfNeeded: true)
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.performPermissionRead(requestIfNeeded: true)
                }
            }
            return
        }
        if deferredTCCRequery {
            DispatchQueue.main.async {
                self.lastPermissionCheckSummary = NSLocalizedString("正在检查系统权限…", comment: "")
            }
            let firstDelay: TimeInterval = 0.45
            let followUpDelay: TimeInterval = 0.85
            DispatchQueue.main.asyncAfter(deadline: .now() + firstDelay) { [weak self] in
                guard let self else { return }
                self.performPermissionRead(requestIfNeeded: false, onlyIfChanged: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + followUpDelay) { [weak self] in
                    guard let self else { return }
                    if !self.inputMonitoringGranted || !self.accessibilityGranted {
                        self.performPermissionRead(requestIfNeeded: false, onlyIfChanged: true)
                        self.appendDiagnostic("permissions follow-up recheck (after system settings)")
                    }
                }
            }
            return
        }
        performPermissionRead(requestIfNeeded: false, onlyIfChanged: onlyIfChanged)
    }

    private func performPermissionRead(requestIfNeeded: Bool, preferRequestAPI: Bool = false, onlyIfChanged: Bool = false) {
        let snapshot = SystemPermissionStatusCache.latest
        let listenEventAccess: Bool
        let postEventAccess: Bool
        if requestIfNeeded || preferRequestAPI {
            // Request 会走当前 TCC 判决；用户刚从「隐私与安全性」返回时，Preflight 有时仍短暂为 false。
            listenEventAccess = CGRequestListenEventAccess()
            postEventAccess = CGRequestPostEventAccess()
        } else if let snapshot {
            listenEventAccess = snapshot.inputMonitoring
            postEventAccess = snapshot.postEvents
        } else {
            listenEventAccess = CGPreflightListenEventAccess()
            postEventAccess = CGPreflightPostEventAccess()
        }

        let accessibility: Bool
        if requestIfNeeded {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            accessibility = AXIsProcessTrustedWithOptions(options)
        } else {
            accessibility = snapshot?.accessibility ?? AXIsProcessTrusted()
        }

        let visibleSwitch = requestIfNeeded || preferRequestAPI ? nil : snapshot?.inputMonitoringSwitch
        let monitoring = InputMonitoringPermissionPolicy.state(listenEventAccess: listenEventAccess,
            accessibility: accessibility, visibleSwitch: visibleSwitch) {
                if let tap = self.eventTap, CGEvent.tapIsEnabled(tap: tap) { return true }
                return InputMonitoringPermissionPolicy.canCreateListener()
            }
        let inputMonitoring = monitoring.usable
        let limited = VoicePermissionReadiness.isControlLimited(
            accessibility: accessibility, postEvents: postEventAccess)
        let accessibilityReady = accessibility && postEventAccess
        let granted = inputMonitoring && accessibilityReady
        if onlyIfChanged, monitoringState == monitoring, accessibilityLimited == limited,
           accessibilityGranted == accessibilityReady, postEventAccessGranted == postEventAccess {
            if granted, !isListening || eventTap.map({ CGEvent.tapIsEnabled(tap: $0) }) != true {
                DispatchQueue.main.async { self.ensureMonitorsIfPossible() }
            } else if !granted, isListening {
                DispatchQueue.main.async { self.stopMonitors() }
            }
            return
        }

        let timeLabel = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        let inputStatus = monitoring.label
        let controlStatus = limited ? NSLocalizedString("权限受限", comment: "")
            : NSLocalizedString(accessibilityReady ? "已开启" : "未开启", comment: "")
        let lastCheckSummary = String(format: NSLocalizedString("输入监控 %@ · 辅助功能 %@ · 检查于 %@", comment: ""),
                                      inputStatus, controlStatus, timeLabel)

        DispatchQueue.main.async {
            self.monitoringState = monitoring
            self.accessibilityLimited = limited
            self.accessibilityGranted = accessibilityReady
            self.postEventAccessGranted = postEventAccess
            self.lastPermissionCheckSummary = lastCheckSummary
            self.showsPermissionOnboarding = !granted && !self.isPermissionOnboardingSuppressed
            self.refreshStatusMessage()
        }

        let exePath = Bundle.main.executablePath ?? "unknown"
        let bundleID = Bundle.main.bundleIdentifier ?? "none"
        appendDiagnostic("permissions inputMonitoring=\(inputMonitoring) accessibility=\(accessibility) postEvent=\(postEventAccess) exe=\(exePath) bundle=\(bundleID)")

        if inputMonitoring && accessibility && postEventAccess {
            DispatchQueue.main.async {
                self.ensureMonitorsIfPossible()
            }
        } else {
            DispatchQueue.main.async {
                self.stopMonitors()
            }
        }
    }

    func dismissPermissionOnboarding() {
        showsPermissionOnboarding = false
    }

    func requestInputMonitoringPermission() {
        _ = CGRequestListenEventAccess()
        performPermissionRead(requestIfNeeded: false)
    }

    @MainActor
    func requestDictationPermission() {
        PermissionSetupGuideController.shared.open(.dictation)
        refreshPermissions(deferredTCCRequery: true)
    }

    func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        performPermissionRead(requestIfNeeded: false)
    }

    func suppressPermissionOnboarding(for seconds: TimeInterval = 4.0) {
        suppressPermissionOnboardingUntil = Date().addingTimeInterval(seconds)
        showsPermissionOnboarding = false
    }

    var isPermissionOnboardingSuppressed: Bool {
        if let until = suppressPermissionOnboardingUntil, until > Date() {
            return true
        }
        suppressPermissionOnboardingUntil = nil
        return false
    }

    /// Inspector 调试：模拟当前模式下按一次实体语音键（Fn/Globe = 切换 Fn 按住；macOS 原生 = 切换系统转写）。
    func simulateInspectorVoiceKeyTap(for mode: AhaKeyModeSlot) {
        let route: VoiceRoute? = routeQueue.sync {
            routes.first { $0.mode == mode }
        }
        guard let route else {
            appendDiagnostic("inspector simulate: no route for mode=\(mode.rawValue)")
            Task { @MainActor in
                lastInspectorSimulateHint = NSLocalizedString("当前模式没有 App 语音路由。Fn 请选 Fn/Globe；自定义快捷键由键盘直接发送。", comment: "")
            }
            return
        }
        switch route.action {
        case .macOSDictation:
            Task { @MainActor in
                NativeSpeechTranscriptionService.shared.toggleRecordingFromVoiceKey()
                lastInspectorSimulateHint = NSLocalizedString("已切换「苹果原生转写」录制状态（与界面「开始录音」相同）。", comment: "")
            }
        case .functionRelay:
            toggleFunctionRelayHold(for: route)
            Task { @MainActor in
                lastInspectorSimulateHint = NSLocalizedString("已切换 Fn 按住状态；请在 Typeless/微信语音/豆包输入法内把快捷键设为 Fn/Globe（本 Studio 监听 F19，旧版 F18 兼容）。再点一次为松开。", comment: "")
            }
        case .doubaoPassThrough:
            configureDoubaoVoiceShortcutIfNeeded()
            ensureInputSource(id: Self.doubaoInputSourceID, label: route.action.title)
            Task { @MainActor in
                lastInspectorSimulateHint = NSLocalizedString("豆包需要真实 F18 长按事件；已切到豆包输入源并配置长按 F18，请用实体语音键测试。", comment: "")
            }
        }
        appendDiagnostic("inspector simulate mode=\(mode.rawValue) action=\(route.action.title)")
    }

    func updateRoutes(from draft: AhaKeyStudioDraft, deviceID: String?) {
        let builtRoutes = Self.buildRoutes(from: draft)
        let needsDoubaoPreparation = builtRoutes.contains { $0.action == .doubaoPassThrough }

        routeQueue.async {
            let deviceChanged = self.routesDeviceID != deviceID
            let activeMode = self.activeHardwareMode
            let activeChanged = self.routes.filter { $0.mode == activeMode } != builtRoutes.filter { $0.mode == activeMode }
            if deviceChanged || activeChanged { self.invalidateRoutingLocked() }
            self.routesDeviceID = deviceID
            self.routes = builtRoutes
            self.publishTranscriptionRoute()
            self.reconcileHIDFunctionKey()
            let summary = Self.routeSummary(for: draft, routes: builtRoutes)

            DispatchQueue.main.async {
                self.activeRouteSummary = summary
                self.refreshStatusMessage()
            }
        }

        if needsDoubaoPreparation {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.configureDoubaoVoiceShortcutIfNeeded()
                self.ensureInputSource(id: Self.doubaoInputSourceID, label: NSLocalizedString("豆包输入法", comment: ""))
            }
        }
    }

    func updateHardwareMode(_ reportedMode: Int?, deviceID: String?) {
        routeQueue.async {
            let mode = reportedMode.flatMap(AhaKeyModeSlot.init(rawValue:))
            guard self.keyboardWorkMode != mode || self.keyboardDeviceID != deviceID else { return }
            self.invalidateRoutingLocked()
            self.keyboardWorkMode = mode
            self.keyboardDeviceID = deviceID
            self.publishTranscriptionRoute()
            self.reconcileHIDFunctionKey()
            self.appendDiagnostic("keyboard work mode (hardware) → \(mode.map { String($0.rawValue) } ?? "unknown")")
        }
    }

    private func publishTranscriptionRoute() {
        let enabled = routes.contains { $0.mode == activeHardwareMode && $0.action == .macOSDictation }
        DispatchQueue.main.async {
            if self.hasActiveTranscriptionRoute != enabled { self.hasActiveTranscriptionRoute = enabled }
        }
    }

    private func invalidateRoutingLocked() {
        routingGeneration &+= 1
        pressRouter.invalidateRoutedPresses()
        releaseFunctionRelayHoldLocked()
        DispatchQueue.main.async { NativeSpeechTranscriptionService.shared.cancelPendingVoiceKeyPress() }
    }

    private func reconcileHIDFunctionKey() {
        let enabled = activeHardwareMode.map { mode in
            routes.contains {
                $0.mode == mode && $0.action.isFunctionRelay && $0.compatibilityLabel == nil &&
                    $0.binding == VoiceTriggerBinding(keyCode: 80, modifiers: [])
            }
        } ?? false
        let active = hidFnBridge.reconcile(enabled: enabled)
        if hidFnActive != active {
            hidFnActive = active
            appendDiagnostic("scoped HID F19→Fn active=\(active)")
        }
    }

    func hasPreparedRoutes(for draft: AhaKeyStudioDraft) -> Bool {
        let expected = Self.buildRoutes(from: draft)
        return routeQueue.sync { routes == expected }
    }

    /// The sync barrier runs after updateRoutes' queued assignment.
    var hasPreparedNativeF18Routes: Bool {
        routeQueue.sync {
            AhaKeyModeSlot.allCases.allSatisfy { mode in
                routes.contains { $0.mode == mode && $0.action == .macOSDictation && $0.binding == VoiceTriggerBinding(keyCode: 79, modifiers: []) }
            }
        }
    }

    // MARK: - Event Monitoring (CGEventTap)

    private func ensureMonitorsIfPossible() {
        guard eventTap == nil else {
            if let eventTap, !CGEvent.tapIsEnabled(tap: eventTap) {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
            let listening = eventTap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
            if isListening != listening { isListening = listening; refreshStatusMessage() }
            return
        }

        guard inputMonitoringGranted, accessibilityGranted, postEventAccessGranted else {
            if isListening { isListening = false; refreshStatusMessage() }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastMonitorAttempt >= 2 else { return }
        lastMonitorAttempt = now

        // 关注 keyDown / keyUp。flagsChanged 不需要，因为 voice key 都映射为非 modifier 键。
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, cgEvent, refcon in
            guard let refcon else { return Unmanaged.passUnretained(cgEvent) }
            let service = Unmanaged<VoiceRelayService>.fromOpaque(refcon).takeUnretainedValue()
            return service.handleTappedEvent(type: type, event: cgEvent)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: refcon
        ) else {
            if !reportedMonitorCreationFailure {
                appendDiagnostic(NSLocalizedString("event tap create failed (缺辅助功能或输入监控权限?)", comment: ""))
                reportedMonitorCreationFailure = true
            }
            if isListening { isListening = false; refreshStatusMessage() }
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        reportedMonitorCreationFailure = false
        self.eventTap = tap
        self.runLoopSource = source
        isListening = CGEvent.tapIsEnabled(tap: tap)
        appendDiagnostic("cg event tap started enabled=\(isListening)")
        voiceRelayLog.info("Voice relay CG event tap started")
        refreshStatusMessage()
    }

    private func stopMonitors() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            self.eventTap = nil
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            self.runLoopSource = nil
        }
        resetPressedRoutes()
        isListening = false
        appendDiagnostic("cg event tap stopped")
        refreshStatusMessage()
    }

    private func resetPressedRoutes() {
        routeQueue.sync {
            invalidateRoutingLocked()
            pressRouter.reset()
        }
    }

    /// CGEventTap 回调。返回 `nil` 表示吞掉事件（不让它抵达前台 App）；返回 passUnretained
    /// 表示放行。务必只在成功 match 到 route 时才吞，避免误杀普通按键。
    private func handleTappedEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // 1. 系统可能因为我们耗时过长临时禁用了 tap，这里补救重启一下。
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            resetPressedRoutes()
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
                isListening = CGEvent.tapIsEnabled(tap: tap)
                refreshStatusMessage()
                appendDiagnostic("cg event tap re-enabled after \(type == .tapDisabledByTimeout ? "timeout" : "user input")")
            }
            return Unmanaged.passUnretained(event)
        }

        // 2. 自己合成出来的事件（functionRelay 注入的 Fn）必须放行，不然会死循环。
        if event.getIntegerValueField(.eventSourceUserData) == syntheticEventUserData {
            return Unmanaged.passUnretained(event)
        }

        // 3. 只关心 keyDown / keyUp；别的类型直接放行。
        guard type == .keyDown || type == .keyUp else {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = normalizedModifierSet(from: event.flags)

        // 4. Emoji 面板影子键 179 抑制：Fn 注入之后 macOS 会连带发一个影子 keyDown，
        //    把它吞掉避免 Emoji 面板闪一下。
        let now = Date().timeIntervalSinceReferenceDate
        if keyCode == emojiShadowKeyCode,
           now <= routeQueue.sync(execute: { shadowSuppressUntil })
        {
            appendDiagnostic("shadow suppress keyCode=\(keyCode) type=\(type.rawValue)")
            return nil
        }

        // 5. Resolve once at keyDown; matching keyUp follows that captured route.
        let isAutoRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let (decision, generation) = routeQueue.sync {
            let decision = type == .keyDown
                ? pressRouter.keyDown(code: keyCode, modifiers: flags, isRepeat: isAutoRepeat, mode: activeHardwareMode, routes: routes)
                : pressRouter.keyUp(code: keyCode)
            return (decision, routingGeneration)
        }
        let route: VoiceRoute
        switch decision {
        case .passThrough: return Unmanaged.passUnretained(event)
        case .suppressRepeat, .suppressStalePress: return nil
        case .route(let selected): route = selected
        }
        appendDiagnostic("matched keyCode=\(keyCode) type=\(type.rawValue) autorepeat=\(isAutoRepeat) route=\(route.action.title) mode=\(route.mode.rawValue)")

        switch route.action {
        case .macOSDictation:
            if isAutoRepeat { return nil }
            if type == .keyDown {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.routeQueue.sync(execute: { self.routingGeneration == generation }) else { return }
                    NativeSpeechTranscriptionService.shared.handleVoiceKeyDown(trigger: keyCode, policy: route.processingPolicy)
                }
            } else if type == .keyUp {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.routeQueue.sync(execute: { self.routingGeneration == generation }) else { return }
                    NativeSpeechTranscriptionService.shared.handleVoiceKeyUp(trigger: keyCode)
                }
            }
            // keyDown/keyUp 都吞掉，避免硬件发出的 F17/F18 漏到前台 App（比如 Claude CLI
            // 所在的终端会把它翻译成 \e[...~ 字样）。
            return nil

        case .doubaoPassThrough:
            if type == .keyDown, !isAutoRepeat {
                configureDoubaoVoiceShortcutIfNeeded()
                ensureInputSource(id: Self.doubaoInputSourceID, label: route.action.title)
                appendDiagnostic("doubao pass-through keyDown → let physical event reach IME")
            } else if type == .keyUp {
                appendDiagnostic("doubao pass-through keyUp → let physical event reach IME")
            }
            return Unmanaged.passUnretained(event)

        case .functionRelay:
            // 与微信 / Typeless「按住说话」一致：跟手硬件 keyDown；keyUp 若过短则略延长 Fn 按住，避免脉冲键无反应。
            if isAutoRepeat {
                return nil
            }
            if type == .keyDown {
                routeQueue.sync {
                    guard routingGeneration == generation else { return }
                    cancelPendingFnReleaseLocked()
                    if holdingRoute != nil { return }
                    holdingRoute = route
                    functionRelayKeyDownUptime = ProcessInfo.processInfo.systemUptime
                    if !syntheticFnRelayHeld {
                        postFunctionKey(isKeyDown: true)
                        syntheticFnRelayHeld = true
                        appendDiagnostic("function relay keyDown → hold (\(route.action.title))")
                    } else {
                        appendDiagnostic("function relay keyDown → hold (already Fn down, \(route.action.title))")
                    }
                }
            } else if type == .keyUp {
                let releasePlan: (title: String, delay: TimeInterval, elapsed: TimeInterval)? = routeQueue.sync {
                    guard routingGeneration == generation else { return nil }
                    cancelPendingFnReleaseLocked()
                    guard holdingRoute == route else { return nil }
                    holdingRoute = nil
                    let downUptime = functionRelayKeyDownUptime ?? ProcessInfo.processInfo.systemUptime
                    functionRelayKeyDownUptime = nil
                    let elapsed = ProcessInfo.processInfo.systemUptime - downUptime
                    let delay = max(0, minFunctionRelayPhysicalHoldSeconds - elapsed)
                    return (route.action.title, delay, elapsed)
                }
                guard let releasePlan else { return nil }
                if releasePlan.delay < 0.001 {
                    routeQueue.sync {
                        guard routingGeneration == generation else { return }
                        syntheticFnRelayHeld = false
                        postFunctionKey(isKeyDown: false)
                    }
                    appendDiagnostic("function relay keyUp → release (\(releasePlan.title))")
                } else {
                    appendDiagnostic(
                        "function relay keyUp → schedule Fn release in \(String(format: "%.3f", releasePlan.delay))s (\(releasePlan.title), physical_down=\(String(format: "%.3f", releasePlan.elapsed))s)"
                    )
                    let title = releasePlan.title
                    let work = DispatchWorkItem { [weak self] in
                        guard let self, self.routingGeneration == generation else { return }
                        self.postFunctionKey(isKeyDown: false)
                        // 已在 routeQueue 上执行，禁止再 routeQueue.sync，否则同队列嵌套会死锁并在调试下 EXC_BREAKPOINT。
                        self.syntheticFnRelayHeld = false
                        self.pendingFnReleaseWorkItem = nil
                        self.appendDiagnostic("function relay delayed Fn release (\(title))")
                    }
                    routeQueue.sync {
                        guard routingGeneration == generation else { return }
                        pendingFnReleaseWorkItem = work
                        routeQueue.asyncAfter(deadline: .now() + releasePlan.delay, execute: work)
                    }
                }
            }
            return nil
        }
    }

    private func cancelPendingFnReleaseLocked() {
        pendingFnReleaseWorkItem?.cancel()
        pendingFnReleaseWorkItem = nil
    }

    private func toggleFunctionRelayHold(for route: VoiceRoute) {
        routeQueue.sync {
            cancelPendingFnReleaseLocked()
        }
        let shouldRelease: Bool = routeQueue.sync {
            if holdingRoute != nil || syntheticFnRelayHeld {
                holdingRoute = nil
                functionRelayKeyDownUptime = nil
                return true
            } else {
                holdingRoute = route
                return false
            }
        }
        if shouldRelease {
            postFunctionKey(isKeyDown: false)
            routeQueue.sync { syntheticFnRelayHeld = false }
            appendDiagnostic("function relay toggle → release (\(route.action.title))")
        } else {
            postFunctionKey(isKeyDown: true)
            routeQueue.sync { syntheticFnRelayHeld = true }
            appendDiagnostic("function relay toggle → hold (\(route.action.title))")
        }
    }

    /// 在服务停止监听、路由变化或权限失效时，保证不会把 Fn「按住」悬挂在系统键盘里。
    private func releaseFunctionRelayHoldLocked() {
        cancelPendingFnReleaseLocked()
        holdingRoute = nil
        functionRelayKeyDownUptime = nil
        if syntheticFnRelayHeld {
            syntheticFnRelayHeld = false
            postFunctionKey(isKeyDown: false)
            appendDiagnostic("function relay force release")
        }
    }

    // MARK: - Posting

    static func postFunctionKeyEdge(isKeyDown: Bool, currentFlags: CGEventFlags, userData: Int64,
                                    post: (CGEvent, CGEventTapLocation) -> Void) {
        guard let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                                  virtualKey: CGKeyCode(kVK_Function), keyDown: isKeyDown) else { return }
        var flags = currentFlags
        if isKeyDown { flags.insert(.maskSecondaryFn) } else { flags.remove(.maskSecondaryFn) }
        event.type = .flagsChanged
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: userData)
        // A HID-tap event already travels through the session event stream.
        // Posting again at the session tap duplicates the transition for IMEs.
        post(event, .cghidEventTap)
    }

    private func postFunctionKey(isKeyDown: Bool) {
        appendDiagnostic("post fn keyDown=\(isKeyDown)")
        Self.postFunctionKeyEdge(isKeyDown: isKeyDown, currentFlags: CGEventSource.flagsState(.combinedSessionState),
                                 userData: syntheticEventUserData) { $0.post(tap: $1) }
        routeQueue.async {
            self.shadowSuppressUntil = Date().timeIntervalSinceReferenceDate + self.shadowSuppressSeconds
        }
    }

    private func ensureInputSource(id inputSourceID: String, label: String) {
        guard currentInputSourceID() != inputSourceID else { return }
        if selectInputSource(id: inputSourceID) {
            appendDiagnostic("input source selected id=\(inputSourceID) for \(label)")
        } else {
            appendDiagnostic("input source select failed id=\(inputSourceID) for \(label)")
        }
    }

    private func currentInputSourceID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return nil
        }
        return inputSourceID(from: source)
    }

    private func selectInputSource(id targetID: String) -> Bool {
        let sources = TISCreateInputSourceList(nil, true).takeRetainedValue() as NSArray
        for item in sources {
            let source = item as! TISInputSource
            guard inputSourceID(from: source) == targetID else { continue }
            return TISSelectInputSource(source) == noErr
        }
        return false
    }

    private func inputSourceID(from source: TISInputSource) -> String? {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    private func configureDoubaoVoiceShortcutIfNeeded() {
        let defaults = UserDefaults.standard
        var global = defaults.persistentDomain(forName: UserDefaults.globalDomain) ?? [:]
        var changed = false

        func set(_ key: String, _ value: Any) {
            if !NSDictionary(dictionary: global).isEqual(to: [key: value]) && "\(global[key] ?? "")" != "\(value)" {
                global[key] = value
                changed = true
            }
        }

        set("isStartASRShortcutEnable", true)
        set("isGloableASRShortcutEnable", true)
        set("asrShortcutKeyCode", Int(Self.fnTriggerMacKeyCode))
        set("asrShortcutModifierFlags", 0)
        set("asrShortcutKeyDisplay", "F18")
        set("asrLongPressShortcutKeyCode", Int(Self.fnTriggerMacKeyCode))
        set("asrLongPressShortcutModifierFlags", 0)
        set("asrLongPressShortcutKeyDisplay", "F18")

        if changed {
            defaults.setPersistentDomain(global, forName: UserDefaults.globalDomain)
            defaults.synchronize()
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("DoubaoImeSettings.asrLongPressShortcutKeyNotification"),
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("DoubaoImeSettings.enableStartASRShortcutNotification"),
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("DoubaoImeSettings.enableGloableASRShortcutNotification"),
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            appendDiagnostic("doubao shortcut configured: longPress F18")
        }
    }

    // MARK: - Helpers

    private func refreshStatusMessage() {
        if !accessibilityGranted {
            statusMessage = GuidedSystemPermission.accessibilityHint
            return
        }
        if !inputMonitoringGranted {
            statusMessage = monitoringState == .needsRestart
                ? NSLocalizedString("系统设置中的权限已更改，重启 AhaKey Studio 后生效。", comment: "")
                : NSLocalizedString("请在系统设置中开启 AhaKey Studio 的输入监控。", comment: "")
            return
        }

        guard isListening else {
            statusMessage = NSLocalizedString("语音键后台监听准备中。关闭窗口后，AhaKey Studio 也会继续驻留后台。", comment: "")
            return
        }

        if activeRouteSummary == Self.consumerVoiceRouteSummary {
            statusMessage = NSLocalizedString("后台监听已启动；Consumer Voice 语音键直接使用 macOS 听写。", comment: "")
            return
        }

        if activeRouteSummary == NSLocalizedString("未配置语音软件。", comment: "") {
            statusMessage = NSLocalizedString("后台监听已启动，但尚未配置语音键动作。", comment: "")
            return
        }

        statusMessage = NSLocalizedString("后台监听已启动。Fn/Globe 语音走 F19；macOS 原生与旧版 F18 会继续兼容。", comment: "")
    }

    static func buildRoutes(from draft: AhaKeyStudioDraft) -> [VoiceRoute] {
        var orderedRoutes: [VoiceRoute] = []
        let factoryF18 = VoiceTriggerBinding(keyCode: 79, modifiers: [])
        let fnF19 = VoiceTriggerBinding(keyCode: 80, modifiers: [])

        for mode in AhaKeyModeSlot.allCases {
            let voiceKey = draft.draft(for: mode).key(for: .voice)
            guard let preset = voiceKey.voicePreset,
                  preset.availableInV1,
                  let action = action(for: preset, shortcut: voiceKey.shortcut),
                  let binding = macBinding(for: voiceKey.shortcut)
            else { continue }

            orderedRoutes.append(
                VoiceRoute(
                    binding: binding,
                    action: action,
                    mode: mode,
                    compatibilityLabel: nil,
                    processingPolicy: voiceKey.voiceProcessingPolicy
                )
            )

            if action.isFunctionRelay, binding != fnF19 {
                orderedRoutes.append(
                    VoiceRoute(
                        binding: fnF19,
                        action: action,
                        mode: mode,
                        compatibilityLabel: NSLocalizedString("Fn F19 兼容", comment: ""),
                        processingPolicy: voiceKey.voiceProcessingPolicy
                    )
                )
            }

            if mode == .mode0, binding != factoryF18 {
                orderedRoutes.append(
                    VoiceRoute(
                        binding: factoryF18,
                        action: action,
                        mode: .mode0,
                        compatibilityLabel: NSLocalizedString("旧版 F18 兼容", comment: ""),
                        processingPolicy: voiceKey.voiceProcessingPolicy
                    )
                )
            }
        }

        return orderedRoutes
    }

    static var consumerVoiceRouteSummary: String {
        NSLocalizedString("Consumer Voice（macOS 听写）", comment: "")
    }

    static func routeSummary(for draft: AhaKeyStudioDraft, routes: [VoiceRoute]) -> String {
        if routes.isEmpty,
           AhaKeyModeSlot.allCases.contains(where: {
               draft.draft(for: $0).key(for: .voice).voicePreset == .systemDictation
           }) {
            return consumerVoiceRouteSummary
        }
        if routes.isEmpty {
            return NSLocalizedString("未配置语音软件。", comment: "")
        }
        return routes.map { route in
            let fallback = route.compatibilityLabel.map { " · \($0)" } ?? ""
            return "\(route.mode.title) \(route.action.title) ← \(route.binding.displayLabel)\(fallback)"
        }.joined(separator: " / ")
    }

    private static func action(for preset: VoicePreset, shortcut: ShortcutBinding) -> VoiceRouteAction? {
        switch preset {
        case .systemDictation: nil
        case .ahaTypeCloud: .macOSDictation
        case .macOSNative:
            .macOSDictation
        case .typeless:
            .functionRelay(appName: "Fn/Globe")
        case .wechat:
            .functionRelay(appName: "Fn/Globe")
        case .claudeCode:
            // Claude Code preset 复用 macOS 原生 ASR：录音 → 识别 → ⌘V 粘到当前光标。
            // 这样按键会被我们的 monitor 吃掉，不会漏到 Claude CLI 终端里变成 CSI 乱码。
            .macOSDictation
        case .kimiCode:
            .macOSDictation
        case .doubao:
            .functionRelay(appName: "Fn/Globe")
        case .custom:
            // A custom shortcut is physical passthrough, including F18/F19.
            // Fn translation remains available only through an explicit preset.
            nil
        case .codex:
            nil
        }
    }

    private static let doubaoInputSourceID = "com.bytedance.inputmethod.doubaoime.pinyin"
    private static let fnTriggerMacKeyCode: CGKeyCode = 79

    private func appendDiagnostic(_ message: String) {
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n"
        let url = diagnosticLogURL
        routeQueue.async {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: url.path) {
                    try line.data(using: .utf8)?.write(to: url)
                } else if let handle = try? FileHandle(forWritingTo: url) {
                    try handle.seekToEnd()
                    try handle.write(contentsOf: Data(line.utf8))
                    try handle.close()
                }
            } catch {
                voiceRelayLog.error("voice relay diagnostic write failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private var diagnosticLogURL: URL {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AhaKeyConfig/diagnostics", isDirectory: true)
        return directory.appendingPathComponent("voice-relay.log")
    }
}

private func normalizedModifierSet(from flags: CGEventFlags) -> Set<ShortcutModifier> {
    var modifiers = Set<ShortcutModifier>()
    if flags.contains(.maskControl) {
        modifiers.insert(.control)
    }
    if flags.contains(.maskAlternate) {
        modifiers.insert(.option)
    }
    if flags.contains(.maskShift) {
        modifiers.insert(.shift)
    }
    if flags.contains(.maskCommand) {
        modifiers.insert(.command)
    }
    return modifiers
}

private func normalizedModifierSet(from flags: NSEvent.ModifierFlags) -> Set<ShortcutModifier> {
    var modifiers = Set<ShortcutModifier>()
    if flags.contains(.control) {
        modifiers.insert(.control)
    }
    if flags.contains(.option) {
        modifiers.insert(.option)
    }
    if flags.contains(.shift) {
        modifiers.insert(.shift)
    }
    if flags.contains(.command) {
        modifiers.insert(.command)
    }
    return modifiers
}

private func macBinding(for shortcut: ShortcutBinding) -> VoiceTriggerBinding? {
    guard let keyCode = macKeyCode(forHIDUsage: shortcut.keyCode) else { return nil }
    return VoiceTriggerBinding(keyCode: keyCode, modifiers: Set(shortcut.modifiers))
}

private func macKeyName(for keyCode: CGKeyCode) -> String {
    switch keyCode {
    case 122: return "F1"
    case 120: return "F2"
    case 99: return "F3"
    case 118: return "F4"
    case 96: return "F5"
    case 97: return "F6"
    case 98: return "F7"
    case 100: return "F8"
    case 101: return "F9"
    case 109: return "F10"
    case 103: return "F11"
    case 111: return "F12"
    case 105: return "F13"
    case 107: return "F14"
    case 113: return "F15"
    case 106: return "F16"
    case 64: return "F17"
    case 79: return "F18"
    case 80: return "F19"
    case 36: return "Return"
    case 53: return "Escape"
    case 51: return "Delete"
    case 48: return "Tab"
    case 49: return "Space"
    case 57: return "CapsLock"
    case 117: return "ForwardDelete"
    case 124: return "→"
    case 123: return "←"
    case 125: return "↓"
    case 126: return "↑"
    case 0 ... 25:
        let letters: [CGKeyCode: String] = [
            0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G",
            4: "H", 34: "I", 38: "J", 40: "K", 37: "L", 46: "M", 45: "N",
            31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U",
            9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z",
        ]
        return letters[keyCode] ?? "Key \(keyCode)"
    default:
        return "Key \(keyCode)"
    }
}

private func macKeyCode(forHIDUsage hidCode: UInt8) -> CGKeyCode? {
    switch hidCode {
    case HIDUsage.f1: return 122
    case HIDUsage.f2: return 120
    case HIDUsage.f3: return 99
    case HIDUsage.f4: return 118
    case HIDUsage.f5: return 96
    case HIDUsage.f6: return 97
    case HIDUsage.f7: return 98
    case HIDUsage.f8: return 100
    case HIDUsage.f9: return 101
    case HIDUsage.f10: return 109
    case HIDUsage.f11: return 103
    case HIDUsage.f12: return 111
    case HIDUsage.f13: return 105
    case HIDUsage.f14: return 107
    case HIDUsage.f15: return 113
    case HIDUsage.f16: return 106
    case HIDUsage.f17: return 64
    case HIDUsage.f18: return 79
    case HIDUsage.f19: return 80
    case HIDUsage.enter: return 36
    case HIDUsage.escape: return 53
    case HIDUsage.backspace: return 51
    case HIDUsage.tab: return 48
    case HIDUsage.space: return 49
    case HIDUsage.capsLock: return 57
    case HIDUsage.deleteForward: return 117
    case HIDUsage.rightArrow: return 124
    case HIDUsage.leftArrow: return 123
    case HIDUsage.downArrow: return 125
    case HIDUsage.upArrow: return 126
    case 0x04: return 0
    case 0x05: return 11
    case 0x06: return 8
    case 0x07: return 2
    case 0x08: return 14
    case 0x09: return 3
    case 0x0A: return 5
    case 0x0B: return 4
    case 0x0C: return 34
    case 0x0D: return 38
    case 0x0E: return 40
    case 0x0F: return 37
    case 0x10: return 46
    case 0x11: return 45
    case 0x12: return 31
    case 0x13: return 35
    case 0x14: return 12
    case 0x15: return 15
    case 0x16: return 1
    case 0x17: return 17
    case 0x18: return 32
    case 0x19: return 9
    case 0x1A: return 13
    case 0x1B: return 7
    case 0x1C: return 16
    case 0x1D: return 6
    case 0x1E: return 18
    case 0x1F: return 19
    case 0x20: return 20
    case 0x21: return 21
    case 0x22: return 23
    case 0x23: return 22
    case 0x24: return 26
    case 0x25: return 28
    case 0x26: return 25
    case 0x27: return 29
    default:
        return nil
    }
}
