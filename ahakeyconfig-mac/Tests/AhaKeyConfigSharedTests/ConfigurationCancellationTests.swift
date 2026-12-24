import XCTest
@testable import AhaKeyConfigShared

final class ConfigurationCancellationTests: XCTestCase {
    private func key(_ usage: UInt8) -> OrdinaryKeyReadback {
        .init(mode: 0, keyIndex: 1, actionType: 0x73, action: Data([usage]), description: Data("Key".utf8))
    }
    @MainActor
    func testCancellationAfterActionAckCannotSendDescriptionOrSave() async {
        var writes: [Data] = []
        let baseline = key(0x28)
        let target = OrdinaryKeyReadback(mode: 0, keyIndex: 1, actionType: 0x73, action: Data([0x29]), description: Data("New".utf8))
        let task = Task {
            do {
                _ = try await ConfirmedOrdinaryKeySetting.run(baseline: baseline, target: target, checkSession: {}, read: { baseline }, voiceState: { 3 }, write: { request in
                    writes.append(request)
                    withUnsafeCurrentTask { $0?.cancel() }
                })
                XCTFail("cancelled partial write succeeded")
            } catch { XCTAssertTrue(error is CancellationError) }
        }
        await task.value
        XCTAssertEqual(writes, [OrdinaryKeyConfiguration.actionRequest(target)!])
    }
}
