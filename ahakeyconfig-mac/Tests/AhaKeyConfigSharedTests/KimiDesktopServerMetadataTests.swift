import XCTest
@testable import AhaKeyConfigShared

final class KimiDesktopServerMetadataTests: XCTestCase {
    private let id = "01" + String(repeating: "A", count: 24)
    private let started: Int64 = 1_800_000_000_000
    private func registration(version: String? = "2.3.2") throws -> KimiDesktopInstanceDiscovery.Registration {
        var object: [String: Any] = ["server_id": id, "pid": 1234, "host": "127.0.0.1", "port": 23456,
                                     "started_at": started, "heartbeat_at": started + 100]
        object["host_version"] = version
        return try XCTUnwrap(KimiDesktopInstanceDiscovery.Registration.parse(
            JSONSerialization.data(withJSONObject: object), filename: id + ".json", nowMilliseconds: started + 200))
    }
    private func body() -> [String: Any] {
        ["server_id": id, "server_version": "2.3.2", "started_at": "2027-01-15T08:00:00.250Z",
         "dangerous_bypass_auth": false, "backend": "v2",
         "capabilities": Dictionary(uniqueKeysWithValues:
            ["websocket", "file_upload", "fs_query", "mcp", "tasks", "terminal"].map { ($0, true) })]
    }
    private func parse(_ body: [String: Any], code: Any = 0) throws -> KimiDesktopServerMetadata? {
        KimiDesktopServerMetadata.parse(try JSONSerialization.data(withJSONObject: ["code": code, "data": body]),
                                        expected: try registration(), installedVersion: "1.1.3")
    }
    func testOfficialShapeBindsServerIdentityAndStartTime() throws {
        let value = try XCTUnwrap(parse(body()))
        XCTAssertEqual(value.serverID, id)
        XCTAssertEqual(value.serverVersion, "2.3.2")
        XCTAssertEqual(value.startedAt, started + 250)
    }
    func testBypassMissingFlagsAndNumericBooleansAreRejected() throws {
        for value: Any in [true, 0, "false"] {
            var changed = body(); changed["dangerous_bypass_auth"] = value
            XCTAssertNil(try parse(changed))
        }
        var changed = body(); changed.removeValue(forKey: "dangerous_bypass_auth")
        XCTAssertNil(try parse(changed))
        changed = body(); changed["capabilities"] = ["websocket": true]
        XCTAssertNil(try parse(changed))
    }
}
