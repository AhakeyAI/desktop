import XCTest
import Combine
@testable import AhaKeyConfigShared
@testable import AhaKeyConfig

@MainActor
final class StudioLCDInspectorTests: XCTestCase {
    private let device = "40D918AF-573B-4A54-813C-B3B2FA943B80"
    private func report(_ mode: WS3PresentationMode? = nil, generation: UInt64 = 7) -> WS3TaskOverview {
        .init(connected: true, tasks: [], unrepresentedEvents: 0, requestedMode: mode,
              presentationBusy: false, connectionGeneration: generation, targetedModeWrites: true)
    }
    private func access(read: (() async -> WS3TaskOverview?)? = nil,
                        apply: ((WS3PresentationMode, String, UInt64) async throws -> WS3TaskOverview)? = nil,
                        setFollow: @escaping (Bool) -> Void = { _ in }) -> StudioLCDInspectorModel.Access {
        .init(revision: { 1 }, available: { true }, read: read ?? { self.report() },
              apply: apply ?? { mode, _, _ in self.report(mode) }, followEnabled: { false }, setFollow: setFollow, pause: {})
    }
    private func finish(_ model: StudioLCDInspectorModel) async throws {
        for _ in 0..<1000 {
            if !model.isWriting && !model.isReading { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTFail("Inspector did not finish")
    }

    func testRefreshAndDraftSelectionNeverWriteOrEnableFollowing() async throws {
        var writes = 0, following = 0
        let model = StudioLCDInspectorModel()
        let io = access(read: { self.report(.multi) }, apply: { mode, _, _ in writes += 1; return self.report(mode) },
                        setFollow: { _ in following += 1 })
        model.read(using: io); try await finish(model)
        XCTAssertEqual(model.selectedMode, .multi); XCTAssertFalse(model.hasSettingsDraft)
        model.chooseMode(.single); model.chooseFollow(true)
        XCTAssertEqual(writes, 0); XCTAssertEqual(following, 0); XCTAssertTrue(model.hasSettingsDraft)
    }

    func testModeFailureReportsPartialWriteAndRetryDoesNotRepeatConfirmedArtwork() async throws {
        var imageWrites = 0, outcomes: [KeyboardWriteOutcome] = []
        let model = StudioLCDInspectorModel(); model.chooseMode(.multi)
        let subscription = model.writeCompleted.sink { outcomes.append($0) }; defer { subscription.cancel() }
        model.write(artwork: [.init(title: "image", run: { imageWrites += 1 })], deviceID: device,
                    using: access(apply: { _, _, _ in throw StudioLCDInspectorModel.Failure.changed }))
        try await finish(model)
        XCTAssertFalse(outcomes[0].succeeded); XCTAssertTrue(outcomes[0].message.contains("image"))
        XCTAssertEqual(model.modeDraft, .multi)
        model.write(artwork: [], deviceID: device, using: access()); try await finish(model)
        XCTAssertEqual(imageWrites, 1); XCTAssertTrue(outcomes.last?.succeeded == true)
        XCTAssertNil(model.modeDraft)
    }

    func testModeBusyHasABoundedRetryAndNeverRetriesOtherErrors() async throws {
        for error in [WS3PresentationError.busy, .invalidReply, .unavailable] {
            let model = StudioLCDInspectorModel(); model.chooseMode(.single)
            var attempts = 0, uploads = 0
            model.write(artwork: [.init(title: "image", run: { uploads += 1 })], deviceID: device,
                using: access(apply: { _, _, _ in attempts += 1; throw error }))
            try await finish(model)
            XCTAssertEqual(attempts, error == .busy ? 4 : 1)
            XCTAssertEqual(uploads, 1); XCTAssertEqual(model.modeDraft, .single)
        }
    }

    func testTargetProofRejectsWrongDeviceOldGenerationAndMalformedFields() {
        let id = UUID(uuidString: device)!
        XCTAssertTrue(WS3PresentationRequestTarget.matches([:], deviceID: nil, generation: 7))
        XCTAssertTrue(WS3PresentationRequestTarget.matches(["deviceID": device, "generation": 7], deviceID: id, generation: 7))
        for fields: [String: Any] in [["deviceID": UUID().uuidString, "generation": 7],
            ["deviceID": device, "generation": 6], ["deviceID": device, "generation": true],
            ["deviceID": device, "generation": "7"], ["deviceID": device], ["generation": 7]] {
            XCTAssertFalse(WS3PresentationRequestTarget.matches(fields, deviceID: id, generation: 7))
        }
    }
}
