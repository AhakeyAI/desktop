import XCTest
@testable import AhaKeyConfigShared

final class K1RouteTransportTests: XCTestCase {
    private let profile = FirmwareCapabilityProfile(identity: .knownWS2Catalog)
    func testRequestDecodeRoundTripsEveryRegisteredSubcommandAndRejectsTruncation() throws {
        let commands: [K1OutputRouteCommand] = [.capability(nonce: 1), .read(nonce: 2, mode: 3, offset: 84, count: 18),
            .begin(nonce: 3, selector: 2, length: 102, checksum: 0x12345678),
            .chunk(token: 3, selector: 2, offset: 0, bytes: Data([1, 2, 3])), .commit(token: 3, selector: 2),
            .restoreStatus(nonce: 4), .startRestore(nonce: 5), .startRestoreV2(nonce: 6, expectedNextAttempt: 7)]
        for command in commands {
            let request = try XCTUnwrap(command.request)
            XCTAssertEqual(K1OutputRouteCommand(request: request), command)
            for length in 0..<request.count { XCTAssertNil(K1OutputRouteCommand(request: request.prefix(length))) }
            var trailing = request; trailing.insert(0, at: trailing.count - 2)
            XCTAssertNil(K1OutputRouteCommand(request: trailing))
        }
    }
    func testOrdinaryCatalogNeverAloneAuthorizesNewRouteReadsOrWrites() throws {
        let begin = try XCTUnwrap(K1OutputRouteCommand.begin(nonce: 1, selector: 2, length: 102, checksum: 0).request)
        XCTAssertFalse(ConfigurationCommandPolicy.permits(begin, profile: profile, confirmedWrite: .k1Route))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(begin, profile: profile, k1RouteReadbackVerified: true))
        XCTAssertTrue(ConfigurationCommandPolicy.permits(begin, profile: profile, confirmedWrite: .k1Route, k1RouteReadbackVerified: true))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(begin, profile: .legacyAfterStatusReadback(), confirmedWrite: .k1Route, k1RouteReadbackVerified: true))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(K1OutputRouteCommand.read(nonce: 1, mode: 0, offset: 0, count: 42).request!, profile: profile))
        XCTAssertTrue(ConfigurationCommandPolicy.permits(K1OutputRouteCommand.capability(nonce: 1).request!, profile: profile))
        XCTAssertTrue(ConfigurationCommandPolicy.permits(K1OutputRouteCommand.restoreStatus(nonce: 1).request!, profile: profile))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(K1OutputRouteCommand.startRestore(nonce: 1).request!, profile: profile, confirmedWrite: .k1Route, k1RouteReadbackVerified: true))
    }
}
