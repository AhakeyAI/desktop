import XCTest
@testable import AhaKeyConfigShared

@MainActor
final class DeviceThemeTests: XCTestCase {
    private func reading(_ theme: AhaKeyDeviceTheme) -> Data {
        Data([0xAA, 0xBB, 0x88, 0, 4, 1, 3, theme.rawValue, 0x55, 0x49, 0xCC, 0xDD])
    }
    private let ack = Data([0xAA, 0xBB, 0x8E, 0, 0xCC, 0xDD])

    func testMatcherAcceptsNegativeProbeButNeverAnotherSelector() {
        let query = AhaKeyDeviceThemeProtocol.query
        XCTAssertTrue(DeviceResponseMatcher.matches(request: query, expectedCommand: 0x88, response: reading(.light)))
        XCTAssertTrue(DeviceResponseMatcher.matches(request: query, expectedCommand: 0x88,
            response: Data([0xAA, 0xBB, 0x88, 0, 0xCC, 0xDD])))
        XCTAssertFalse(DeviceResponseMatcher.matches(request: query, expectedCommand: 0x88,
            response: Data([0xAA, 0xBB, 0x88, 0, 0, 35, 0xCC, 0xDD])))
    }

    func testPolicyRequiresCurrentCapabilityAndNarrowGrantIncludingLegacy() {
        for profile: FirmwareCapabilityProfile? in [nil, .legacyAfterStatusReadback()] {
            XCTAssertTrue(ConfigurationCommandPolicy.permits(AhaKeyDeviceThemeProtocol.query, profile: profile))
            let request = AhaKeyDeviceThemeProtocol.set(.light)
            XCTAssertFalse(ConfigurationCommandPolicy.permits(request, profile: profile))
            XCTAssertFalse(ConfigurationCommandPolicy.permits(request, profile: profile, confirmedWrite: .deviceTheme))
            XCTAssertTrue(ConfigurationCommandPolicy.permits(request, profile: profile,
                confirmedWrite: .deviceTheme, deviceThemeReadbackVerified: true))
            XCTAssertFalse(ConfigurationCommandPolicy.permits(request + Data([0]), profile: profile,
                confirmedWrite: .deviceTheme, deviceThemeReadbackVerified: true))
        }
        XCTAssertFalse(WS3CommandOwnership.permits(ack, uploading: false, updating: false,
            grant: .ws3Display, themeActive: true))
        XCTAssertTrue(WS3CommandOwnership.permits(AhaKeyDeviceThemeProtocol.set(.light), uploading: false,
            updating: false, grant: .deviceTheme, themeActive: true))
        XCTAssertFalse(WS3CommandOwnership.permits(AhaKeyDeviceThemeProtocol.set(.light), uploading: true,
            updating: false, grant: .deviceTheme))
    }

    func testGenericAckOrBusyDoesNotAuthorizeSet() async {
        for reply in [Data([0xAA, 0xBB, 0x88, 0, 0xCC, 0xDD]),
                      Data([0xAA, 0xBB, 0x88, 1, 0xCC, 0xDD])] {
            var commands: [Data] = []
            do {
                _ = try await DeviceThemeTransaction.run(selection: .light, validate: {}, exchange: { request in
                    commands.append(request); return reply
                })
                XCTFail("unverified capability cannot write")
            } catch {}
            XCTAssertEqual(commands, [AhaKeyDeviceThemeProtocol.query])
        }
    }
}
