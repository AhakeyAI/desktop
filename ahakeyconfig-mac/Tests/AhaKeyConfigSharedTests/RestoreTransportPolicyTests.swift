import XCTest
@testable import AhaKeyConfigShared

final class RestoreTransportPolicyTests: XCTestCase {
    func testLegacyRestoreStatusACKCompletesNegativeProbeButNeverProvesSupport() throws {
        let status = K1OutputRouteCommand.restoreStatus(nonce: 4)
        let request = try XCTUnwrap(status.request)
        for byte: UInt8 in [0, 1] {
            let ack = Data([0xAA, 0xBB, 0x9E, byte, 0xCC, 0xDD])
            for split in 1..<ack.count {
                var decoder = DeviceFrameDecoder()
                decoder.expectResponse(to: request)
                XCTAssertTrue(decoder.append(ack.prefix(split)).isEmpty)
                XCTAssertEqual(decoder.append(ack.dropFirst(split)), [ack])
            }
            XCTAssertTrue(DeviceResponseMatcher.matches(request: request, expectedCommand: 0x9E, response: ack))
            XCTAssertNil(K1OutputRouteReply.parse(ack, for: status))
            XCTAssertFalse(DeviceResponseMatcher.matches(
                request: K1OutputRouteCommand.startRestore(nonce: 4).request!, expectedCommand: 0x9E, response: ack))
        }
    }
}
