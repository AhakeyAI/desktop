import XCTest
@testable import AhaKeyConfigShared

final class ACR4ResourceProtocolTests: XCTestCase {
    func testTwelveFrameGoldenMatchesFrozenPythonReferenceWithoutDroppingPixels() throws {
        let colors: [[UInt8]] = [[0xF8, 0], [7, 0xE0], [0, 0x1F], [0xFF, 0xFF]]
        let frames = (0..<12).map { index -> Data in
            var frame = Data()
            for y in 0..<80 { for _ in 0..<160 { frame.append(contentsOf: colors[(y / 10 + index) % 4]) } }
            return frame
        }
        let payload = try WS3ResourcePayload(entryID: 15, frames: frames)
        let object = ACR4ResourceObject(payload: payload)
        // Independent upstream reference tool, archived CA240DC1/pattern12.cp2.
        XCTAssertEqual(object.bytes.count, 3784)
        XCTAssertEqual(object.expandedBytes, 344064)
        XCTAssertEqual(object.expandedCRC, 2931802504)
        XCTAssertEqual(WS3ResourcePayload.checksum(object.bytes), 2622512252)
        XCTAssertEqual(object.frames, 12)
        let raw = ACR4ResourceObject(payload: payload, forceRaw: true)
        XCTAssertEqual(raw.bytes.count, 307240)
        XCTAssertEqual(raw.expandedCRC, object.expandedCRC)
        XCTAssertEqual(raw.bytes[4], 1); XCTAssertEqual(object.bytes[4], 3)
        for i in 0..<12 {
            let start = 16 + i * 25602
            XCTAssertEqual(raw.bytes.subdata(in: (start+2)..<(start+25602)), frames[i])
        }
        XCTAssertNotEqual(object.expandedCRC, payload.crc32, "AT03 descriptor participates in the expanded checksum")
    }

    func testCommandBoundsAndVersionSeparation() throws {
        let object = ACR4ResourceObject(payload: try WS3ResourcePayload(entryID: 0, frames: [Data(count: 25600)]))
        let begin = ACR4Command(.begin, token: 1, fields: Data([0]) + ACR4Command.le(UInt32(object.bytes.count)) +
            ACR4Command.le(WS3ResourcePayload.checksum(object.bytes)) + object.bytes.prefix(16))
        XCTAssertEqual(ACR4Command(request: begin.request), begin)
        var wrong = begin.request; wrong[25] = 9 // frame count exceeds the default slot's eight-frame limit
        XCTAssertNil(ACR4Command(request: wrong))
        for version: UInt8 in [1, 2, 3, 5] {
            var data = begin.request; data[3] = version; XCTAssertNil(ACR4Command(request: data))
        }
        let chunk = ACR4Command(.chunk, token: 1, fields: ACR4Command.le(16) + Data([128]) + Data(count: 128))
        XCTAssertEqual(chunk.request.count, 145)
        XCTAssertNotNil(ACR4Command(request: chunk.request))
        var bad = chunk.request; bad[14] = 127; XCTAssertNil(ACR4Command(request: bad))
        XCTAssertNil(ACR4Command(request: ACR4Command(.caps, token: 0).request))
        XCTAssertNil(ACR4Command(request: ACR4Command(.metadata, token: 1, fields: Data([19])).request))
    }

    func testF99DUnknownVersionErrorIsOnlyNegativeCapabilityEvidence() {
        let command = ACR4Command(.caps, token: 0x12345678)
        // Production 5fc01cf command_k1_route_error(version, sub, read_u32(d+3)).
        let frame = Data([0xAA, 0xBB, 0x9E, 1, 4, 0x40, 0, 0x78, 0x56, 0x34, 0xCC, 0xDD])
        XCTAssertTrue(command.isLegacyUnsupportedReply(frame))
        XCTAssertNil(ACR4Reply(frame: frame, command: command))
        XCTAssertTrue(DeviceResponseMatcher.matches(request: command.request, expectedCommand: 0x9E, response: frame))
        for split in 1..<frame.count {
            var decoder = DeviceNotificationFramer(); decoder.expectResponse(to: command.request)
            XCTAssertEqual(decoder.append(Data(frame.prefix(split)), at: 1) + decoder.append(Data(frame.dropFirst(split)), at: 1.1), [frame])
        }
        XCTAssertFalse(ACR4Command(.caps, token: 7).isLegacyUnsupportedReply(frame))
        XCTAssertFalse(ACR4Command(.commit, token: command.token).isLegacyUnsupportedReply(frame))
    }
}
