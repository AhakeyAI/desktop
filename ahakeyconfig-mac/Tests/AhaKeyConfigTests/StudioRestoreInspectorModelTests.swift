import XCTest
@testable import AhaKeyConfig
@testable import AhaKeyConfigShared

@MainActor
final class StudioRestoreInspectorModelTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private let initial = RestoreInitializationTransaction.Snapshot(handled: true, state: .never, attempt: 0)!
    private let complete = RestoreInitializationTransaction.Snapshot(handled: true, state: .complete, attempt: 1)!
    override func setUp() async throws {
        suite = "StudioRestoreInspectorModelTests." + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }
    func testLostReplyPersistsRecoveryIntentAndReopeningDoesNotRetry() async {
        let model = StudioRestoreInspectorModel(defaults: defaults)
        var starts = 0
        let access = StudioRestoreInspectorModel.Access(
            read: { .init(deviceID: "device", value: self.initial) },
            start: { baseline, consent, power in
                XCTAssertEqual(baseline.deviceID, "device")
                XCTAssertTrue(consent); XCTAssertTrue(power)
                starts += 1; throw URLError(.networkConnectionLost)
            }, verify: { _ in XCTFail("no proof"); throw URLError(.cancelled) })
        await model.read(using: access)
        model.intendsRestore = true; model.usbPowerConfirmed = true
        await model.start(using: access, userConfirmed: true)
        XCTAssertNil(model.fact)
        XCTAssertEqual(defaults.stringArray(forKey: StudioRestoreInspectorModel.pendingKey), ["device"])
        let reopened = StudioRestoreInspectorModel(defaults: defaults)
        XCTAssertNotNil(reopened.message)
        XCTAssertFalse(reopened.canSubmit)
        XCTAssertEqual(starts, 1, "reconstruction must not execute a device command")
    }
    func testCompleteReadOffersVerificationAndRepeatRequiresFreshIntent() async {
        let model = StudioRestoreInspectorModel(defaults: defaults)
        var starts = 0, verifies = 0
        let access = StudioRestoreInspectorModel.Access(
            read: { .init(deviceID: "device", value: self.complete) },
            start: { _, _, _ in
                starts += 1
                return .init(result: .refused(.init(handled: false, state: .complete, attempt: 1)!), readback: nil)
            },
            verify: { baseline in
                XCTAssertEqual(baseline.deviceID, "device")
                verifies += 1
                return .init(result: .needsReadback(self.complete), readback: nil)
            })
        await model.read(using: access)
        XCTAssertEqual(starts, 0)
        XCTAssertFalse(model.canSubmit)
        await model.verify(using: access)
        model.intendsRestore = true; model.usbPowerConfirmed = true
        XCTAssertTrue(model.canSubmit)
        await model.start(using: access, userConfirmed: true)
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(verifies, 1)
    }
}
