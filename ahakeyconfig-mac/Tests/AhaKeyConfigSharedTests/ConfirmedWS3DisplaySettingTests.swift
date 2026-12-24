import XCTest
@testable import AhaKeyConfigShared

final class ConfirmedWS3DisplaySettingTests: XCTestCase {
    func testWireRangesAndOffIsSaveableButNotPreviewable() {
        XCTAssertEqual(WS3DisplaySetting.brightness(35).saveRequest, Data([0xAA, 0xBB, 0x8E, 0, 35, 0xCC, 0xDD]))
        XCTAssertEqual(WS3DisplaySetting.singleLight(mode: 3, state: 8, effect: 0).saveRequest, Data([0xAA, 0xBB, 0x8E, 1, 3, 8, 0, 0xCC, 0xDD]))
        XCTAssertEqual(WS3DisplayPreview.light(effect: 16, brightness: 100).request, Data([0xAA, 0xBB, 0x89, 1, 16, 100, 0xCC, 0xDD]))
        XCTAssertEqual(WS3DisplayPreview.stop.request, Data([0xAA, 0xBB, 0x89, 2, 0xCC, 0xDD]))
        XCTAssertNil(WS3DisplaySetting.brightness(0).saveRequest)
        XCTAssertNil(WS3DisplaySetting.brightness(101).saveRequest)
        XCTAssertNil(WS3DisplaySetting.singleLight(mode: 4, state: 8, effect: 0).saveRequest)
        XCTAssertNil(WS3DisplaySetting.singleLight(mode: 0, state: 9, effect: 0).saveRequest)
        XCTAssertNil(WS3DisplaySetting.singleLight(mode: 0, state: 0, effect: 17).saveRequest)
        XCTAssertNil(WS3DisplayPreview.light(effect: 0, brightness: 50).request)
        XCTAssertNil(WS3DisplayPreview.brightness(0).request)
    }
    @MainActor
    func testChangedBaselineAndUnknownEffectNeverWrite() async {
        var writes = 0
        do {
            _ = try await ConfirmedWS3DisplaySetting.run(target: .singleLight(mode: 2, state: 4, effect: 5), baseline: 1, checkSession: {}, read: { _ in 2 }, write: { _ in writes += 1 })
            XCTFail("External changes require reread")
        } catch { XCTAssertEqual(error as? ConfirmedWS3DisplaySetting.Failure, .changedBaseline) }
        do {
            _ = try await ConfirmedWS3DisplaySetting.run(target: .singleLight(mode: 0, state: 0, effect: 255), baseline: 255, checkSession: {}, read: { _ in XCTFail("invalid target must not read"); return 255 }, write: { _ in writes += 1 })
            XCTFail("unknown target")
        } catch { XCTAssertEqual(error as? ConfirmedWS3DisplaySetting.Failure, .invalidValue) }
        XCTAssertEqual(writes, 0)
    }
    @MainActor
    func testAckWithoutMatchingReadbackIsFailure() async {
        do {
            _ = try await ConfirmedWS3DisplaySetting.run(target: .brightness(35), baseline: 40, checkSession: {}, read: { _ in 40 }, write: { _ in })
            XCTFail("ACK is not readback")
        } catch { XCTAssertEqual(error as? ConfirmedWS3DisplaySetting.Failure, .mismatch) }
    }
}
