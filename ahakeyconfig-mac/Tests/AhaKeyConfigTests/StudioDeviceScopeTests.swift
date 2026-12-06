import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

@MainActor
final class StudioDeviceScopeTests: XCTestCase {
    func testReconnectReadsOnceAndIgnoresTheReadsOwnBluetoothHandoff() {
        var state = StudioReconnectKeyRead()
        XCTAssertFalse(state.begin(deviceID: "A", canRead: false))
        XCTAssertTrue(state.begin(deviceID: "A", canRead: true))
        state.observeDisconnect(isHandingOff: false)
        XCTAssertFalse(state.begin(deviceID: "A", canRead: true))
        state.finish(movedOwnership: true)
        // Delayed nil publications belong to the explicit App-to-Agent handoff.
        state.observeDisconnect(isHandingOff: false)
        state.observeConnection(deviceID: "A")
        XCTAssertFalse(state.begin(deviceID: "A", canRead: true))
        state.observeDisconnect(isHandingOff: false)
        XCTAssertTrue(state.begin(deviceID: "A", canRead: true))
        state.finish(movedOwnership: false)
        XCTAssertTrue(state.begin(deviceID: "B", canRead: true))
    }

    func testRealDisconnectImmediatelyAfterAgentReturnsRequiresAnotherRead() {
        var state = StudioReconnectKeyRead()
        XCTAssertTrue(state.begin(deviceID: "A", canRead: true))
        state.finish(movedOwnership: true)
        state.observeConnection(deviceID: "A")
        XCTAssertFalse(state.begin(deviceID: "A", canRead: true))
        // No elapsed time is needed: every real disconnect rearms the read.
        state.observeDisconnect(isHandingOff: false)
        state.observeConnection(deviceID: "A")
        XCTAssertTrue(state.begin(deviceID: "A", canRead: true))
    }

    func testHandoffCompletesEvenWhenVoiceRecordingDefersTheNextRead() {
        var state = StudioReconnectKeyRead()
        XCTAssertTrue(state.begin(deviceID: "A", canRead: true))
        state.finish(movedOwnership: true)
        state.observeConnection(deviceID: "A")
        XCTAssertFalse(state.begin(deviceID: "A", canRead: false))
        state.observeDisconnect(isHandingOff: false)
        state.observeConnection(deviceID: "A")
        XCTAssertFalse(state.begin(deviceID: "A", canRead: false))
        XCTAssertTrue(state.begin(deviceID: "A", canRead: true))
        XCTAssertFalse(state.begin(deviceID: "A", canRead: true))
    }

    func testAppOwnedConnectionAndEditingHandoffDoNotNeedATimer() {
        var state = StudioReconnectKeyRead()
        XCTAssertTrue(state.begin(deviceID: "A", canRead: true))
        state.finish(movedOwnership: false)
        state.observeDisconnect(isHandingOff: true)
        state.observeConnection(deviceID: "A")
        XCTAssertFalse(state.begin(deviceID: "A", canRead: true))
        state.observeDisconnect(isHandingOff: false)
        XCTAssertTrue(state.begin(deviceID: "A", canRead: true))
    }

    func testCursorF19RecoversFnButRespectsDeviceSpecificDirectF19() throws {
        let mode = AhaKeyModeSlot.mode1
        let before = StudioVoiceConfiguration(draft: .default, fallback: .localDefault)
        var direct = before.key(for: mode)
        direct.voicePreset = .custom
        direct.shortcut = VoicePreset.typeless.defaultBinding
        let actual = try StudioKeyWriteProposal.make(key: direct, mode: mode)
        let route = try StudioK1VoiceProposal.route(for: direct)
        let observed = try XCTUnwrap(before.observingDeviceKey(actual, route: route, legacyConsumer: false, hasLocalHistory: false))
        XCTAssertEqual(observed.key(for: mode).voicePreset, .typeless)
        XCTAssertTrue(VoiceRelayService.buildRoutes(from: observed.routeDraft).contains { $0.mode == mode && $0.action.isFunctionRelay })
        let explicit = try before.committingK1(key: direct, mode: mode, route: route, actual: actual)
        var previouslyCached = AhaKeyStudioDraft.default
        var slot = previouslyCached.draft(for: mode)
        slot.updateKey(direct); previouslyCached.updateMode(slot)
        let oldCache = StudioVoiceConfiguration(draft: previouslyCached, fallback: .localDefault)
        XCTAssertEqual(oldCache.observingDeviceKey(actual, route: route, legacyConsumer: false, hasLocalHistory: true)?
            .key(for: mode).voicePreset, .typeless)
        let persistedChoice = try JSONDecoder().decode(StudioVoiceConfiguration.self, from: JSONEncoder().encode(explicit))
        let readAgain = try XCTUnwrap(persistedChoice.observingDeviceKey(actual, route: route, legacyConsumer: false, hasLocalHistory: true))
        XCTAssertEqual(readAgain.key(for: mode).voicePreset, .custom)
    }

