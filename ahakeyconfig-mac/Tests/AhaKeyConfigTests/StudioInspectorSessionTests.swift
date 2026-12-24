import XCTest
@testable import AhaKeyConfig

@MainActor
final class StudioInspectorSessionTests: XCTestCase {
    private final class Device {
        var revision: UInt64 = 1
        var generation: UInt64 = 10
        var deviceID = "keyboard-A"
        var ready = true
        var begins = 0
        var releases = 0
        var pauses = 0
        var onPause: (() async throws -> Void)?
        func access() -> StudioInspectorSession.Access {
            .init(begin: { self.begins += 1; return self.revision },
                  isCurrent: { $0 == self.revision }, isReady: { self.ready },
                  generation: { self.generation }, deviceID: { self.deviceID },
                  release: { _ in self.releases += 1 }, pause: {
                      self.pauses += 1
                      if let action = self.onPause { try await action() }
                      else { self.ready = true }
                  })
        }
    }

    func testEditingVisitPinsDeviceWithoutHoldingConnectionAndRejectsAnotherKeyboard() async throws {
        let device = Device()
        let actual = StudioInspectorSession(access: device.access())
        XCTAssertTrue(actual.beginEditing(deviceID: device.deviceID, isConnected: true))
        XCTAssertFalse(actual.beginEditing(deviceID: "keyboard-B", isConnected: true))
        XCTAssertEqual(actual.editingDeviceID, "keyboard-A")
        XCTAssertFalse(actual.isBusy)
        XCTAssertEqual(device.begins, 0)
        _ = try await actual.withConnection { _ in 1 }
        device.deviceID = "keyboard-B"
        // A fresh capability read outside the Inspector may see B. Even an
        // explicit B expectation must not override this visit's captured A.
        do {
            _ = try await actual.withConnection(expectedDeviceID: "keyboard-B") { _ in XCTFail("Wrong keyboard"); return 1 }
            XCTFail("Expected device change")
        } catch { XCTAssertEqual(error as? StudioInspectorSession.Failure, .deviceChanged) }
        XCTAssertEqual(actual.editingDeviceID, "keyboard-A")
        XCTAssertEqual(device.releases, 2)
        actual.endEditing()
        XCTAssertTrue(actual.beginEditing(deviceID: "keyboard-B", isConnected: true))
        _ = try await actual.withConnection { context in XCTAssertEqual(context.deviceID, "keyboard-B") }
    }

    func testDeviceMismatchBeforeIORejectsDraftFromAnotherKeyboard() async {
        let device = Device(); let session = StudioInspectorSession(access: device.access())
        do {
            _ = try await session.withConnection(expectedDeviceID: "keyboard-B") { _ in XCTFail("Wrong device"); return 1 }
            XCTFail("Expected device failure")
        } catch { XCTAssertEqual(error as? StudioInspectorSession.Failure, .deviceChanged) }
        XCTAssertEqual(device.releases, 1)
    }

    func testCancelReadReleasesImmediatelyAndLateResultCannotClearNewWrite() async throws {
        let device = Device()
        let session = StudioInspectorSession(access: device.access())
        let entered = expectation(description: "Reading")
        var resume: CheckedContinuation<Void, Never>?
        let readTask = Task {
            try await session.withConnection { _ in
                entered.fulfill()
                await withCheckedContinuation { resume = $0 }
                return 1
            }
        }
        await fulfillment(of: [entered], timeout: 2)
        session.cancelCurrentOperation()
        XCTAssertFalse(session.isBusy)
        XCTAssertEqual(device.releases, 1)
        let writeResult = try await session.withConnection { _ in 2 }
        XCTAssertEqual(writeResult, 2)
        XCTAssertEqual(device.releases, 2)
        resume?.resume()
        do { _ = try await readTask.value; XCTFail("Cancelled read must not publish") }
        catch { XCTAssertEqual(error as? StudioInspectorSession.Failure, .ownershipChanged) }
        XCTAssertEqual(device.releases, 2)
        XCTAssertFalse(session.isBusy)
    }
}
