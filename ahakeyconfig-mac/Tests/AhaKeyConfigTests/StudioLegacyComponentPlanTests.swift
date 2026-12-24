import XCTest
@testable import AhaKeyConfig

final class StudioLegacyComponentPlanTests: XCTestCase {
    func testOrdinaryKeyPlanNeverContainsOtherKeysLightsOrArtwork() throws {
        for mode in AhaKeyModeSlot.allCases {
            let draft = AhaKeyModeDraft.default(for: mode)
            for part in [AhaKeyStudioPart.key2, .key3, .key4] {
                let plan = try StudioLegacyComponentPlan(mode: mode, part: part, submitted: draft)
                XCTAssertFalse(plan.uploadsArtwork)
                XCTAssertEqual(plan.commands.count, 4)
                for command in plan.commands.dropLast() {
                    let bytes = [UInt8](command.data)
                    XCTAssertEqual(bytes[2], 0x73)
                    XCTAssertEqual(bytes[4], UInt8(mode.rawValue))
                    XCTAssertEqual(bytes[5], UInt8(part.keyRole!.rawValue))
                }
                XCTAssertEqual(plan.commands.last?.data, AhaKeyCommand.saveConfig())
            }
        }
    }
    func testGlobalBrightnessBaselineDoesNotAcknowledgeOtherModeEffects() throws {
        let baseline = AhaKeyStudioDraft.default
        var submitted = baseline.draft(for: .mode1)
        submitted.lightBar.brightness = 77
        let plan = try StudioLegacyComponentPlan(mode: .mode1, part: .lightBar, submitted: submitted)
        let updated = plan.updatingBaseline(baseline)
        XCTAssertEqual(updated.draft(for: .mode3).lightBar.brightness, 77)
        XCTAssertEqual(updated.draft(for: .mode3).lightBar.stateMappings,
                       baseline.draft(for: .mode3).lightBar.stateMappings)
    }
    func testPartialWriteCannotInventAWholeDeviceSyncedRecord() throws {
        let name = "LegacyBaselineTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let plan = try StudioLegacyComponentPlan(mode: .mode0, part: .key2, submitted: .default(for: .mode0))
        _ = plan.persistExistingBaseline(.default, defaults: defaults)
        XCTAssertNil(AhaKeyStudioStore.loadSynced(from: defaults))
        AhaKeyStudioStore.saveSynced(.default, to: defaults)
        _ = plan.persistExistingBaseline(.default, defaults: defaults)
        XCTAssertNotNil(AhaKeyStudioStore.loadSynced(from: defaults))
    }
    func testUnsupportedComponentsAndMissingArtworkCannotFallBackToFullSave() {
        var draft = AhaKeyModeDraft.default(for: .mode0)
        draft.oled.localAssetPath = nil
        for part in [AhaKeyStudioPart.toggleSwitch, .modeButton, .oledDisplay] {
            XCTAssertThrowsError(try StudioLegacyComponentPlan(mode: .mode0, part: part, submitted: draft))
        }
    }
}