    func testNewKeyboardReadsF18AsLocalWithoutImportingAnotherDevicesCloudDraft() throws {
        let suite = "StudioDeviceScopeTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = StudioDeviceScope(UUID().uuidString), second = StudioDeviceScope(UUID().uuidString)
        let mode = AhaKeyModeSlot.mode2
        var localDraft = AhaKeyStudioDraft.default
        var slot = localDraft.draft(for: mode)
        var cloud = slot.key(for: .voice)
        cloud.voicePreset = .ahaTypeCloud
        cloud.voiceProcessingPolicy = .init(shortPressAhaType: true, longPressAhaType: true, longPressThresholdMs: 500)
        slot.updateKey(cloud); localDraft.updateMode(slot)
        let applied = StudioVoiceConfiguration(draft: localDraft, fallback: .localDefault)
        try StudioVoiceConfigurationStore.save(applied, defaults: defaults)
        try StudioVoiceConfigurationStore.save(applied, defaults: defaults, scope: first)
        AhaKeyStudioStore.save(localDraft, to: defaults)
        AhaKeyStudioStore.save(localDraft, to: defaults, scope: first)
        AhaKeyStudioStore.saveSynced(localDraft, to: defaults, scope: first)
        XCTAssertNil(AhaKeyStudioStore.load(from: defaults, scope: second))
        XCTAssertNil(AhaKeyStudioStore.loadSynced(from: defaults, scope: second))
        let actual = try StudioKeyWriteProposal.make(key: cloud, mode: mode)
        let route = try StudioK1VoiceProposal.route(for: cloud)
        let fresh = try StudioVoiceConfigurationStore.loadOrMigrate(draft: .default, fallback: .localDefault,
                                                                     defaults: defaults, scope: second)
        let observed = try XCTUnwrap(fresh.observingDeviceKey(actual, route: route, legacyConsumer: false, hasLocalHistory: false))
        XCTAssertEqual(observed.key(for: mode).voicePreset, .macOSNative)
        XCTAssertEqual(observed.key(for: mode).voiceProcessingPolicy, .localDefault)
        XCTAssertEqual(applied.observingDeviceKey(actual, route: route, legacyConsumer: false, hasLocalHistory: true)?
            .key(for: mode).voicePreset, .ahaTypeCloud)
        XCTAssertEqual(AhaKeyStudioStore.load(from: defaults, scope: first)?.draft(for: mode).key(for: .voice), cloud)
        XCTAssertEqual(AhaKeyStudioStore.load(from: defaults)?.draft(for: mode).key(for: .voice), cloud)
    }

    func testLightingAndPresentationDraftsReturnOnlyForTheirOwnDevice() throws {
        let suite = "StudioDeviceScopeTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let firstID = UUID().uuidString
        let first = StudioDeviceScope(firstID), second = StudioDeviceScope(UUID().uuidString)
        let light = StudioLightInspectorModel(defaults: defaults, scope: first)
        light.values.observe(.brightness, fact: .init(deviceID: firstID, value: 60))
        light.values.edit(.brightness, value: 80)
        let presentation = StudioLCDInspectorModel(defaults: defaults, scope: first)
        presentation.chooseMode(.multi)
        XCTAssertTrue(StudioLightInspectorModel(defaults: defaults, scope: second).values.drafts.isEmpty)
        XCTAssertNil(StudioLCDInspectorModel(defaults: defaults, scope: second).modeDraft)
        XCTAssertEqual(StudioLightInspectorModel(defaults: defaults, scope: first).values.drafts[.brightness], 80)
        XCTAssertEqual(StudioLCDInspectorModel(defaults: defaults, scope: first).modeDraft, .multi)
        let archive = StudioResourceDraftStore.productionURL
        XCTAssertNotEqual(first.resourceURL(archive), second.resourceURL(archive))
        XCTAssertNotEqual(StudioDeviceScope(nil).resourceURL(archive), archive)
    }
}
