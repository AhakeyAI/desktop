import XCTest
@testable import AhaKeyConfigShared
@testable import AhaKeyConfig

@MainActor
final class StudioDeviceThemeModelTests: XCTestCase {
    private final class Port {
        var requests: [(String?, AhaKeyDeviceTheme?)] = []
        var continuation: CheckedContinuation<StudioDeviceThemeModel.Reading, Error>?
        var access: StudioDeviceThemeModel.Access {
            .init { deviceID, selection in
                self.requests.append((deviceID, selection))
                return try await withCheckedThrowingContinuation { self.continuation = $0 }
            }
        }
        func reply(_ theme: AhaKeyDeviceTheme, saved: Bool = false, deviceID: String = "A") {
            let pending = continuation; continuation = nil
            pending?.resume(returning: .init(deviceID: deviceID, result: .init(theme: theme, saved: saved)))
        }
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw StudioInspectorSession.Failure.connectionTimeout
    }

    private func readDark(_ model: StudioDeviceThemeModel, _ port: Port) async throws {
        model.read(deviceID: "A", using: port.access)
        try await waitFor { port.continuation != nil }
        port.reply(.dark)
        try await waitFor { !model.isBusy }
    }

    func testReadbackMismatchKeepsDraftAndActualDeviceValue() async throws {
        let port = Port(), model = StudioDeviceThemeModel()
        try await readDark(model, port)
        model.choose(.light)
        let save = Task { try await model.writeDraft(expectedDeviceID: "A", using: port.access) }
        try await waitFor { port.continuation != nil }
        port.reply(.dark, saved: false)
        do { try await save.value; XCTFail("Mismatch cannot save") } catch {}
        XCTAssertEqual(model.confirmed, .dark)
        XCTAssertEqual(model.selected, .light)
        XCTAssertTrue(model.hasDraft)
        XCTAssertTrue(model.showsError)
    }
}
