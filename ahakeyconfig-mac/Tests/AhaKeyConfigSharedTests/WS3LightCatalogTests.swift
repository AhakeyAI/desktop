import XCTest
@testable import AhaKeyConfigShared

@MainActor
final class WS3LightCatalogTests: XCTestCase {
    private func baseline(_ generation: UInt64 = 7) -> WS3DisplaySnapshot {
        .init(generation: generation, brightness: 35, resources: (UInt8(0)..<19).map {
            WS3ResourceReadback(id: $0, basic: .resourceBasic(userValid: false, writeState: .empty),
                integrity: .resourceIntegrity(frames: 0, bytes: 0, crc32: 0))!
        })
    }
    private func reply(_ request: Data, effect: UInt8? = nil) -> Data {
        let b = [UInt8](request)
        return Data([0xAA, 0xBB, 0x88, 0, 1, b[4], b[5], effect ?? UInt8((Int(b[4]) * 9 + Int(b[5])) % 17), 0xCC, 0xDD])
    }

    func testRejectedUnsupportedWrongSelectorAndMalformedStopWithoutPartialResult() async {
        let failures: [(Data, WS3LightCatalogError)] = [
            (Data([0xAA, 0xBB, 0x88, 1, 0xCC, 0xDD]), .rejected(1)),
            (Data([0xAA, 0xBB, 0x88, 0, 0xCC, 0xDD]), .unsupported),
            (Data([0xAA, 0xBB, 0x88, 0, 1, 3, 8, 5, 0xCC, 0xDD]), .invalidReply),
            (Data([0xAA, 0xBB, 0x88, 0, 1, 0, 3, 5, 9, 0xCC, 0xDD]), .invalidReply)
        ]
        for (bad, expected) in failures {
            var count = 0
            do {
                _ = try await ConfirmedWS3LightCatalog.read(baseline: baseline(), generation: 7, checkSession: {}, exchange: {
                    count += 1; return count == 4 ? bad : self.reply($0)
                })
                XCTFail()
            } catch { XCTAssertEqual(error as? WS3LightCatalogError, expected) }
            XCTAssertEqual(count, 4)
        }
    }

    func testSingleItemUpdatePreservesOtherReadingsAndRejectsStaleGeneration() throws {
        let rows = (0..<36).map { WS3SingleLightSnapshot(generation: 7, mode: UInt8($0 / 9), state: UInt8($0 % 9), effect: 0) }
        let catalog = try XCTUnwrap(WS3LightCatalogSnapshot(generation: 7, lights: rows))
        let updated = try XCTUnwrap(catalog.replacing(.init(generation: 7, mode: 2, state: 5, effect: 16)))
        XCTAssertEqual(updated.light(mode: 2, state: 5)?.effect, 16)
        XCTAssertEqual(updated.lights.filter { $0.effect == 0 }.count, 35)
        XCTAssertNil(catalog.replacing(.init(generation: 8, mode: 2, state: 5, effect: 1)))
        XCTAssertNil(catalog.light(mode: 4, state: 0))
    }
}
