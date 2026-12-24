import AppKit
import AhaKeyConfigShared
import SwiftUI
import AVFoundation
import Speech
import UserNotifications
import VibeBar

struct AhaKeyConfigApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var bleManager = AhaKeyBLEManager()
    @StateObject private var updateManager = AppUpdateManager.shared
    @State private var vibeBarBridge = VibeBarBridge()
    @AppStorage(VibeBarVisibilityPreference.enabledKey) private var vibeBarEnabled = true

    init() {
        AppLanguageInitializer.applySystemLanguageIfNeeded()
    }

    var body: some Scene {
        WindowGroup("AhaKey Studio") {
            ContentView(bleManager: bleManager)
                .frame(minWidth: 1180, minHeight: 680)
                .onAppear {
                    appDelegate.preparePresentationTermination = { [weak manager = bleManager] in
                        guard let manager, manager.presentationRuntimeActive || manager.isChangingPresentation else { return }
                        await manager.studioPresentation.quiesce()
                    }
                    TaskForegroundBridge.shared.attach(bleManager)
                    updateManager.checkAutomaticallyIfNeeded()
                    vibeBarBridge.attach(bleManager: bleManager, onOpenMainWindow: { [weak appDelegate] in
                        appDelegate?.reopenMainWindow()
                    }, onOpenDestination: { [weak appDelegate] destination in
                        appDelegate?.openStudio(destination)
                    })
                    if vibeBarEnabled {
                        VibeBarController.shared.start(state: vibeBarBridge.state) {
                            UserDefaults.standard.set(false, forKey: VibeBarVisibilityPreference.enabledKey)
                        }
                    }
                }
                .onChange(of: vibeBarEnabled) { enabled in
                    if enabled {
                        VibeBarController.shared.start(state: vibeBarBridge.state) {
                            UserDefaults.standard.set(false, forKey: VibeBarVisibilityPreference.enabledKey)
                        }
                    } else {
                        VibeBarController.shared.stop()
                    }
                }
        }
        .windowStyle(.titleBar)
        .commands {
            // 主程序只有一个工作区，禁用 Command-N，避免 WindowGroup 累积多个完整视图树。
            CommandGroup(replacing: .newItem) { }
        }

        if #available(macOS 13.0, *) {
            MenuBarExtra("AhaKey", systemImage: "keyboard") {
                Button(NSLocalizedString("打开主窗口", comment: "")) {
                    appDelegate.reopenMainWindow()
                }

                Divider()

                Button(NSLocalizedString("退出 AhaKey Studio", comment: "")) {
                    NSApp.terminate(nil)
                }
            }
        }
    }
}

@main
enum AhaKeyEntryPoint {
    @MainActor
    static func main() {
        if CommandLine.arguments.count == 2, CommandLine.arguments[1] == "--verify-input-monitor" {
            InputMonitoringEventProbe.run()
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--permission-status-json" {
            guard UUID(uuidString: CommandLine.arguments[2]) != nil else { exit(2) }
            let snapshot = SystemPermissionSnapshot.capture(nonce: CommandLine.arguments[2])
            guard let data = try? JSONEncoder().encode(snapshot) else { exit(1) }
            FileHandle.standardOutput.write(data)
            return
        }
        #if DEBUG
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--render-permission-guide" {
            do { try renderPermissionGuidePreview(to: URL(fileURLWithPath: CommandLine.arguments[2])) }
            catch { exit(1) }
            return
        }
        #endif
        StudioPreferencesMigration.run()
        AhaKeyConfigApp.main()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var preparePresentationTermination: (@MainActor () async -> Void)?
    private var waitingForPresentationTermination = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard FirmwareFlashActivity.shared.preventsApplicationTermination else {
            guard let preparePresentationTermination else { return .terminateNow }
            guard !waitingForPresentationTermination else { return .terminateLater }
            waitingForPresentationTermination = true
            Task { @MainActor in
                await preparePresentationTermination()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }

        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = NSLocalizedString("固件正在擦除或写入", comment: "")
        alert.informativeText = NSLocalizedString("此时退出可能导致键盘无法启动。请等待烧录完成或明确失败后再退出 AhaKey Studio。", comment: "")
        alert.addButton(withTitle: NSLocalizedString("继续烧录", comment: ""))
        alert.runModal()
        return .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 单实例：检查是否已有实例在运行
        let bundleID = Bundle.main.bundleIdentifier ?? "labs.aha.ahakeyconfig"
        let currentBundlePath = Bundle.main.bundlePath
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        if running.count > 1 {
            let otherInstances = running.filter { $0 != NSRunningApplication.current }
            let sameBundleInstance = otherInstances.first { app in
                app.bundleURL?.path == currentBundlePath
            }

            if let existing = sameBundleInstance {
                existing.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
                NSApp.terminate(nil)
                return
            }

            for stale in otherInstances {
                stale.terminate()
            }
        }

        // Updating a build must never silently revoke the user's microphone grant.

        UNUserNotificationCenter.current().delegate = self

        VoiceRelayService.shared.start()
        NativeSpeechTranscriptionService.shared.start()
        DispatchQueue.main.async {
            NSApp.windows.first(where: { $0.canBecomeMain })?.center()
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        VoiceRelayService.shared.refreshPermissions(onlyIfChanged: true)
        NativeSpeechTranscriptionService.shared.refreshPermissions(onlyIfChanged: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            reopenMainWindow()
        }
        return true
    }

    func reopenMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let mainWindow = NSApp.windows.first(where: {
            $0.canBecomeMain && $0.title == "AhaKey Studio" && $0.frame.width >= 500 && !$0.isMiniaturized
        }) {
            mainWindow.makeKeyAndOrderFront(nil)
        } else if let mainWindow = NSApp.windows.first(where: {
            $0.canBecomeMain && $0.title == "AhaKey Studio" && $0.frame.width >= 500
        }) {
            mainWindow.deminiaturize(nil)
            mainWindow.makeKeyAndOrderFront(nil)
        }
    }

    func openStudio(_ destination: StudioDestination) {
        reopenMainWindow()
        NotificationCenter.default.post(name: .ahaKeyStudioOpenDestination, object: destination)
    }
}
