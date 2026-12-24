import XCTest
@testable import AhaKeyConfigShared

final class WS3PresentationProtocolTests: XCTestCase {
    func testModeSingleAndHeartbeatWireContracts() {
        XCTAssertEqual(WS3PresentationCommand.setMode(.single).request, Data([0xAA, 0xBB, 0x98, 0, 0xCC, 0xDD]))
        XCTAssertEqual(WS3PresentationCommand.setMode(.multi).request, Data([0xAA, 0xBB, 0x98, 1, 0xCC, 0xDD]))
        XCTAssertEqual(WS3PresentationCommand.single(state: 8).request, Data([0xAA, 0xBB, 0x90, 8, 0xCC, 0xDD]))
        XCTAssertNil(WS3PresentationCommand.single(state: 9).request)
        XCTAssertNil(WS3PresentationCommand.single(state: 255).request)
        XCTAssertEqual(WS3PresentationCommand.heartbeat.request, Data([0xAA, 0xBB, 0x9A, 0xCC, 0xDD]))
    }
}
