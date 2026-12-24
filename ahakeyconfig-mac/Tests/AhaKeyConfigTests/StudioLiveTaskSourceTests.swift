import Foundation
import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

@MainActor
final class StudioLiveTaskSourceTests: XCTestCase {
    private func directory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private var request: [String: Any] {
        ["cmd": "state", "value": 2, "task": ["client": "codex", "session": "source-test", "event": "CodexPostToolUse"]]
    }
    func testContinuousProducerDoesNotPostponeDeliveryUntilItStops() async throws {
        let dir = directory(), source = StudioLiveTaskSource(directory: dir)
        let first = expectation(description: "live event delivered while producer is still active")
        var received = false
        try source.start(consume: { items, _ in
            if !items.isEmpty && !received { received = true; first.fulfill() }
        }, fault: { XCTFail() })
        let request = self.request
        let producer = Task.detached {
            for _ in 0..<200 {
                if Task.isCancelled { return }
                _ = WS3LiveTaskJournal.publish(request: request, directory: dir)
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        await fulfillment(of: [first], timeout: 1.5)
        producer.cancel(); await producer.value
        source.stop()
    }
}
