import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

final class StudioInlineKeyTests: XCTestCase {
    private func key(_ action: [UInt8], type: UInt8 = 0x73, index: UInt8 = 1) -> OrdinaryKeyReadback {
        .init(mode: 2, keyIndex: index, actionType: type, action: Data(action), description: Data("Accept".utf8))
    }

    func testWriteWithoutManualReadReviewsDeviceDifferencesBeforeAnyWrite() throws {
        let actual = key([HIDUsage.enter])
        let fact = StudioInlineKeyFact(deviceID: "A", value: actual)
        let target = StudioInlineKeyTarget(mode: 2, index: 1)
        var draft = try XCTUnwrap(StudioKeyWriteProposal.draft(from: actual,
            preserving: AhaKeyModeDraft.default(for: .mode2).key(for: .approve)))
        XCTAssertNil(try fact.reviewBeforeFirstWrite(draft, target: target))
        draft.shortcut = ShortcutBinding(keyCode: HIDUsage.backspace)
        draft.description = "确认"
        XCTAssertThrowsError(try fact.reviewBeforeFirstWrite(draft, target: target))
        draft.description = "Changed"
        let review = try XCTUnwrap(fact.reviewBeforeFirstWrite(draft, target: target))
        XCTAssertEqual(review.actual, actual)
        XCTAssertEqual(review.desired.action, Data([HIDUsage.backspace]))
        XCTAssertEqual(review.desired.description, Data("Changed".utf8))
        XCTAssertEqual(review.deviceID, "A")
        XCTAssertThrowsError(try fact.reviewBeforeFirstWrite(draft, target: .init(mode: 1, index: 1)))
        XCTAssertThrowsError(try fact.reviewBeforeFirstWrite(draft, target: .init(mode: 2, index: 3)))
    }

    func testFirstVoiceWriteReviewsRouteEvenWhenOrdinaryProjectionIsUnchanged() throws {
        var draft = AhaKeyModeDraft.default(for: .mode2).key(for: .voice)
        draft.voicePreset = .systemDictation
        let route = try XCTUnwrap(K1OutputRoute(kind: .ordinary, action: Data()))
        let actual = StudioK1VoiceProposal.projection(route, mode: 2,
            description: try StudioK1VoiceProposal.description(for: draft))
        let fact = StudioInlineKeyFact(deviceID: "A", value: actual, k1Route: route)
        let review = try XCTUnwrap(fact.reviewBeforeFirstWrite(draft, target: .init(mode: 2, index: 0)))
        XCTAssertEqual(review.actual, review.desired)
        XCTAssertEqual(review.k1Route, route)
        XCTAssertEqual(review.desiredK1Route?.kind, .consumer)
        XCTAssertEqual(review.voiceDraft, draft)
    }

    func testImportsOnlyLosslesslyRepresentableShortcuts() throws {
        let original = AhaKeyModeDraft.default(for: .mode2).key(for: .approve)
        let actual = key([HIDUsage.leftControl, HIDUsage.leftGUI, HIDUsage.enter])
        let imported = try XCTUnwrap(StudioKeyWriteProposal.draft(from: actual, preserving: original))
        XCTAssertEqual(try StudioKeyWriteProposal.make(key: imported, mode: .mode2), actual)
        for unknown in [key([HIDUsage.enter, HIDUsage.downArrow]), key([HIDUsage.enter, HIDUsage.leftGUI]), key([0x28], type: 0x99)] {
            XCTAssertNil(StudioKeyWriteProposal.draft(from: unknown, preserving: original))
        }
    }

    func testUnassignedFirmwareKeyCanBeEditedWithoutInventingAnAction() throws {
        for mode in AhaKeyModeSlot.allCases {
            let original = AhaKeyModeDraft.default(for: mode).key(for: .submit)
            let actual = OrdinaryKeyReadback(mode: UInt8(mode.rawValue), keyIndex: 3,
                actionType: 0, action: Data(), description: Data("Backspace".utf8))
            let imported = try XCTUnwrap(StudioKeyWriteProposal.draft(from: actual, preserving: original))
            XCTAssertTrue(imported.shortcut.hidCodes.isEmpty)
            XCTAssertTrue(imported.macro.isEmpty)
            XCTAssertEqual(imported.description, "Backspace")
            let proposed = try StudioKeyWriteProposal.make(key: imported, mode: mode)
            XCTAssertEqual(proposed.actionType, 0x73)
            XCTAssertTrue(proposed.action.isEmpty)
            XCTAssertNil(StudioKeyWriteProposal.draft(from: .init(mode: UInt8(mode.rawValue), keyIndex: 3,
                actionType: 0, action: Data([HIDUsage.backspace]), description: actual.description), preserving: original))
        }
    }

