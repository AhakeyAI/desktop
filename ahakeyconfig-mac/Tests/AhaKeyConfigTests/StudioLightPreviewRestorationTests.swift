import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

@MainActor
final class StudioLightPreviewRestorationTests: XCTestCase {
    private func report(_ mode: WS3PresentationMode?, generation: UInt64 = 2) -> WS3TaskOverview {
        .init(connected: true, tasks: [], unrepresentedEvents: 0, requestedMode: mode,
            presentationBusy: false, connectionGeneration: generation, targetedModeWrites: true)
    }
    private func access(current: WS3PresentationMode? = nil,
                        restore: @escaping (WS3PresentationMode, String, UInt64) async throws -> WS3TaskOverview) -> StudioLCDInspectorModel.Access {
        .init(revision: { 1 }, available: { true }, read: { self.report(current) },
            apply: { _, _, _ in XCTFail("Recovery must never use an unconditional write"); throw WS3PresentationError.rejected },
            followEnabled: { false }, setFollow: { _ in XCTFail() }, pause: {}, restore: restore)
    }

    func testBusyRetryCannotMoveToAnotherConnection() async {
        var generation: UInt64 = 2, attempts = 0
        var dependencies = access { _, _, _ in
            attempts += 1; generation = 3; throw WS3PresentationError.busy
        }
        dependencies.read = { self.report(nil, generation: generation) }
        do {
            try await StudioLightPreviewRestoration.run(mode: .multi, deviceID: "A", access: dependencies)
            XCTFail("Changed connection")
        } catch { XCTAssertEqual(error as? WS3PresentationError, .connectionChanged) }
        XCTAssertEqual(attempts, 1)
    }
}
