import Darwin
import Foundation

/// OpenCode V2 loads a default Plugin.define definition and its event subscription.
public struct OpenCodeStatusHooks {
    public static let hookArgument = "OpenCodeStatus"
    public typealias DependencyInstaller = (URL) throws -> Void

    public let configurationURL: URL
    private let packageURL: URL
    private let script: Data
    private let dependencyInstaller: DependencyInstaller

    public enum Failure: Error { case invalidPath, conflictingFile, dependencyInstallationFailed }

    public init(home: URL, configHome: String? = nil, entryPath: String,
                dependencyInstaller: @escaping DependencyInstaller = OpenCodeStatusHooks.installDependency) throws {
        guard entryPath.hasPrefix("/"), configHome.map({ $0.hasPrefix("/") }) ?? true,
              ![entryPath, configHome ?? ""].joined().unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw Failure.invalidPath }
        let config = configHome.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(".config")
        configurationURL = config.appendingPathComponent("opencode/plugins/ahakey-studio.js")
        packageURL = config.appendingPathComponent("opencode/package.json")
        self.dependencyInstaller = dependencyInstaller
        let executable = String(decoding: try JSONEncoder().encode(entryPath), as: UTF8.self)
        script = Data("""
            import { Plugin } from "@opencode/plugin";
            import { spawn } from "node:child_process";

            export default Plugin.define({
              id: "ahakey-studio",
              setup(ctx) {
                const controller = new AbortController();
                void (async () => {
                  for await (const event of ctx.event.subscribe({ signal: controller.signal })) {
                    const value = event.properties;
                    const status = event.type === "session.status" ? value?.status?.type
                      : event.type === "session.idle" ? "idle"
                      : event.type === "session.retry.scheduled" ? "retry"
                      : event.type === "session.deleted" ? "deleted" : undefined;
                    const session = status === "deleted" ? value?.info?.id : value?.sessionID ?? value?.info?.id;
                    if (typeof session !== "string" || !["busy", "retry", "idle", "deleted"].includes(status)) continue;
                    try {
                      const child = spawn(\(executable), ["hook", "\(Self.hookArgument)"], { stdio: ["pipe", "ignore", "ignore"] });
                      child.on("error", () => {});
                      child.stdin.on("error", () => {});
                      child.stdin.end(JSON.stringify({ status, session_id: session }));
                    } catch {}
                  }
                })().catch(() => {});
                return () => controller.abort();
              },
            });
            """.utf8)
    }

    public func isConfigured() -> Bool {
        (try? installedScript()) == script && declaresV2Dependency() && FileManager.default.fileExists(atPath: installedDependencyURL.path)
    }

    public func update(install: Bool) throws {
        if let current = try installedScript(), current != script {
            guard Self.isOwnedPluginScript(current) else { throw Failure.conflictingFile }
            try FileManager.default.removeItem(at: configurationURL)
        }
        if !install {
            if (try? installedScript()) != nil { try FileManager.default.removeItem(at: configurationURL) }
            return
        }
        if (try? installedScript()) != script {
            let parent = configurationURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let stage = parent.appendingPathComponent(".ahakey-\(UUID().uuidString).tmp")
            defer { try? FileManager.default.removeItem(at: stage) }
            try script.write(to: stage, options: .withoutOverwriting)
            if link(stage.path, configurationURL.path) != 0 {
                let code = errno
                if code == EEXIST {
                    guard (try? installedScript()) == script else { throw Failure.conflictingFile }
                } else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
                }
            }
        }
        try installV2Dependency()
    }

    private var installedDependencyURL: URL {
        packageURL.deletingLastPathComponent().appendingPathComponent("node_modules/@opencode/plugin/package.json")
    }

    private func declaresV2Dependency() -> Bool {
        guard let data = try? Data(contentsOf: packageURL),
              let package = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dependencies = package["dependencies"] as? [String: Any],
              let version = dependencies["@opencode/plugin"] as? String else { return false }
        return !version.isEmpty
    }

    private func installV2Dependency() throws {
        if !declaresV2Dependency() {
            var package: [String: Any] = [:]
            if let data = try? Data(contentsOf: packageURL),
               let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                package = existing
            }
            var dependencies = package["dependencies"] as? [String: Any] ?? [:]
            dependencies["@opencode/plugin"] = "^2.0.0"
            package["dependencies"] = dependencies
            let data = try JSONSerialization.data(withJSONObject: package, options: [.prettyPrinted, .sortedKeys])
            try FileManager.default.createDirectory(at: packageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: packageURL, options: .atomic)
        }
        guard !FileManager.default.fileExists(atPath: installedDependencyURL.path) else { return }
        try dependencyInstaller(packageURL.deletingLastPathComponent())
        guard FileManager.default.fileExists(atPath: installedDependencyURL.path) else {
            throw Failure.dependencyInstallationFailed
        }
    }

    public static func installDependency(at directory: URL) throws {
        let process = Process()
        let completed = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["npm", "install", "--ignore-scripts", "--no-audit", "--no-fund", "--package-lock=false"]
        process.currentDirectoryURL = directory
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in completed.signal() }
        try process.run()
        guard completed.wait(timeout: .now() + 60) == .success else {
            process.terminate()
            throw Failure.dependencyInstallationFailed
        }
        guard process.terminationStatus == 0 else { throw Failure.dependencyInstallationFailed }
    }

    private static func isOwnedPluginScript(_ data: Data) -> Bool {
        guard let text = String(data: data, encoding: .utf8) else { return false }
        if text.contains("export const AhaKeyStudio") && !text.contains("Plugin.define") { return true }
        return text.contains("export default Plugin.define") && text.contains(#"id: "ahakey-studio""#)
    }

    private func installedScript() throws -> Data? {
        let file = configurationURL.path
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: file)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain
            && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError) { return nil }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue <= 32_768 else { throw Failure.conflictingFile }
        return try Data(contentsOf: configurationURL)
    }

    public static func stateRequest(from data: Data) -> [String: Any]? {
        guard data.count <= 1024,
              let payload = try? JSONDecoder().decode(Payload.self, from: data),
              WS3TaskMetadata(client: .openCode, session: payload.session_id, event: hookArgument) != nil else { return nil }
        return ["cmd": "state", "value": payload.status.state,
                "task": ["client": WS3TaskClient.openCode.rawValue, "session": payload.session_id, "event": hookArgument]]
    }

    private struct Payload: Decodable {
        enum Status: String, Decodable {
            case busy, retry, idle, deleted
            var state: Int {
                switch self {
                case .busy, .retry: return 7
                case .idle: return 5
                case .deleted: return 8
                }
            }
        }
        let status: Status
        let session_id: String
    }
}
