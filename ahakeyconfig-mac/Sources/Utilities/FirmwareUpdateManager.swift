import AhaKeyConfigShared
import Foundation

struct FirmwareReleaseLookup {
    let revision: Int
    let release: FirmwareReleaseCatalog.Entry?
}

/// Automatic checks refresh the verified catalog before consulting their cache.
/// They never acquire BLE ownership, download an image or begin flashing.
@MainActor
final class FirmwareUpdateManager: ObservableObject {
    @Published private(set) var availableRelease: FirmwareReleaseCatalog.Entry?
    private var dismissedKeys: Set<String> = []
    private var checkedReleases: [String: FirmwareReleaseCatalog.Entry?] = [:]
    private var activeKey: String?
    private var generation: UInt = 0
    private let lookup: (String) async -> FirmwareReleaseLookup

    init(lookup: @escaping (String) async -> FirmwareReleaseLookup = { key in
        let library = FirmwareReleaseLibrary(identity: .key(key))
        await library.load()
        if library.canRefresh { await library.refresh() }
        return FirmwareReleaseLookup(revision: library.catalog?.value.revision ?? 0, release: library.newerRelease)
    }) {
        self.lookup = lookup
    }

    func check(catalogKey: String?) async {
        generation += 1
        let currentGeneration = generation
        activeKey = catalogKey
        availableRelease = nil
        guard let catalogKey else { return }
        let result = await lookup(catalogKey)
        guard !Task.isCancelled, currentGeneration == generation, activeKey == catalogKey else { return }
        let cacheKey = "\(catalogKey)#\(result.revision)"
        if let cached = checkedReleases[cacheKey] {
            if let cached, !dismissedKeys.contains(cached.key) { availableRelease = cached }
            return
        }
        checkedReleases.updateValue(result.release, forKey: cacheKey)
        if let release = result.release, !dismissedKeys.contains(release.key) { availableRelease = release }
    }

    func dismiss() {
        if let release = availableRelease { dismissedKeys.insert(release.key) }
        availableRelease = nil
    }
}
