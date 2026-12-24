import XCTest
@testable import AhaKeyConfigShared

@MainActor
final class WS3ResourceMaintenanceTests: XCTestCase {
    nonisolated private static func resource(_ id: UInt8, state: WS3ResourceWriteState = .valid, crc: UInt32 = 0x1234) -> WS3ResourceReadback {
        let valid = state == .valid
        return WS3ResourceReadback(id: id, basic: .resourceBasic(userValid: valid, writeState: state),
            integrity: .resourceIntegrity(frames: valid ? 1 : 0, bytes: valid ? 28_672 : 0, crc32: valid ? crc : 0))!
    }
    private final class Firmware {
        var current = WS3ResourceMaintenanceTests.resource(18)
        var epoch: UInt64 = 7
        var requests: [Data] = []
        var rejected = false, badPostState = false
        var override: ((Data) throws -> Data?)?
        var baseline: WS3DisplaySnapshot {
            .init(generation: 7, brightness: 35, resources: (UInt8(0)..<19).map {
                if $0 == 8 { return WS3ResourceMaintenanceTests.resource(8, crc: 0xCAFEBABE) }
                return $0 == 18 ? current : WS3ResourceMaintenanceTests.resource($0, state: .empty)
            })
        }
        func exchange(_ request: Data) throws -> Data {
            requests.append(request)
            if let replacement = try override?(request) { return replacement }
            let b = [UInt8](request)
            if b[2] == 0x8D {
                if rejected { return Data([0xAA, 0xBB, 0x8D, 1, 0xCC, 0xDD]) }
                current = WS3ResourceMaintenanceTests.resource(18, state: badPostState ? .invalid : .empty)
                return Data([0xAA, 0xBB, 0x8D, 0, 0xCC, 0xDD])
            }
            if b[3] == 2 {
                return Data([0xAA, 0xBB, 0x88, 0, 2, b[4], current.userValid ? 1 : 0, current.writeState.rawValue, 0xCC, 0xDD])
            }
            var reply = Data([0xAA, 0xBB, 0x88, 0, 3, b[4], UInt8(truncatingIfNeeded: current.frames), UInt8(truncatingIfNeeded: current.frames >> 8)])
            for value in [current.payloadBytes, current.crc32] { reply.append(contentsOf: (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
            reply.append(contentsOf: [0xCC, 0xDD]); return reply
        }
        func restore(baseline: WS3DisplaySnapshot? = nil) async throws -> WS3ResourceReadback {
            try await ConfirmedWS3ResourceMaintenance.restoreDefault(entry: 18, baseline: baseline ?? self.baseline,
                generation: 7, checkSession: { guard self.epoch == 7 else { throw WS3ResourceMaintenanceError.unverifiedConnection } },
                exchange: { try self.exchange($0) })
        }
    }

    func testFreshDefaultIsNoWriteButInvalidMarkerCanBeRepaired() async throws {
        let io = Firmware(); io.current = Self.resource(18, state: .empty)
        _ = try await io.restore()
        XCTAssertEqual(io.requests.count, 2)
        XCTAssertTrue(io.requests.allSatisfy { $0[2] == 0x88 })
        io.requests = []; io.current = Self.resource(18, state: .invalid)
        _ = try await io.restore()
        XCTAssertEqual(io.requests.filter { $0[2] == 0x8D }.count, 1)
    }
}
