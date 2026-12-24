import Foundation
import XCTest
@testable import AhaKeyConfigShared

final class CodexDesktopSettingsFrameTests: XCTestCase {
    private func fixture(settings: [String: Any] = ["approvalPolicy": "on-request", "permissions": ":workspace"]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "type": "broadcast", "method": "thread-stream-state-changed", "version": 11,
            "sourceClientId": "owner", "unrelated": ["text": "DO_NOT_RETAIN"],
            "params": ["hostId": "local", "conversationId": "thread", "change": [
                "type": "snapshot", "conversationState": ["id": "thread", "messages": ["DO_NOT_RETAIN"],
                    "latestThreadSettings": settings.merging(["model": "DO_NOT_RETAIN"]) { old, _ in old }]]]
        ])
    }

    private func read(_ data: Data, maximumRequested: ((Int) -> Void)? = nil) throws -> [String: Any] {
        var offset = 0
        return try CodexDesktopSettingsFrame.read(length: UInt32(data.count)) { count in
            maximumRequested?(count)
            let next = min(data.count, offset + count)
            defer { offset = next }
            return data.subdata(in: offset..<next)
        }
    }

    private func settings(_ frame: [String: Any]) throws -> [String: Any] {
        let params = try XCTUnwrap(frame["params"] as? [String: Any])
        let change = try XCTUnwrap(params["change"] as? [String: Any])
        let state = try XCTUnwrap(change["conversationState"] as? [String: Any])
        return try XCTUnwrap(state["latestThreadSettings"] as? [String: Any])
    }

    func testRetainsCustomSandboxAndStructuredApprovalBaseline() throws {
        let expected: [String: Any] = ["approvalPolicy": ["reject": ["sandbox_approval": false]],
            "sandboxPolicy": ["type": "workspaceWrite", "writableRoots": ["/tmp/项目", "/tmp/assets"], "networkAccess": false]]
        let actual = try settings(read(fixture(settings: expected)))
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys]),
            try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys]))
        _ = try CodexDesktopSessionBridge.Settings(encoded: JSONSerialization.data(withJSONObject: actual))
    }

    func testRejectsMalformedDiscardedValues() {
        let malformed = [
            #"{"ignored":"\x"}"#, #"{"ignored":"\uD800"}"#, #"{"ignored":"\uDC00"}"#,
            #"{"ignored":[1,]}"#, #"{"ignored":{"a":true,}}"#, #"{"ignored":01}"#,
            #"{"ignored":1.}"#, #"{"ignored":1e+}"#, #"{"ignored":tru}"#, #"{"ignored":"unterminated}"#
        ]
        for text in malformed {
            XCTAssertThrowsError(try read(Data(text.utf8)), text)
        }
        for bytes: [UInt8] in [[0xC0, 0xAF], [0xED, 0xA0, 0x80], [0xF4, 0x90, 0x80, 0x80], [0xE4, 0x22]] {
            let data = Data("{\"ignored\":\"".utf8) + Data(bytes) + Data("\"}".utf8)
            XCTAssertThrowsError(try read(data))
        }
    }

    func testRejectsTruncatedReadAndPropagatesDeadlineWithoutHeaderSizedAllocation() {
        XCTAssertThrowsError(try CodexDesktopSettingsFrame.read(length: 100) { _ in Data([123]) })
        XCTAssertThrowsError(try CodexDesktopSettingsFrame.read(length: UInt32.max) { count in
            XCTAssertEqual(count, 65_536)
            throw CodexDesktopSessionBridge.BridgeError.timedOut
        }) { XCTAssertEqual($0 as? CodexDesktopSessionBridge.BridgeError, .timedOut) }
    }

    func testRejectsExcessiveDepthAndTrailingFrames() {
        let deep = "{\"ignored\":" + String(repeating: "[", count: 600) + "0" + String(repeating: "]", count: 600) + "}"
        for text in [deep, "{}{}", "[]", "{\"ignored\":true} trailing"] {
            XCTAssertThrowsError(try read(Data(text.utf8)))
        }
        XCTAssertThrowsError(try CodexDesktopSettingsFrame.read(length: 0) { _ in XCTFail("Empty frame must not read"); return Data() })
    }
}
