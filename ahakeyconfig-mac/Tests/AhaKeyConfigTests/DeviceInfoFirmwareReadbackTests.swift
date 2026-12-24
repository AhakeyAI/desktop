import XCTest
@testable import AhaKeyConfig

final class DeviceInfoFirmwareReadbackTests: XCTestCase {
    private let connection = DeviceInfoFirmwareReadback.Connection(connected: true, generation: 7)

    @MainActor
    func testDirectConnectionWaitsForStatusAndExplicitOperationBeforeReadingCatalog() async throws {
        var waits = 0, reads = 0
        var ready = false, busy = true
        let read = try await DeviceInfoFirmwareReadback.run(connection: connection,
            state: { .init(connection: self.connection, statusReady: ready, operationBusy: busy, profileKnown: false) },
            read: { XCTAssertTrue(ready); XCTAssertFalse(busy); reads += 1 },
            wait: { waits += 1; ready = true; if waits == 2 { busy = false } })
        XCTAssertTrue(read)
        XCTAssertEqual(waits, 2)
        XCTAssertEqual(reads, 1)
    }
}
