import XCTest
@testable import AhaKeyConfig

final class StudioWorkspaceSeedTests: XCTestCase {
    private func isolatedDefaults() throws -> UserDefaults {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testDraftAndConfirmedKeysStaySeparateAcrossDevicesAndReopens() throws {
        let defaults = try isolatedDefaults()
        let device = UUID().uuidString
        let scope = StudioDeviceScope(device)
        var draft = AhaKeyStudioDraft.default
        var mode = draft.draft(for: .mode2)
        var key = mode.key(for: .approve)
        key.description = "Local"
        mode.updateKey(key)
        draft.updateMode(mode)
        AhaKeyStudioStore.save(draft, to: defaults, scope: scope)
        AhaKeyStudioStore.saveSynced(.default, to: defaults, scope: scope)
        key.description = "Confirmed"
        var history = StudioKeyBaselines()
        history.observe(key, deviceID: device, mode: .mode2)
        history.save(to: defaults, scope: scope)
        AhaKeyModeNameStore.save([2: "Personal"], to: defaults, scope: scope)

        let seed = StudioWorkspaceSeed(scope: scope, defaults: defaults)
        XCTAssertEqual(seed.draft.draft(for: .mode2).key(for: .approve).description, "Local")
        XCTAssertEqual(seed.baseline.draft(for: .mode2).key(for: .approve), key)
        XCTAssertNil(seed.voiceError)
        XCTAssertTrue(seed.voice.isValid)
        let other = StudioWorkspaceSeed(scope: StudioDeviceScope(UUID().uuidString), defaults: defaults)
        XCTAssertTrue(other.names.isEmpty)
        XCTAssertTrue(other.history.entries.isEmpty)
        AhaKeyModeNameStore.save([2: "Changed"], to: defaults, scope: scope)
        XCTAssertEqual(seed.names[2], "Personal")
        XCTAssertEqual(StudioWorkspaceSeed(scope: scope, defaults: defaults).names[2], "Changed")
    }

    func testCorruptVoiceConfigurationIsNotReplacedByMigration() throws {
        let defaults = try isolatedDefaults()
        let scope = StudioDeviceScope(nil)
        let key = scope.key(StudioVoiceConfigurationStore.storageKey)
        let invalid = Data([0xff])
        defaults.set(invalid, forKey: key)
        let seed = StudioWorkspaceSeed(scope: scope, defaults: defaults)
        XCTAssertNotNil(seed.voiceError)
        XCTAssertEqual(seed.voice, .disabled(draft: .default, fallback: .localDefault))
        XCTAssertEqual(defaults.data(forKey: key), invalid)
    }

    /// Isolate just the persisted-state portion of parent updates. Include the
    /// first load in both timings; this does not measure SwiftUI layout or BLE.
    func testWorkspaceSeedCostAcrossTelemetryUpdates() throws {
        let defaults = try isolatedDefaults()
        let scope = StudioDeviceScope(UUID().uuidString)
        AhaKeyStudioStore.save(.default, to: defaults, scope: scope)
        AhaKeyStudioStore.saveSynced(.default, to: defaults, scope: scope)
        AhaKeyModeNameStore.save([0: "Work"], to: defaults, scope: scope)
        _ = StudioWorkspaceSeed(scope: scope, defaults: defaults)

        func run(reuse: Bool) -> (Duration, [AhaKeyModeDraft]) {
            var modes: [AhaKeyModeDraft] = []
            let elapsed = ContinuousClock().measure {
                let retained = reuse ? StudioWorkspaceSeed(scope: scope, defaults: defaults) : nil
                for index in 0..<200 {
                    let seed = retained ?? StudioWorkspaceSeed(scope: scope, defaults: defaults)
                    modes.append(seed.draft.draft(for: AhaKeyModeSlot.allCases[index % 4]))
                }
            }
            return (elapsed, modes)
        }
        let before = run(reuse: false)
        let after = run(reuse: true)
        XCTAssertEqual(before.1, after.1)
        print("Studio seed, 200 updates: reload=\(before.0) retained=\(after.0)")
    }
}
