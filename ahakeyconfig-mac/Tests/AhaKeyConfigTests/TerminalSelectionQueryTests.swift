import Foundation
import XCTest
@testable import AhaKeyConfig

final class TerminalSelectionQueryTests: XCTestCase {
    private func field(_ descriptor: NSAppleEventDescriptor?, _ key: String) -> NSAppleEventDescriptor? {
        descriptor?.forKeyword(TerminalSelectionQuery.code(key))
    }
    func testTerminalRequestReadsOnlyTTYOfSelectedTabInFrontWindow() throws {
        let request = try TerminalSelectionQuery.makeGetTTYEvent(processID: 123, provider: .terminal)
        XCTAssertEqual(request.eventClass, TerminalSelectionQuery.code("core"))
        XCTAssertEqual(request.eventID, TerminalSelectionQuery.code("getd"))
        let tty = request.paramDescriptor(forKeyword: TerminalSelectionQuery.code("----"))
        XCTAssertEqual(field(tty, "seld")?.typeCodeValue, TerminalSelectionQuery.code("ttty"))
        let tab = field(tty, "from")
        XCTAssertEqual(field(tab, "seld")?.typeCodeValue, TerminalSelectionQuery.code("tcnt"))
        let window = field(tab, "from")
        XCTAssertEqual(field(window, "want")?.typeCodeValue, TerminalSelectionQuery.code("cwin"))
        XCTAssertEqual(field(window, "seld")?.int32Value, 1)
        XCTAssertEqual(field(window, "from")?.descriptorType, TerminalSelectionQuery.code("null"))
        let target = try XCTUnwrap(request.attributeDescriptor(forKeyword: TerminalSelectionQuery.code("addr")))
        XCTAssertEqual(target.descriptorType, TerminalSelectionQuery.code("kpid"))
        XCTAssertThrowsError(try TerminalSelectionQuery.makeGetTTYEvent(processID: 0, provider: .terminal))
    }
}
