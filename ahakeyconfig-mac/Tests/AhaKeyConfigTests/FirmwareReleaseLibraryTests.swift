import AhaKeyConfigShared
import XCTest
@testable import AhaKeyConfig

final class FirmwareReleaseLibraryTests: XCTestCase {
    @MainActor
    func testHW2ReleaseSheetAgreesWithAcceptedRuntimeIdentity() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let contents = root.appendingPathComponent("Fixture.app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": "test.firmware-release-library",
            "CFBundleShortVersionString": "0.2.3"
        ], format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        let bundle = try XCTUnwrap(Bundle(url: contents.deletingLastPathComponent()))
        let key = FirmwareCapabilityProfile.hw2FeatureSyncCatalogKey
        let runtime = await FirmwareRuntimeCatalog(bundle: bundle, cacheURL: nil).snapshot()
        let frame = Data([0xAA, 0xBB, 0x9F, 0]) + Data(key.utf8) + Data([0xCC, 0xDD])
        XCTAssertTrue(runtime.profile(frame, hasValidStatus: true).isVerifiedProtocol)
        let library = FirmwareReleaseLibrary(bundle: bundle, identity: .key(key))
        await library.load()
        XCTAssertEqual(library.decision.state, .ready,
            "The release sheet must not label an accepted HW2 runtime as incompatible")
        XCTAssertTrue(library.candidates.isEmpty, "Engineering identity is not a public release artifact")
        for (identity, expected) in [
            (FirmwareCatalogIdentity.key(FirmwareCapabilityProfile.hw1SaveRepairCatalogKey), FirmwareCatalogState.ready),
            (.key("x1-c582-hw2-p1-1.0.1-r002"), .unknownKey("x1-c582-hw2-p1-1.0.1-r002")),
            (.legacy, .legacy), (.readFailed, .keyReadFailed)
        ] {
            let library = FirmwareReleaseLibrary(bundle: bundle, identity: identity)
            await library.load()
            XCTAssertEqual(library.decision.state, expected)
        }
    }
}
