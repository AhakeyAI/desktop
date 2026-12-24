import XCTest
@testable import AhaKeyConfigShared

@MainActor
final class K1RouteInitializationTests: XCTestCase {
    private final class Keyboard {
        var routes: [K1OutputRoute]?
        var staged = Data()
        var commands: [K1OutputRouteCommand] = []
        var loseCommitReply = false
        var refuseCommit = false
        var restoreState: K1RestoreState?
        var afterChunk: (() -> Void)?
        enum Failure: Error { case lostReply }
        private func le(_ value: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        func exchange(_ command: K1OutputRouteCommand) throws -> Data {
            commands.append(command)
            let id = le(command.correlation)
            var status: UInt8 = 0
            let fields: [UInt8]
            switch command {
            case .restoreStatus:
                let state = restoreState ?? (routes == nil ? .storageUnavailable : .never)
                status = state == .storageUnavailable ? 1 : 0
                let attempt: UInt32 = [.incomplete, .inProgress, .complete].contains(state) ? 1 : 0
                fields = id + [state.rawValue] + le(attempt)
            case .capability: fields = id + [3, 4]
            case .begin(_, let selector, let length, _):
                XCTAssertEqual(selector, 0xFF); XCTAssertEqual(length, 408)
                staged = Data(); fields = id + id + [0, 0]
            case .chunk(_, let selector, let offset, let bytes):
                XCTAssertEqual(selector, 0xFF)
                XCTAssertEqual(Int(offset), staged.count)
                staged.append(bytes)
                fields = id + [selector] + Array(le(UInt32(staged.count)).prefix(2)) + [UInt8(bytes.count)]
                afterChunk?()
            case .commit(_, let selector):
                XCTAssertEqual(selector, 0xFF); XCTAssertEqual(staged.count, 408)
                if refuseCommit { status = 1; fields = id }
                else {
                    routes = (0..<4).map { K1OutputRoute(serialized: staged.subdata(in: ($0 * 102)..<(($0 + 1) * 102)))! }
                    if loseCommitReply { throw Failure.lostReply }
                    fields = id + [selector] + le(WS3ResourcePayload.checksum(staged))
                }
            case .read(_, let mode, let offset, let count):
                if let routes {
                    let bytes = routes[Int(mode)].serialized
                    fields = id + [mode, offset, 102, 0] + le(WS3ResourcePayload.checksum(bytes)) +
                        Array(bytes[Int(offset)..<(Int(offset) + Int(count))])
                } else { status = 1; fields = id }
            default: XCTFail("No reset or unrelated write belongs to initialization"); throw Failure.lostReply
            }
            return Data([0xAA, 0xBB, 0x9E, status, 1, command.subcommand] + fields + [0xCC, 0xDD])
        }
        var mutations: [K1OutputRouteCommand] { commands.filter { [0x20, 0x21, 0x22].contains($0.subcommand) } }
        var commits: Int { commands.filter { $0.subcommand == 0x22 }.count }
    }
    private func ordinary() -> K1RouteInitialization.Inputs {
        let keys = (UInt8(0)..<4).map { mode in
            OrdinaryKeyReadback(mode: mode, keyIndex: 0, actionType: mode == 3 ? 0 : 0x73,
                action: mode == 3 ? Data() : Data([0x6D]), description: Data("keep".utf8))
        }
        return .init(voiceState: 3, keys: keys)!
    }
    func testInitializeUsesSingle408ByteCommitAndVerifiesEveryMode() async throws {
        let keyboard = Keyboard(), input = ordinary()
        let baseline = try await K1RouteInitialization.prepare(checkSession: {}, exchange: keyboard.exchange, readInputs: { input })
        let actual = try await K1RouteInitialization.initialize(baseline: baseline, userConfirmed: true,
            maximumRequestBytes: 20, checkSession: {}, exchange: keyboard.exchange, readInputs: { input })
        XCTAssertEqual(actual, input.routes)
        XCTAssertEqual(keyboard.commits, 1)
        XCTAssertEqual(keyboard.staged.count, 408)
        XCTAssertTrue(keyboard.commands.allSatisfy { $0.request!.count <= 20 })
    }
    func testLostCommitReplyRecoversOnlyByReadingAndNeverRepeatsMutation() async throws {
        let keyboard = Keyboard(), input = ordinary()
        let baseline = try await K1RouteInitialization.prepare(checkSession: {}, exchange: keyboard.exchange, readInputs: { input })
        keyboard.loseCommitReply = true
        let actual = try await K1RouteInitialization.initialize(baseline: baseline, userConfirmed: true,
            maximumRequestBytes: 62, checkSession: {}, exchange: keyboard.exchange, readInputs: { input })
        XCTAssertEqual(actual, input.routes)
        XCTAssertEqual(keyboard.commits, 1)
    }
}
