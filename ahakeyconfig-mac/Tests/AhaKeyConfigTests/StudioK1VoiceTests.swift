import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

final class StudioK1VoiceTests: XCTestCase {
    private var config: StudioVoiceConfiguration { .init(draft: .legacyAppVoice, fallback: .legacy()) }
    private var consumer: K1OutputRoute { K1OutputRoute(kind: .consumer, action: Data([0xCF, 0]))! }
    private var ordinary: K1OutputRoute { K1OutputRoute(kind: .ordinary, action: Data([0x73, 1, HIDUsage.f18]))! }
    private func key(consumer: Bool = true, description: String = "Record") -> AhaKeyKeyDraft {
        var key = config.key(for: .mode2); key.voicePreset = consumer ? .systemDictation : .macOSNative
        key.shortcut = VoicePreset.macOSNative.defaultBinding; key.description = description; return key
    }
    private func fact(_ route: K1OutputRoute, description: String = "Record") -> StudioInlineKeyFact {
        .init(deviceID: "A", value: StudioK1VoiceProposal.projection(route, mode: 2, description: Data(description.utf8)), k1Route: route)
    }
    @MainActor private func session(release: @escaping () -> Void = {}) -> StudioInspectorSession {
        .init(access: .init(begin: { 1 }, isCurrent: { $0 == 1 }, isReady: { true }, generation: { 7 }, deviceID: { "A" }, release: { _ in release() }, pause: {}))
    }
    func testReadingConsumerAndDisabledRoutesDoesNotRequireInventedOrdinaryAction() throws {
        XCTAssertEqual(StudioK1VoiceProposal.importing(route: consumer, actual: fact(consumer).value,
            configuration: config, preserving: key(consumer: false))?.voicePreset, .systemDictation)
        let disabled = K1OutputRoute(kind: .ordinary, action: Data())!
        let imported = try XCTUnwrap(StudioK1VoiceProposal.importing(route: disabled, actual: fact(disabled).value,
            configuration: config, preserving: key()))
        XCTAssertEqual(imported.voicePreset, .custom); XCTAssertTrue(imported.shortcut.hidCodes.isEmpty)
        let unknown = K1OutputRoute(kind: .consumer, action: Data([0x9D, 2]))!
        XCTAssertNil(StudioK1VoiceProposal.importing(route: unknown, actual: fact(unknown).value, configuration: config, preserving: key()))
    }
    @MainActor
    func testRouteRecoveryUsesOneComponentAndReleasesConnection() async throws {
        let before = fact(ordinary); var actual = before; var events: [String] = []
        let result = try await StudioK1VoiceSave.run(session: session { events.append("release") }, baseline: before,
            key: key(), configuration: config, read: { mode in XCTAssertEqual(mode, 2); events.append("read"); return actual },
            saveDescription: { _, _, _ in XCTFail("Description unchanged") }, saveRoute: { baseline, desired, generation in
                XCTAssertEqual(generation, 7); XCTAssertEqual(baseline, self.ordinary); XCTAssertEqual(desired, self.consumer)
                events.append("route"); actual = self.fact(desired)
            }, checkHostReady: {}, prepareHost: { events.append("host") }, writeStarted: {})
        guard case .saved(let confirmed) = result else { return XCTFail() }
        XCTAssertEqual(confirmed.k1Route, consumer)
        XCTAssertEqual(events, ["read", "host", "route", "read", "release"])
    }
}
