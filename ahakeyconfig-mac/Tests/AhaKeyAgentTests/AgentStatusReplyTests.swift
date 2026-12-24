import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfigAgent

final class AgentStatusReplyTests: XCTestCase {
    @MainActor
    func testKeyboardHandoffClearsPreviousIdentityAndTelemetryButPreservesHookState() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func snapshot() throws -> [String: Any] {
            let file = directory.appendingPathComponent("current-ide-state.json")
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        }
        let hw2 = ConnectedKeyboardIdentity(uuid: UUID(), name: "AhaKey 64B0")
        let hw1 = ConnectedKeyboardIdentity(uuid: UUID(), name: "AhaKey 505C")
        AhaKeyAgent.writeLiveState(stateValue: 3, battery: 32, firmwareMain: 1, firmwareSub: 0,
            firmwareCatalogKey: FirmwareCapabilityProfile.hw2FeatureSyncCatalogKey, device: hw2, directoryURL: directory)
        XCTAssertEqual(ConnectedKeyboardIdentity(liveState: try snapshot()), hw2)
        AhaKeyAgent.writeLiveState(resetDevice: true, directoryURL: directory)
        let disconnected = try snapshot()
        XCTAssertNil(ConnectedKeyboardIdentity(liveState: disconnected))
        XCTAssertNil(disconnected["deviceName"])
        XCTAssertNil(disconnected["firmwareCatalogKey"])
        XCTAssertNil(disconnected["battery"])
        XCTAssertEqual(disconnected["stateValue"] as? Int, 3)
        AhaKeyAgent.writeLiveState(battery: 77, firmwareMain: 1, firmwareSub: 0,
            firmwareCatalogKey: FirmwareCapabilityProfile.hw1SaveRepairCatalogKey, device: hw1, directoryURL: directory)
        let reconnected = try snapshot()
        XCTAssertEqual(ConnectedKeyboardIdentity(liveState: reconnected), hw1)
        XCTAssertEqual(reconnected["battery"] as? Int, 77)
        XCTAssertEqual(reconnected["firmwareCatalogKey"] as? String, FirmwareCapabilityProfile.hw1SaveRepairCatalogKey)
    }
    func testApprovalEndpointCannotGrantFromRawGPIOOrLegacyClientParsing() {
        let profile = FirmwareCapabilityProfile.catalogResponse(Data([0xAA, 0xBB, 0x9F, 0]) + Data(FirmwareCapabilityProfile.ws2CatalogKey.utf8) + Data([0xCC, 0xDD]))
        let custom = SideSwitchReadback(physicalState: 0, positions: [.init(bindType: 3, action: Data([0x73, 0x28])), .init(bindType: 1, action: Data())])
        let reply = AhaKeyAgent.approvalReply(physicalAuto, profile: profile, binding: custom, fresh: true)
        XCTAssertEqual(reply["physicalSwitchState"] as? Int, 0)
        XCTAssertTrue(reply["switchState"] is NSNull)
        XCTAssertEqual(reply["approvalAutoVerified"] as? Bool, false)
        XCTAssertEqual(reply["approvalProofComplete"] as? Bool, true)
        let unavailable = AhaKeyAgent.approvalReply(nil, profile: nil, binding: nil, fresh: false)
        XCTAssertTrue(unavailable["switchState"] is NSNull)
        XCTAssertTrue(unavailable["physicalSwitchState"] is NSNull)
        XCTAssertEqual(unavailable["approvalAutoVerified"] as? Bool, false)
        XCTAssertEqual(unavailable["approvalProofComplete"] as? Bool, false)
    }
    private let physicalAuto = AgentDeviceStatus(
        battery: 62, signal: 0, firmwareMain: 1, firmwareSub: 0,
        workMode: 0, lightMode: 16, switchState: 0
    )

    func testTimeoutRejectsLateAutoUntilNewConnectionAndStaleDeadlineDoesNotInvalidate() {
        var queries = AgentStatusQueries()
        let completed = queries.append { _ in }
        queries.resolveAll(with: physicalAuto)
        XCTAssertFalse(queries.timeOut(completed))
        XCTAssertTrue(queries.acceptsResponses)
        let timedOut = queries.append { XCTAssertNil($0) }
        XCTAssertTrue(queries.timeOut(timedOut))
        XCTAssertFalse(queries.acceptsResponses)
        var late: AgentDeviceStatus?
        _ = queries.append { late = $0 }
        queries.resolveAll(with: physicalAuto)
        XCTAssertNil(late)
        queries = AgentStatusQueries() // production replaces the tracker only on didConnect
        _ = queries.append { late = $0 }
        queries.resolveAll(with: physicalAuto)
        XCTAssertEqual(late, physicalAuto)
    }
    func testQueryTimeoutDoesNotReuseCachedAutoForEitherClaudeHook() throws {
        let display = AhaKeyAgent.statusReply(nil, cachedSwitch: 0, cachedLight: 16)
        XCTAssertEqual(display["switchState"] as? Int, 0)
        var queries = AgentStatusQueries()
        var result: [String: Any]?
        let id = queries.append { result = AhaKeyAgent.permissionReply($0) }
        queries.timeOut(id)

        let reply = try XCTUnwrap(result)
        XCTAssertTrue(reply["switchState"] is NSNull)
        XCTAssertNil(ClaudeHookHandler.preToolUseOutput(reply: reply))
        let output = ClaudeHookHandler.permissionRequestOutput(reply: reply)
        let hook = output["hookSpecificOutput"] as? [String: Any]
        let decision = hook?["decision"] as? [String: Any]
        XCTAssertNil(decision)
        XCTAssertTrue(output.isEmpty)
    }
}
