import AhaKeyConfigShared
import CoreBluetooth
import Foundation

// ahakeyconfig-agent
//
// 两种运行模式（由首个参数决定）：
//   1. Daemon（无参数 / 只传 --socket）：常驻 LaunchAgent，维持 BLE 连接 + 监听 Unix socket
//        ahakeyconfig-agent [--socket /tmp/ahakey.sock]
//   2. Hook 子命令（首个参数为 hook）：Claude Code / Cursor / Codex / Kimi Code CLI 会 exec 本进程
//        ahakeyconfig-agent hook <EventName>
//      内部通过 Unix socket 联系常驻 daemon，并按需向 stdout 输出 Claude 决策 JSON。

let args = CommandLine.arguments

if args.dropFirst().elementsEqual(["--bluetooth-authorization"]) {
    print(CBCentralManager.authorization.rawValue)
    exit(EXIT_SUCCESS)
}

if args.dropFirst().elementsEqual(["hook", HookEntrySelfCheck.argument]) {
    let report = try JSONEncoder().encode(HookEntrySelfCheck.current)
    print(String(decoding: report, as: UTF8.self))
    exit(EXIT_SUCCESS)
}

if args.count >= 3, args[1] == "hook" {
    let event = args[2]
    if event.hasPrefix("Codex") {
        CodexHookHandler.dependencies.recordFixedEntryEvent = CodexHookInstallation().eventRecorder(executablePath: args[0])
    }
    exit(HookClient.run(event: event))
}

if URL(fileURLWithPath: args[0]).lastPathComponent == HookEntrySelfCheck.executableName {
    exit(EXIT_FAILURE)
}

// Daemon 模式
let socketPath: String
if let idx = args.firstIndex(of: "--socket"), idx + 1 < args.count {
    socketPath = args[idx + 1]
} else {
    socketPath = "/tmp/ahakey.sock"
}

let agent = AhaKeyAgent(socketPath: socketPath)
agent.onLog = { msg in
    let ts = ISO8601DateFormatter().string(from: Date())
    print("[\(ts)] \(msg)")
}
guard agent.startSocketListener() else {
    exit(EXIT_FAILURE)
}

// launchctl unload/stop can leave the system's HID connection alive. Allow a
// bounded, proven-runtime cleanup before releasing this process's BLE lock.
var terminating = false
var terminationSources: [DispatchSourceSignal] = []
for sig in [SIGTERM, SIGINT] {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    source.setEventHandler {
        guard !terminating else { return }
        terminating = true
        Task { @MainActor in
            await agent.prepareForTermination()
            exit(EXIT_SUCCESS)
        }
    }
    source.resume()
    terminationSources.append(source)
}

// 保持运行
RunLoop.main.run()
