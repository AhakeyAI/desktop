import AppKit
import XCTest
@testable import AhaKeyConfig

@MainActor
final class LightBarLayerViewTests: XCTestCase {
    private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)
    func testEightLEDMultitaskStripFillsAvailableWidthWithoutTwoPhantomLEDs() throws {
        let view = LightBarLayerView(barCount: 8)
        view.setFrameSize(CGSize(width: 400, height: 30))
        view.configure(framesPerSecond: nil) { [red] _ in Array(repeating: red, count: 8) }
        view.layout()
        let bars = try XCTUnwrap(view.layer?.sublayers)
        XCTAssertEqual(bars.count, 8)
        XCTAssertEqual(try XCTUnwrap(bars.last).frame.maxX, 384, accuracy: 0.01)
        XCTAssertTrue(bars.allSatisfy { !$0.isHidden })
    }
}
