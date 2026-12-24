import XCTest
@testable import AhaKeyConfigShared

final class CompactResourceProtocolTests: XCTestCase {
    private func photographicPayload() throws -> WS3ResourcePayload {
        let frames = (0..<12).map { frame -> Data in
            var pixels = Data()
            for i in 0..<12800 {
                let color = UInt16(truncatingIfNeeded: i*37+frame*513)
                pixels.append(contentsOf: [UInt8(color >> 8), UInt8(color & 255)])
            }
            return pixels
        }
        return try WS3ResourcePayload(entryID: 15, frames: frames)
    }

    func testNineByteChunkACKCannotBeMistakenForFiveByteACR4ACK() {
        let command = CompactResourceCommand(.chunk, token: 0xDDCCBBAA,
            fields: ACR4Command.le(16) + Data([1, 0]))
        let fields = ACR4Command.le(17) + Data([1]) + ACR4Command.le(0xDDCC)
        var frame = Data([0xAA, 0xBB, 0x9E, 0, 3, 0x42, 9])
        frame.append(ACR4Command.le(command.token)); frame.append(fields); frame.append(contentsOf: [0xCC, 0xDD])
        XCTAssertNotNil(CompactResourceReply(frame: frame, command: command))
        XCTAssertNil(ACR4Reply(frame: frame, command: ACR4Command(.chunk, token: command.token, fields: command.fields)))
        XCTAssertTrue(DeviceResponseMatcher.matches(request: command.request, expectedCommand: 0x9E, response: frame))
        for split in 1..<frame.count {
            var decoder = DeviceNotificationFramer(); decoder.expectResponse(to: command.request)
            let first = decoder.append(Data(frame.prefix(split)), at: 1)
            XCTAssertEqual(first + decoder.append(Data(frame.dropFirst(split)), at: 1.1), [frame])
        }
        var truncated = frame; truncated[6] = 5; truncated.removeSubrange(16..<20)
        XCTAssertNil(CompactResourceReply(frame: truncated, command: command))
    }

    func testCompactWritesRequireTheirOwnProofAndCannotBorrowACR4Proof() throws {
        let command = CompactResourceCommand(.cancel, token: 1)
        let profile = FirmwareCapabilityProfile.catalogResponse(Data([0xAA, 0xBB, 0x9F, 0] + Array(FirmwareCapabilityProfile.ws2CatalogKey.utf8) + [0xCC, 0xDD]))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(command.request, profile: profile, confirmedWrite: .negotiatedResource,
            ws3DisplayReadbackVerified: true, acr4ReadbackVerified: true))
        XCTAssertTrue(ConfigurationCommandPolicy.permits(command.request, profile: profile, confirmedWrite: .negotiatedResource,
            ws3DisplayReadbackVerified: true, compactReadbackVerified: true))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(command.request, profile: nil, confirmedWrite: .negotiatedResource,
            ws3DisplayReadbackVerified: true, compactReadbackVerified: true))
    }

    @MainActor
    func testLargeArtworkNegotiatesCompactAndLegacyFallbackNeverBegins() async throws {
        let payload = try photographicPayload()
        var versions: [UInt8] = []
        let selected = try await ConfirmedNegotiatedResourceUpload.prepare(payload: payload) { wire in
            versions.append(wire[3])
            let command = try XCTUnwrap(CompactResourceCommand(request: wire))
            let fields = Data(Array("ACR3".utf8) + [15, 0]) + ACR4Command.le(50000) + Data([128, 7, 8, 12])
            return Data([0xAA, 0xBB, 0x9E, 0, 3, 0x40, 14]) + ACR4Command.le(command.token) + fields + Data([0xCC, 0xDD])
        }
        XCTAssertEqual(selected?.object.format, .compact)
        XCTAssertLessThanOrEqual(selected?.object.bytes.count ?? Int.max, 50000)
        XCTAssertEqual(versions, [3])
        versions = []
        let small = try WS3ResourcePayload(entryID: 0, frames: [Data(count: 25600)])
        let unsupported = try await ConfirmedNegotiatedResourceUpload.prepare(payload: small) { wire in
            versions.append(wire[3]); XCTAssertEqual(wire[4], 0x40)
            return Data([0xAA, 0xBB, 0x9E, 1, wire[3], 0x40]) + wire.subdata(in: 5..<9) + Data([0xCC, 0xDD])
        }
        XCTAssertNil(unsupported); XCTAssertEqual(versions, [4, 3])
    }
}
