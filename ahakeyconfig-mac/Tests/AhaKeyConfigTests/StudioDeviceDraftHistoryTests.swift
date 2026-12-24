import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

@MainActor
final class StudioDeviceDraftHistoryTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "StudioDeviceDraftHistoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }
    private var factory: [SideSwitchReadback.Position] {
        [.init(bindType: 0, action: Data()), .init(bindType: 1, action: Data())]
    }
    func testDeviceSwitchSeparatesDraftsAndRevokesOtherComponentFacts() {
        let model = StudioDeviceInspectorModel(defaults: defaults())
        model.observeStandby(.init(deviceID: "A", value: 60)); model.standbyDraft = 30
        model.observeLever(.init(deviceID: "A", value: factory))
        model.observeStandby(.init(deviceID: "B", value: 120))
        XCTAssertEqual(model.standbyDraft, 120); XCTAssertNil(model.leverFact)
        model.observeStandby(.init(deviceID: "A", value: 60))
        XCTAssertEqual(model.standbyDraft, 30)
    }
    func testWholeDeviceResetInvalidatesFactsButKeepsDraftsAndHistory() {
        let store = defaults(), model = StudioDeviceInspectorModel(defaults: store)
        model.observeStandby(.init(deviceID: "A", value: 60))
        model.standbyDraft = 30
        model.observeLever(.init(deviceID: "A", value: factory))
        model.leverDraft?.set(.init(bindType: 2, action: Data()), at: 1)
        model.invalidateReadbacks()
        XCTAssertNil(model.standbyFact)
        XCTAssertNil(model.leverFact)
        XCTAssertFalse(model.canWriteLever)
        XCTAssertEqual(model.standbyDraft, 30)
        XCTAssertEqual(model.leverDraft?.positions[1].bindType, 2)
        let reloaded = StudioDeviceInspectorModel(defaults: store)
        XCTAssertEqual(reloaded.standbyDraft, 30)
        XCTAssertEqual(reloaded.leverDraft?.positions[1].bindType, 2)
        model.observeStandby(.init(deviceID: "A", value: 60))
        model.observeLever(.init(deviceID: "A", value: factory))
        XCTAssertEqual(model.standbyDraft, 30)
        XCTAssertEqual(model.leverDraft?.positions[1].bindType, 2)
    }
}
