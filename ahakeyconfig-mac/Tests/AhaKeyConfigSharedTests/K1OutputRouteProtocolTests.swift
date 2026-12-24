import XCTest
@testable import AhaKeyConfigShared

final class K1OutputRouteProtocolTests: XCTestCase {
    private let nonce: UInt32 = 0x04030201
    private func reply(_ sub: UInt8, _ fields: [UInt8], status: UInt8 = 0) -> Data {
        Data([0xAA, 0xBB, 0x9E, status, 1, sub] + fields + [0xCC, 0xDD])
    }
    func testCommitChecksSelectorAndExposesChecksumForReadbackVerification() {
        let command = K1OutputRouteCommand.commit(token: nonce, selector: 2)
        let ack = reply(0x22, [1, 2, 3, 4, 2, 0x78, 0x56, 0x34, 0x12])
        XCTAssertEqual(K1OutputRouteReply.parse(ack, for: command), .committed(checksum: 0x12345678))
        XCTAssertNil(K1OutputRouteReply.parse(ack, for: .commit(token: nonce, selector: 3)))
        XCTAssertEqual(K1OutputRouteReply.parse(reply(0x22, [1, 2, 3, 4], status: 1), for: command), .rejected)
    }
}