    @MainActor
    func testKimiUnassignedKey4CanBeExplicitlyWrittenAsBackspace() async throws {
        let actual = OrdinaryKeyReadback(mode: 3, keyIndex: 3, actionType: 0, action: Data(), description: Data("Backspace".utf8))
        let desired = OrdinaryKeyReadback(mode: 3, keyIndex: 3, actionType: 0x73, action: Data([HIDUsage.backspace]), description: actual.description)
        var writes = 0
        let result = try await StudioInlineKeySave.run(session: session {}, baseline: .init(deviceID: "A", value: actual), desired: desired,
            read: { _, _ in actual }, save: { baseline, target, generation in
                XCTAssertEqual(baseline, actual); XCTAssertEqual(target, desired); XCTAssertEqual(generation, 7)
                writes += 1; return desired
            }, writeStarted: {})
        guard case .saved(let fact) = result else { return XCTFail("An unassigned key must not be locked read-only") }
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(fact.value, desired)
    }

    func testMacroReadbackPreservesEveryStepWithoutChangingOtherKeys() throws {
        let original = AhaKeyModeDraft.default(for: .mode2).key(for: .approve)
        let actual = key([MacroAction.downKey.rawValue, HIDUsage.enter, MacroAction.upKey.rawValue, HIDUsage.enter], type: 0x74)
        let imported = try XCTUnwrap(StudioKeyWriteProposal.draft(from: actual, preserving: original))
        XCTAssertEqual(imported.macro.count, 2)
        XCTAssertEqual(try StudioKeyWriteProposal.make(key: imported, mode: .mode2), actual)
        XCTAssertNil(StudioKeyWriteProposal.draft(from: key([255, 1], type: 0x74), preserving: original))
        XCTAssertNil(StudioKeyWriteProposal.draft(from: key([1], type: 0x74), preserving: original))
        XCTAssertNil(StudioKeyWriteProposal.draft(from: key([HIDUsage.enter], index: 2), preserving: original))
    }

    @MainActor
    private func session(release: @escaping () -> Void) -> StudioInspectorSession {
        StudioInspectorSession(access: .init(begin: { 1 }, isCurrent: { $0 == 1 }, isReady: { true }, generation: { 7 }, deviceID: { "A" }, release: { _ in release() }, pause: {}))
    }

    @MainActor
    func testConflictNeverWritesAndConfirmationRechecksAgain() async throws {
        let before = key([HIDUsage.enter]), changed = key([HIDUsage.downArrow]), desired = key([HIDUsage.escape])
        var releases = 0, writes = 0, reads = 0
        let host = session { releases += 1 }
        let first = try await StudioInlineKeySave.run(session: host, baseline: .init(deviceID: "A", value: before), desired: desired,
            read: { mode, index in XCTAssertEqual(mode, 2); XCTAssertEqual(index, 1); reads += 1; return changed },
            save: { _, _, _ in XCTFail("No write on conflict"); return desired }, writeStarted: { writes += 1 })
        guard case .conflict(let conflict) = first else { return XCTFail("Expected conflict") }
        XCTAssertEqual(conflict.actual, changed); XCTAssertEqual(conflict.desired, desired)
        // Device changes again after the user reviews the first conflict.
        let second = try await StudioInlineKeySave.run(session: host, baseline: .init(deviceID: "A", value: conflict.actual), desired: conflict.desired,
            read: { _, _ in reads += 1; return before },
            save: { _, _, _ in XCTFail("Confirmation cannot bypass another change"); return desired }, writeStarted: { writes += 1 })
        guard case .conflict = second else { return XCTFail("Expected second conflict") }
        XCTAssertEqual(reads, 2); XCTAssertEqual(writes, 0); XCTAssertEqual(releases, 2)
    }

    @MainActor
    func testUnchangedReadbackIsNotReportedAsSaved() async throws {
        let value = key([HIDUsage.enter]); var releases = 0
        let result = try await StudioInlineKeySave.run(session: session { releases += 1 }, baseline: .init(deviceID: "A", value: value), desired: value,
            read: { _, _ in value }, save: { _, _, _ in XCTFail("No change"); return value }, writeStarted: { XCTFail("No change") })
        guard case .unchanged = result else { return XCTFail("Must not erase unconfirmed-save history") }
        XCTAssertEqual(releases, 1)
    }

