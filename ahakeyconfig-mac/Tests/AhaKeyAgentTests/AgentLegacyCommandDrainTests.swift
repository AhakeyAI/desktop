import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfigAgent

@MainActor
final class AgentLegacyCommandDrainTests: XCTestCase {
    private let stateAck = Data([0xAA, 0xBB, 0x90, 0, 0xCC, 0xDD])

    func testLegacyTwelveByteStatusReleasesNextWrite() async throws {
        let drain = AgentLegacyCommandDrain()
        var writes = 0
        drain.submit(0) { _ in writes += 1 }
        drain.submit(0x90) { _ in writes += 1 }
        let legacy = Data([0xAA, 0xBB, 0, 75, 0, 1, 0, 3, 0, 1, 0xCC, 0xDD])
        XCTAssertNotNil(AhaKeyAgent.parseDeviceStatus(legacy))
        drain.received(legacy)
        XCTAssertEqual(writes, 2)
        drain.received(stateAck)
        try await drain.waitUntilIdle()
    }

    func testLostReplyPreventsAdvancedTrafficUntilReconnect() async {
        let drain = AgentLegacyCommandDrain(), token = drain.sent(0x90)
        let pending = Task { try await drain.waitUntilIdle() }
        await Task.yield()
        drain.expired(token)
        do { try await pending.value; XCTFail("lost reply must not permit a probe") }
        catch { XCTAssertEqual(error as? WS3PresentationError, .timedOut) }
        drain.received(stateAck) // late reply cannot repair the ambiguous channel
        do { try await drain.waitUntilIdle(); XCTFail("must remain invalid") }
        catch { XCTAssertEqual(error as? WS3PresentationError, .timedOut) }
        drain.reset()
        do { try await drain.waitUntilIdle() } catch { XCTFail("new connection should be usable") }
    }
}
