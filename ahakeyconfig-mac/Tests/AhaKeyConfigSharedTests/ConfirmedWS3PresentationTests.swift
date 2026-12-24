import XCTest
@testable import AhaKeyConfigShared

@MainActor
final class ConfirmedWS3PresentationTests: XCTestCase {
    private func reply(_ request: Data) -> Data {
        let b = [UInt8](request)
        if b[2] == 0x9F { return Data([0xAA, 0xBB, 0x9F, 0] + Array(FirmwareCapabilityProfile.ws2CatalogKey.utf8) + [0xCC, 0xDD]) }
        if b[2] == 0x88 {
            if b[3] == 0 { return Data([0xAA, 0xBB, 0x88, 0, 0, 35, 0xCC, 0xDD]) }
            if b[3] == 2 { return Data([0xAA, 0xBB, 0x88, 0, 2, b[4], 0, 0, 0xCC, 0xDD]) }
            return Data([0xAA, 0xBB, 0x88, 0, 3, b[4]] + Array(repeating: 0, count: 10) + [0xCC, 0xDD])
        }
        return Data([0xAA, 0xBB, b[2], 0, 0xCC, 0xDD])
    }

    func testGenericShortAckAndIncompleteReadbackCannotAuthorizeWrites() async {
        for failedCommand: UInt8 in [0x9F, 0x88] {
            var writes: [UInt8] = []
            do {
                try await ConfirmedWS3Presentation.activate(.multi, generation: 1, checkSession: {}, exchange: { request in
                    writes.append(request[2])
                    return request[2] == failedCommand ? Data([0xAA, 0xBB, failedCommand, 0, 0xCC, 0xDD]) : self.reply(request)
                })
                XCTFail("short ACK must not prove support")
            } catch {}
            XCTAssertFalse(writes.contains(0x98)); XCTAssertFalse(writes.contains(0x99))
        }
        var writes: [UInt8] = []
        do {
            try await ConfirmedWS3Presentation.activate(.multi, generation: 1, checkSession: {}, exchange: { request in
                writes.append(request[2])
                if request == WS3DisplayItem.resourceIntegrity(18).request { return Data([0xAA, 0xBB, 0x88, 1, 0xCC, 0xDD]) }
                return self.reply(request)
            })
            XCTFail("the last resource also must verify")
        } catch {}
        XCTAssertFalse(writes.contains(0x98))
    }
}