    @MainActor
    func testSaveUsesFreshBaselineAndGenerationThenReleases() async throws {
        let before = key([HIDUsage.enter]), desired = key([HIDUsage.escape])
        var events: [String] = []
        let host = session { events.append("release") }
        let result = try await StudioInlineKeySave.run(session: host, baseline: .init(deviceID: "A", value: before), desired: desired,
            read: { _, _ in events.append("read"); return before },
            save: { baseline, target, generation in
                XCTAssertEqual(baseline, before); XCTAssertEqual(target, desired); XCTAssertEqual(generation, 7)
                events.append("confirmed-transaction"); return desired
            }, writeStarted: { events.append("write-started") })
        guard case .saved(let fact) = result else { return XCTFail("Expected confirmed save") }
        XCTAssertEqual(fact.deviceID, "A"); XCTAssertEqual(fact.value, desired)
        XCTAssertEqual(events, ["read", "write-started", "confirmed-transaction", "release"])
    }
    @MainActor
    func testNoncanonicalFreshValueCannotBeOverwrittenThroughConflictConfirmation() async throws {
        let before = key([HIDUsage.enter]), foreign = key([HIDUsage.enter, HIDUsage.leftGUI]), desired = key([HIDUsage.escape])
        for baseline in [before, foreign] {
            let result = try await StudioInlineKeySave.run(session: session {}, baseline: .init(deviceID: "A", value: baseline), desired: desired,
                read: { _, _ in foreign }, save: { _, _, _ in XCTFail("Read-only value cannot be overwritten"); return desired },
                writeStarted: { XCTFail("Must not stage a write") })
            guard case .readOnly(let fact) = result else { return XCTFail("Expected read only") }
            XCTAssertEqual(fact.value, foreign)
        }
    }

    func testSameLengthMacrosShowDifferentActionsInConflictSummary() {
        let first = key([MacroAction.downKey.rawValue, HIDUsage.enter, MacroAction.upKey.rawValue, HIDUsage.enter], type: 0x74)
        let second = key([MacroAction.downKey.rawValue, HIDUsage.escape, MacroAction.upKey.rawValue, HIDUsage.escape], type: 0x74)
        XCTAssertNotEqual(StudioKeyWriteProposal.summary(first), StudioKeyWriteProposal.summary(second))
        XCTAssertTrue(StudioKeyWriteProposal.summary(first).contains(HIDUsage.name(for: HIDUsage.enter)))
        XCTAssertTrue(StudioKeyWriteProposal.summary(second).contains(HIDUsage.name(for: HIDUsage.escape)))
    }

    @MainActor
    func testVoiceValidationRunsEvenForUnchangedHardwareAndReleasesOnFailure() async throws {
        let value = key([HIDUsage.f18], index: 0)
        var writes = 0, releases = 0, validations = 0
        do {
            _ = try await StudioInlineKeySave.run(session: session { releases += 1 },
                baseline: .init(deviceID: "A", value: value), desired: value,
                read: { _, _ in value }, save: { _, _, _ in writes += 1; return value },
                writeStarted: { XCTFail("host-only commit must not write") }, validate: {
                    validations += 1
                    throw ConfirmedOrdinaryKeySetting.Failure.voicePresetOwnsKey
                })
            XCTFail("Consumer ownership must reject host activation")
        } catch {
            XCTAssertEqual(error as? ConfirmedOrdinaryKeySetting.Failure, .voicePresetOwnsKey)
        }
        XCTAssertEqual(validations, 1); XCTAssertEqual(writes, 0); XCTAssertEqual(releases, 1)
    }

    @MainActor
    func testConflictingVoiceHardwareDoesNotValidateOrActivateHostDraft() async throws {
        let old = key([HIDUsage.f18], index: 0), changed = key([HIDUsage.f19], index: 0)
        let result = try await StudioInlineKeySave.run(session: session {}, baseline: .init(deviceID: "A", value: old), desired: old,
            read: { _, _ in changed }, save: { _, _, _ in XCTFail("No write"); return old },
            writeStarted: { XCTFail("No write") }, validate: { XCTFail("Conflict must not publish host settings") })
        guard case .conflict = result else { return XCTFail("Expected conflict") }
    }

}
