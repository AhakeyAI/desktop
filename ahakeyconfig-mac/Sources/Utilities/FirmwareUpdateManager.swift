import AhaKeyConfigShared
import Foundation

/// Automatic checks use the same authenticated catalog as the release library.
/// They never acquire BLE ownership, download an image or begin flashing.
@MainActor
final class FirmwareUpdateManager: ObservableObject {
    @Published private(set) var availableRelease: FirmwareReleaseCatalog.Entry?
    private var dismissedKeys: Set<String> = []
    private var checkedKeys: Set<String> = []
    private var activeKey: String?
    private let lookup: (String) async -> FirmwareReleaseCatalog.Entry?

    init(lookup: @escaping (String) async -> FirmwareReleaseCatalog.Entry? = { key in
        let library = FirmwareReleaseLibrary(identity: .key(key))
        await library.load()
        if library.canRefresh { await library.refresh() }
        return library.newerRelease
    }) {
        self.lookup = lookup
    }

    func check(catalogKey: String?) async {
        activeKey = catalogKey
        availableRelease = nil
        guard let catalogKey, !checkedKeys.contains(catalogKey) else { return }
        let release = await lookup(catalogKey)
        guard !Task.isCancelled, activeKey == catalogKey else { return }
        checkedKeys.insert(catalogKey)
        if let release, !dismissedKeys.contains(release.key) { availableRelease = release }
    }

    func dismiss() {
        if let release = availableRelease { dismissedKeys.insert(release.key) }
        availableRelease = nil
    }
}
