import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfigAgent

final class AgentStatusReplyTests: XCTestCase {
    @MainActor
    func testAgentPublishesFirmwareAndHookUpdatesPreserveIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("current-ide-state.json")
        AhaKeyAgent.writeLiveState(firmwareMain: 1, firmwareSub: 7, directoryURL: directory)
        AhaKeyAgent.writeLiveState(stateValue: 3, directoryURL: directory)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(object["firmwareMain"] as? Int, 1)
        XCTAssertEqual(object["firmwareSub"] as? Int, 7)
        XCTAssertEqual(object["stateValue"] as? Int, 3)
    }

    @MainActor
    func testCatalogIdentitySurvivesStatusMergesAndCanBeClearedOnConnectionChange() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("current-ide-state.json")
        AhaKeyAgent.writeLiveState(firmwareMain: 1, firmwareSub: 0,
            firmwareCatalogKey: FirmwareCapabilityProfile.hw1SaveRepairCatalogKey, directoryURL: directory)
        AhaKeyAgent.writeLiveState(stateValue: 3, battery: 85, directoryURL: directory)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(object["firmwareCatalogKey"] as? String, FirmwareCapabilityProfile.hw1SaveRepairCatalogKey)
        AhaKeyAgent.writeLiveState(resetFirmwareCatalogKey: true, directoryURL: directory)
        object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertNil(object["firmwareCatalogKey"])
        XCTAssertEqual(object["firmwareMain"] as? Int, 1)
        XCTAssertEqual(object["battery"] as? Int, 85)
        XCTAssertEqual(object["stateValue"] as? Int, 3)
    }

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

    func testVerifiedAutoReplySurvivesJSONAndRawStatusIsNotApprovalProof() throws {
        let profile = FirmwareCapabilityProfile.catalogResponse(Data([0xAA, 0xBB, 0x9F, 0]) + Data(FirmwareCapabilityProfile.ws2CatalogKey.utf8) + Data([0xCC, 0xDD]))
        let factory = SideSwitchReadback(physicalState: 0, positions: [.init(bindType: 0, action: Data()), .init(bindType: 1, action: Data())])
        let reply = AhaKeyAgent.approvalReply(physicalAuto, profile: profile, binding: factory, fresh: true)
        let wire = try JSONSerialization.data(withJSONObject: reply)
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: wire) as? [String: Any])
        XCTAssertEqual(ApprovalBindingPolicy.effectiveSwitchState(decoded), 0)
        let raw = AhaKeyAgent.statusReply(physicalAuto, cachedSwitch: nil, cachedLight: nil)
        XCTAssertEqual(raw["switchState"] as? Int, 0)
        XCTAssertEqual(ApprovalBindingPolicy.effectiveSwitchState(raw), 1)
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

    func testOnlyVerifiedManualBindingReportsManualSwitchState() {
        let manual = AgentDeviceStatus(
            battery: 62, signal: 0, firmwareMain: 1, firmwareSub: 0,
            workMode: 0, lightMode: 16, switchState: 1
        )
        let reply = AhaKeyAgent.approvalReply(
            manual, profile: .legacyAfterStatusReadback(), binding: nil, fresh: true
        )
        XCTAssertEqual(reply["switchState"] as? Int, 1)
        XCTAssertEqual(reply["approvalAutoVerified"] as? Bool, false)
        XCTAssertEqual(reply["approvalProofComplete"] as? Bool, true)
        XCTAssertNil(CursorHookHandler.standardOutput(for: reply["switchState"] as? Int))
    }
    private let physicalAuto = AgentDeviceStatus(
        battery: 62, signal: 0, firmwareMain: 1, firmwareSub: 0,
        workMode: 0, lightMode: 16, switchState: 0
    )

    func testFreshPhysicalAutoStatusWinsOverStaleManualCache() {
        let reply = AhaKeyAgent.statusReply(
            physicalAuto, cachedSwitch: 1, cachedLight: 6
        )
        XCTAssertEqual(reply["switchState"] as? Int, 0)
        XCTAssertEqual(reply["lightMode"] as? Int, 16)
    }

    func testFreshPhysicalManualStatusWinsOverStaleAutoCache() {
        let physicalManual = AgentDeviceStatus(
            battery: 62, signal: 0, firmwareMain: 1, firmwareSub: 0,
            workMode: 0, lightMode: 16, switchState: 1
        )
        let reply = AhaKeyAgent.statusReply(
            physicalManual, cachedSwitch: 0, cachedLight: 6
        )
        XCTAssertEqual(reply["switchState"] as? Int, 1)
        XCTAssertEqual(reply["lightMode"] as? Int, 16)
    }

    func testFallbackUsesPhysicalCacheOrUnknown() {
        let cached = AhaKeyAgent.statusReply(
            nil, cachedSwitch: 1, cachedLight: nil
        )
        XCTAssertEqual(cached["switchState"] as? Int, 1)

        let unknown = AhaKeyAgent.statusReply(
            nil, cachedSwitch: nil, cachedLight: nil
        )
        XCTAssertTrue(unknown["switchState"] is NSNull)
    }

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
