import XCTest
@testable import AhaKeyConfigShared

@MainActor
final class DeviceNameSubmissionTests: XCTestCase {
    func testDedicatedGrantAndExactNameShapeAreRequired() throws {
        let profile = FirmwareCapabilityProfile.catalogResponse(Data([0xAA, 0xBB, 0x9F, 0]) +
            Data(FirmwareCapabilityProfile.ws2CatalogKey.utf8) + Data([0xCC, 0xDD]))
        let request = try DeviceNameSubmission.request("Test")
        for profile in [profile, .legacyAfterStatusReadback()] {
            XCTAssertTrue(ConfigurationCommandPolicy.permits(request, profile: profile, confirmedWrite: .deviceName))
            XCTAssertFalse(ConfigurationCommandPolicy.permits(request, profile: profile))
            XCTAssertFalse(ConfigurationCommandPolicy.permits(Data([0xAA, 0xBB, 0x01, 0xFF, 0xCC, 0xDD]),
                profile: profile, confirmedWrite: .deviceName))
        }
        XCTAssertFalse(ConfigurationCommandPolicy.permits(request, profile: nil, confirmedWrite: .deviceName))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(Data([0xAA, 0xBB, 0x04, 0xCC, 0xDD]),
            profile: profile, confirmedWrite: .deviceName))
    }
}
