import Foundation

struct StudioDeviceScope: Equatable {
    let deviceID: String?

    init(_ deviceID: String?) {
        self.deviceID = deviceID.flatMap(UUID.init(uuidString:))?.uuidString
    }

    func key(_ base: String) -> String {
        base + ".device." + (deviceID ?? "unassigned")
    }

    func resourceURL(_ unscopedURL: URL) -> URL {
        unscopedURL.deletingLastPathComponent()
            .appendingPathComponent("devices", isDirectory: true)
            .appendingPathComponent(deviceID ?? "unassigned", isDirectory: true)
            .appendingPathComponent(unscopedURL.lastPathComponent)
    }
}
