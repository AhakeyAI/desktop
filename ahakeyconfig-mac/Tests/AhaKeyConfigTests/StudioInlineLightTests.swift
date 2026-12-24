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

    func testPreviousKeyboardReadbackDoesNotCountForCurrentKeyboard() {
        var drafts = StudioLightDrafts()
        drafts.observe(.brightness, fact: .init(deviceID: "HW1", value: 35))
        XCTAssertNil(drafts.fact(for: .brightness, deviceID: "HW2"))
        XCTAssertNil(drafts.fact(for: .brightness, deviceID: nil))
        drafts.observe(.brightness, fact: .init(deviceID: "HW2", value: 45))
        XCTAssertEqual(drafts.fact(for: .brightness, deviceID: "HW2")?.value, 45)
    }

    func testSelectingLightScopeOnlyChangesTheNextReadTarget() {
        let model = StudioLightInspectorModel(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        model.selectedState = 7
        XCTAssertEqual(model.target(for: .mode2), target)
        XCTAssertEqual(model.target(for: .mode3), .effect(mode: 3, state: 7))
        model.showsMultitask = true
        XCTAssertEqual(model.target(for: .mode2), .brightness)
        model.showsMultitask = false
        XCTAssertEqual(model.target(for: .mode2), target)
        XCTAssertFalse(model.isBusy)
        XCTAssertTrue(model.values.facts.isEmpty)
        XCTAssertTrue(model.values.drafts.isEmpty)
    }

    func testManualReadIncludesOnlyUnreadEditsInSelectedMode() {
        var values = StudioLightDrafts()
        let known = StudioLightDrafts.Target.effect(mode: 2, state: 1)
        values.observe(known, fact: baseline)
        values.edit(known, value: 2)
        values.edit(target, value: 3)
        values.edit(.effect(mode: 2, state: 4), value: 3)
        values.edit(.effect(mode: 1, state: 5), value: 3)
        values.edit(.brightness, value: 50)
        XCTAssertEqual(values.missingPeerStates(for: target, deviceID: baseline.deviceID), [4])
        XCTAssertTrue(values.missingPeerStates(for: .brightness, deviceID: baseline.deviceID).isEmpty)
    }

    func testOfflineEditsSurviveFirstReadWithoutInventingWriteBaselines() throws {
        let suite = "StudioInlineLightTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let editor = StudioLightInspectorModel(defaults: defaults)
        editor.values.edit(target, value: 3)
        editor.values.edit(.brightness, value: 50)
        let restored = StudioLightInspectorModel(defaults: defaults)
        XCTAssertTrue(restored.values.facts.isEmpty)
        XCTAssertEqual(restored.values.dirtyTargets, [target, .brightness])
        XCTAssertNil(restored.writePlan(for: .mode2))
        XCTAssertNil(StudioInlineLightOperation.saving(target: target, values: restored.values))

        restored.values.observe(.brightness, fact: .init(deviceID: baseline.deviceID, value: 35))
        XCTAssertNil(restored.writePlan(for: .mode2))
        restored.showsMultitask = true
        XCTAssertEqual(restored.writePlan(for: .mode2)?.items.map(\.desired), [50])
        restored.showsMultitask = false
        restored.values.observe(target, fact: baseline)
        let plan = try XCTUnwrap(restored.writePlan(for: .mode2))
        XCTAssertEqual(plan.items.map(\.desired), [3, 50])
        XCTAssertEqual(plan.items.map(\.baseline.value), [10, 35])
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

    func testMultitaskPreviewUsesReadbackTargetBeforeFirstAppConnection() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let model = StudioLightInspectorModel(defaults: defaults)
        let host = session()
        XCTAssertTrue(host.beginEditing(deviceID: nil, isConnected: false))
        XCTAssertNil(model.multitaskPreviewDeviceID(session: host))
        model.values.observe(.brightness, fact: .init(deviceID: "keyboard-A", value: 35))
        XCTAssertNil(host.editingDeviceID)
        XCTAssertEqual(model.multitaskPreviewDeviceID(session: host), "keyboard-A")
    }

    func testExplicitReadDiscoversCurrentKeyboardWithoutSendingPreviewOrSave() async throws {
        let host = StudioInspectorSession(access: .init(begin: { 1 }, isCurrent: { $0 == 1 },
            isReady: { true }, generation: { 4 }, deviceID: { "keyboard-B" }, release: { _ in }, pause: {}))
        let action = StudioInlineLightOperation.Action.read
        let result = try await StudioInlineLightOperation.run(target: target, action: action, session: host,
            expectedDeviceID: StudioInlineLightOperation.expectedDeviceID(for: action, cached: "keyboard-A"),
            read: { _, context in .init(selected: .init(deviceID: context.deviceID, value: 5), brightness: 35) },
            save: { _, _, _ in XCTFail("read cannot write") }, preview: { _ in XCTFail("read cannot preview") },
            writeStarted: { XCTFail("read cannot mark a write") })
        guard case .read(let value) = result else { return XCTFail("expected current readback") }
        XCTAssertEqual(value.selected.deviceID, "keyboard-B")
    }

    func testPreviewAndSaveRemainBoundToEditedKeyboard() {
        let preview = StudioInlineLightOperation.Action.preview(.stop)
        let save = StudioInlineLightOperation.Action.save(baseline: baseline, desired: 3)
        XCTAssertEqual(StudioInlineLightOperation.expectedDeviceID(for: preview, cached: "keyboard-A"), "keyboard-A")
        XCTAssertEqual(StudioInlineLightOperation.expectedDeviceID(for: save, cached: "keyboard-A"), "keyboard-A")
    }

    func testUnconfirmedWriteCannotBeReattributedToNewKeyboard() {
        var values = StudioLightDrafts()
        values.observe(target, fact: baseline)
        XCTAssertTrue(values.permitsReadback(deviceID: "keyboard-B"))
        values.markUnconfirmed(target)
        XCTAssertTrue(values.permitsReadback(deviceID: "keyboard-A"))
        XCTAssertFalse(values.permitsReadback(deviceID: "keyboard-B"))
    }

    func testSaveUsesOnlySelectedSettingAndCurrentLeaseThenReleases() async throws {
        var releases = 0, writes = 0, started = 0
        let host = session { releases += 1 }
        let result = try await StudioInlineLightOperation.run(target: target, action: .save(baseline: baseline, desired: 3), session: host,
            expectedDeviceID: "keyboard-A", read: { selected, context in
                XCTAssertEqual(selected, self.target); XCTAssertEqual(context.generation, 4)
                return .init(selected: self.baseline, brightness: 35)
            }, save: { setting, actual, generation in
                XCTAssertEqual(setting, .singleLight(mode: 2, state: 7, effect: 3))
                XCTAssertEqual(actual, 10); XCTAssertEqual(generation, 4); writes += 1
            }, preview: { _ in XCTFail("Save cannot preview") }, writeStarted: { started += 1 })
        guard case .saved(let reading, let wrote) = result else { return XCTFail("Expected saved") }
        XCTAssertTrue(wrote); XCTAssertEqual(reading.selected.value, 3)
        XCTAssertEqual(writes, 1); XCTAssertEqual(started, 1); XCTAssertEqual(releases, 1); XCTAssertFalse(host.isBusy)
    }

    func testConflictConfirmationRechecksNewDeviceValueAgain() async throws {
        var releases = 0
        let host = session { releases += 1 }
        for value: UInt8 in [3, 4] {
            let result = try await StudioInlineLightOperation.run(target: target,
                action: .save(baseline: value == 3 ? baseline : .init(deviceID: "keyboard-A", value: 3), desired: 1),
                session: host, expectedDeviceID: "keyboard-A", read: { _, _ in
                    .init(selected: .init(deviceID: "keyboard-A", value: value), brightness: 35)
                }, save: { _, _, _ in XCTFail("Conflict cannot write") }, preview: { _ in XCTFail() }, writeStarted: { XCTFail() })
            guard case .conflict(let reading, let desired) = result else { return XCTFail("Expected renewed conflict") }
            XCTAssertEqual(reading.selected.value, value); XCTAssertEqual(desired, 1)
        }
        XCTAssertEqual(releases, 2)
    }

    func testFailedPersistenceReadThenRetryActuallyWritesBeforeClearingUncertainty() async throws {
        var values = StudioLightDrafts()
        values.observe(target, fact: baseline); values.edit(target, value: 3); values.markUnconfirmed(target)
        values.observe(target, fact: .init(deviceID: "keyboard-A", value: 3))
        XCTAssertTrue(values.unconfirmed.contains(target))
        let action = try XCTUnwrap(StudioInlineLightOperation.saving(target: target, values: values))
        var writes = 0
        let result = try await StudioInlineLightOperation.run(target: target, action: action, session: session(),
            expectedDeviceID: "keyboard-A", read: { _, _ in .init(selected: .init(deviceID: "keyboard-A", value: 3), brightness: 35) },
            save: { setting, _, _ in XCTAssertEqual(setting, .singleLight(mode: 2, state: 7, effect: 3)); writes += 1 },
            preview: { _ in XCTFail() }, writeStarted: {})
        guard case .saved(let reading, let wrote) = result else { return XCTFail() }
        XCTAssertTrue(wrote); XCTAssertEqual(writes, 1)
        values.confirm(target, fact: reading.selected)
        XCTAssertFalse(values.unconfirmed.contains(target))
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

    func testUnknownActualValueStaysReadOnlyInsteadOfOfferingOverride() async throws {
        let result = try await StudioInlineLightOperation.run(target: target, action: .save(baseline: baseline, desired: 3), session: session(),
            expectedDeviceID: "keyboard-A", read: { _, _ in .init(selected: .init(deviceID: "keyboard-A", value: 255), brightness: 35) },
            save: { _, _, _ in XCTFail() }, preview: { _ in XCTFail() }, writeStarted: { XCTFail() })
        guard case .readOnly(let reading) = result else { return XCTFail("Unknown effect must be read-only") }
        XCTAssertEqual(reading.selected.value, 255)
    }

    func testSameValueNeverWritesFlash() async throws {
        let result = try await StudioInlineLightOperation.run(target: .brightness,
            action: .save(baseline: .init(deviceID: "keyboard-A", value: 35), desired: 35), session: session(),
            expectedDeviceID: "keyboard-A", read: { _, _ in .init(selected: .init(deviceID: "keyboard-A", value: 35), brightness: 35) },
            save: { _, _, _ in XCTFail("No redundant EEPROM write") }, preview: { _ in XCTFail() }, writeStarted: { XCTFail() })
        guard case .saved(_, let wrote) = result else { return XCTFail() }
        XCTAssertFalse(wrote)
    }

    func testGenerationChangeCannotPublishConfirmedResult() async throws {
        var generation: UInt64 = 4, releases = 0, attempted = false
        let host = session(generation: { generation }, release: { releases += 1 })
        do {
            _ = try await StudioInlineLightOperation.run(target: target, action: .save(baseline: baseline, desired: 3), session: host,
                expectedDeviceID: "keyboard-A", read: { _, _ in .init(selected: self.baseline, brightness: 35) },
                save: { _, _, _ in generation = 5 }, preview: { _ in XCTFail() }, writeStarted: { attempted = true })
            XCTFail("Stale generation must throw before caller confirms")
        } catch { XCTAssertEqual(error as? StudioInspectorSession.Failure, .sessionChanged) }
        XCTAssertTrue(attempted); XCTAssertEqual(releases, 1)
    }

    func testPreviewOnlyIssuesRequestedPreviewAndReleases() async throws {
        var previews = 0, releases = 0
        _ = try await StudioInlineLightOperation.run(target: target, action: .preview(.stop), session: session { releases += 1 },
            expectedDeviceID: "keyboard-A", read: { _, _ in .init(selected: .init(deviceID: "keyboard-A", value: 255), brightness: 35) },
            save: { _, _, _ in XCTFail() }, preview: { XCTAssertEqual($0, .stop); previews += 1 }, writeStarted: { XCTFail() })
        XCTAssertEqual(previews, 1); XCTAssertEqual(releases, 1)
    }

    func testInterruptedSaveMarksUnconfirmedAndStillReleases() async throws {
        var pending = false, releases = 0
        do {
            _ = try await StudioInlineLightOperation.run(target: target, action: .save(baseline: baseline, desired: 3),
                session: session { releases += 1 }, expectedDeviceID: "keyboard-A",
                read: { _, _ in .init(selected: self.baseline, brightness: 35) },
                save: { _, _, _ in throw CancellationError() }, preview: { _ in XCTFail() }, writeStarted: { pending = true })
            XCTFail()
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(pending); XCTAssertEqual(releases, 1)
    }

    func testRefreshAndSavePreserveOtherModeAndBrightnessDrafts() {
        var values = StudioLightDrafts()
        let other = StudioLightDrafts.Target.effect(mode: 1, state: 7)
        values.observe(target, fact: baseline); values.observe(other, fact: baseline)
        values.observe(.brightness, fact: .init(deviceID: "keyboard-A", value: 35))
        values.edit(target, value: 3); values.edit(other, value: 4); values.edit(.brightness, value: 50)
        values.observe(target, fact: .init(deviceID: "keyboard-A", value: 5))
        XCTAssertEqual(values.drafts[target], 3)
        values.confirm(target, fact: .init(deviceID: "keyboard-A", value: 3))
        XCTAssertEqual(values.drafts[other], 4); XCTAssertEqual(values.drafts[.brightness], 50)
        XCTAssertEqual(values.dirtyTargets, [other, .brightness])
    }

    func testUnknownReadbackCannotBeEditedAndReadDoesNotClearUncertainty() {
        var values = StudioLightDrafts()
        values.observe(target, fact: .init(deviceID: "keyboard-A", value: 255))
        values.edit(target, value: 3); XCTAssertEqual(values.drafts[target], 255)
        values.markUnconfirmed(target)
        values.observe(target, fact: baseline)
        XCTAssertTrue(values.unconfirmed.contains(target))
    }

    func testDraftAndUnconfirmedStateSurviveModelRestart() throws {
        let suite = "StudioInlineLightTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = StudioLightInspectorModel(defaults: defaults)
        first.values.observe(target, fact: baseline); first.values.edit(target, value: 3); first.values.markUnconfirmed(target)
        let second = StudioLightInspectorModel(defaults: defaults)
        XCTAssertEqual(second.values.facts[target], baseline)
        XCTAssertEqual(second.values.drafts[target], 3)
        XCTAssertTrue(second.values.unconfirmed.contains(target))
    }
}
