import XCTest
@testable import AhaKeyConfigShared

final class KimiDesktopPermissionBridgeTests: XCTestCase {
    private let id = "01KIMI_AUTHORIZED_SESSION"
    private actor Server {
        var permission: KimiDesktopPermissionBridge.Mode = .yolo
        var paths: [String] = []
        func request(mode: KimiDesktopPermissionBridge.Mode?, method: String, path: String, body: Data?) throws -> Data {
            paths.append(method + " " + path)
            if method == "GET" { return try encode(["permission": permission.rawValue]) }
            let object = try JSONSerialization.jsonObject(with: XCTUnwrap(body)) as! [String: Any]
            let config = try XCTUnwrap(object["agent_config"] as? [String: String])
            XCTAssertEqual(object.count, 1); XCTAssertEqual(config.count, 1)
            let next = try XCTUnwrap(KimiDesktopPermissionBridge.Mode(rawValue: XCTUnwrap(config["permission_mode"])))
            XCTAssertEqual(next, mode)
            permission = next
            throw KimiDesktopPermissionBridge.Failure.unavailable
        }
        func encode(_ data: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: ["code": 0, "data": data]) }
    }
    private func bridge(_ server: Server) -> KimiDesktopPermissionBridge {
        .init(authorization: { id, _ in id == "01KIMI_AUTHORIZED_SESSION" }, exchange: { _, mode, method, path, _, body in
            try await server.request(mode: mode, method: method, path: path, body: body)
        })
    }
    func testUnauthorizedOrInvalidTargetSendsNothing() async {
        let server = Server(), api = bridge(server)
        for id in ["unapproved", "../other", "a/b", "a?token=x", "a\n", ""] {
            do { _ = try await api.readPermission(sessionID: id); XCTFail("Unapproved target") } catch {}
        }
        let paths = await server.paths; XCTAssertTrue(paths.isEmpty)
    }
    func testLostReplyReadsBackWithoutRetryingPost() async throws {
        let server = Server()
        let result = try await bridge(server).setPermission(sessionID: id, expecting: .yolo, to: .auto)
        XCTAssertEqual(result.mode, .auto)
        let paths = await server.paths; XCTAssertEqual(paths.filter { $0.hasPrefix("POST") }.count, 1)
    }
}
