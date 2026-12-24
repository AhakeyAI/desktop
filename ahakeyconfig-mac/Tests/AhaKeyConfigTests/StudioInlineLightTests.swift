import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

@MainActor
final class StudioInlineLightTests: XCTestCase {
    private let target = StudioLightDrafts.Target.effect(mode: 2, state: 7)
    private let baseline = StudioLightDrafts.Fact(deviceID: "keyboard-A", value: 10)

    private func session(generation: @escaping () -> UInt64 = { 4 }, release: @escaping () -> Void = {}) -> StudioInspectorSession {
        .init(access: .init(begin: { 1 }, isCurrent: { $0 == 1 }, isReady: { true }, generation: generation,
                            deviceID: { "keyboard-A" }, release: { _ in release() }, pause: {}))
    }

    func testChoosingMultitaskEnablesWriteWithoutBrightnessChanges() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let model = StudioLightInspectorModel(defaults: defaults)
        model.values.observe(.brightness, fact: baseline)
        model.showsMultitask = true
        let presentation = StudioLCDInspectorModel()
        XCTAssertFalse(model.canWrite(mode: .mode2, presentation: presentation))
        presentation.chooseMode(.multi)
        XCTAssertTrue(model.canWrite(mode: .mode2, presentation: presentation),
            "Selecting multitask must enable its explicit write even when brightness is unchanged")
        XCTAssertTrue(model.writePlan(for: .mode2)!.items.isEmpty)
    }

    func testUnconfirmedWriteCannotBeReattributedToNewKeyboard() {
        var values = StudioLightDrafts()
        values.observe(target, fact: baseline)
        XCTAssertTrue(values.permitsReadback(deviceID: "keyboard-B"))
        values.markUnconfirmed(target)
        XCTAssertTrue(values.permitsReadback(deviceID: "keyboard-A"))
        XCTAssertFalse(values.permitsReadback(deviceID: "keyboard-B"))
    }

    func testLateReceiptRetainsCapturedModeAndState() {
        let originalScope = StudioLightInspectorModel.scopeTitle(target)
        let message = StudioLightInspectorModel.receipt(scope: originalScope, text: "saved")
        XCTAssertTrue(message.contains(originalScope))
        XCTAssertNotEqual(originalScope, StudioLightInspectorModel.scopeTitle(.effect(mode: 3, state: 7)))
        XCTAssertNotEqual(originalScope, StudioLightInspectorModel.scopeTitle(.effect(mode: 2, state: 1)))
    }

    func testPreviewOfCachedSelectionSurvivesExternallyChangedReadback() {
        var values = StudioLightDrafts()
        values.observe(target, fact: baseline)
        values.observe(.brightness, fact: .init(deviceID: "keyboard-A", value: 35))
        // The user explicitly previews 10 at brightness 35. Another client has
        // meanwhile changed persisted values to effect 3 and brightness 40.
        values.observePreview(target: target, selected: .init(deviceID: "keyboard-A", value: 3),
                              brightness: 40, request: .light(effect: 10, brightness: 35))
        XCTAssertEqual(values.facts[target]?.value, 3)
        XCTAssertEqual(values.facts[.brightness]?.value, 40)
        XCTAssertEqual(values.drafts[target], 10)
        XCTAssertEqual(values.drafts[.brightness], 35)
        XCTAssertEqual(values.dirtyTargets, [target, .brightness])
        values.observePreview(target: target, selected: .init(deviceID: "keyboard-A", value: 3), brightness: 40, request: .stop)
        XCTAssertEqual(values.drafts[target], 10)
        values.observePreview(target: target, selected: .init(deviceID: "keyboard-A", value: 255), brightness: 40, request: .light(effect: 10, brightness: 35))
        XCTAssertEqual(values.drafts[target], 10)
        XCTAssertNil(StudioInlineLightOperation.saving(target: target, values: values))
    }

    func testInterruptedSaveMarksUnconfirmedAndStillReleases() async throws {
        var pending = false, releases = 0
        do {
            _ = try await StudioInlineLightOperation.run(target: target, action: .save(baseline: baseline, desired: 3),
                session: session(release: { releases += 1 }), expectedDeviceID: "keyboard-A",
                read: { _, _ in .init(selected: self.baseline, brightness: 35) },
                save: { _, _, _ in throw CancellationError() }, preview: { _ in XCTFail() }, writeStarted: { pending = true })
            XCTFail()
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(pending); XCTAssertEqual(releases, 1)
    }
}
