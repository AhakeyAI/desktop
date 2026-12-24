import XCTest
@testable import AhaKeyConfigShared

@MainActor
final class RestoreRepeatV2Tests: XCTestCase {
    typealias Restore = RestoreInitializationTransaction
    private let baseline = Restore.Snapshot(handled: true, state: .complete, attempt: 7)!

    private func reply(_ command: K1OutputRouteCommand, state: K1RestoreState, attempt: UInt32,
                       handled: Bool = true) -> Data {
        let nonce = (0..<4).map { UInt8(truncatingIfNeeded: command.correlation >> ($0 * 8)) }
        let number = (0..<4).map { UInt8(truncatingIfNeeded: attempt >> ($0 * 8)) }
        return Data([0xAA, 0xBB, 0x9E, handled ? 0 : 1, command.request![3], command.subcommand] +
            nonce + [state.rawValue] + number + [0xCC, 0xDD])
    }

    func testRepeatUsesFreshNextAttemptExactlyOnceAndVerifiesDefaults() async throws {
        var requests: [K1OutputRouteCommand] = [], verified = 0
        let result = try await Restore.start(baseline: baseline, userConfirmed: true, usbPowerConfirmed: true,
            checkSession: {}, exchange: { command in
                requests.append(command)
                return self.reply(command, state: .complete, attempt: requests.count == 1 ? 7 : 8)
            }, writeStarted: {}, verifyDefaults: { verified += 1; return true })
        XCTAssertEqual(result, .verified(.init(handled: true, state: .complete, attempt: 8)!))
        XCTAssertEqual(requests.map(\.subcommand), [0x30, 0x31, 0x30, 0x30])
        let start = try XCTUnwrap(requests.first { $0.subcommand == 0x31 }?.request)
        XCTAssertEqual(start[3], 2)
        XCTAssertEqual(Array(start[9..<13]), [8, 0, 0, 0])
        XCTAssertEqual(verified, 1)
    }

    func testLostV2ReplyNeverResendsOrFallsBackToV1() async {
        var starts = 0
        do {
            _ = try await Restore.start(baseline: baseline, userConfirmed: true, usbPowerConfirmed: true,
                checkSession: {}, exchange: { command in
                    if command.subcommand == 0x31 {
                        starts += 1
                        XCTAssertEqual(command.request?[3], 2)
                        throw URLError(.networkConnectionLost)
                    }
                    XCTAssertEqual(starts, 0)
                    return self.reply(command, state: .complete, attempt: 7)
                }, writeStarted: {}, verifyDefaults: { XCTFail("unconfirmed restore"); return false })
            XCTFail("lost reply must remain unconfirmed")
        } catch { XCTAssertEqual(error as? Restore.Failure, .writeUnconfirmed) }
        XCTAssertEqual(starts, 1)
    }
}
