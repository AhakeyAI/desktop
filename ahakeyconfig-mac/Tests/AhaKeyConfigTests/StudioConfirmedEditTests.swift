import XCTest
@testable import AhaKeyConfig

@MainActor
final class StudioConfirmedEditTests: XCTestCase {
    private final class Device {
        var identity = "A"
        var generation: UInt64 = 1
        var revision: UInt64 = 1
        var released = 0
        var writes = 0
        @MainActor func session() -> StudioInspectorSession {
            .init(access: .init(begin: { self.revision }, isCurrent: { $0 == self.revision },
                isReady: { true }, generation: { self.generation }, deviceID: { self.identity },
                release: { _ in self.released += 1 }, pause: {}))
        }
    }
    func testFailedWriteThenMatchingRAMDoesNotConfirmPersistence() async throws {
        let device = Device(); var ram = 60
        do {
            _ = try await StudioConfirmedEdit.run(baseline: .init(deviceID: "A", value: 60), desired: 30,
                session: device.session(), read: { _ in ram }, write: { _, _ in
                    ram = 30; device.writes += 1; throw CancellationError()
                })
            XCTFail("Expected interrupted write")
        } catch { XCTAssertTrue(error is CancellationError) }
        let result = try await StudioConfirmedEdit.run(baseline: .init(deviceID: "A", value: ram), desired: 30,
            requiresPersistence: true, session: device.session(), read: { _ in ram },
            write: { _, _ in XCTFail("No hidden persistence retry"); return 30 })
        XCTAssertEqual(result, .unconfirmed(.init(deviceID: "A", value: 30)))
        XCTAssertEqual(device.writes, 1); XCTAssertEqual(device.released, 2)
    }
}
