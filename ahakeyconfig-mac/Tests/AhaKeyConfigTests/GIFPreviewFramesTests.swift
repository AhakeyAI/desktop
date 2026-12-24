import XCTest
import ImageIO
import VibeBar
@testable import AhaKeyConfig

@MainActor
final class GIFPreviewFramesTests: XCTestCase {
    private var artwork: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/DefaultOLED/claude_0.gif")
    }

    func testRepeatedLayoutAndZeroSizedLayoutKeepCachedImage() throws {
        let frames = GIFPreviewFrames()
        frames.load(path: artwork.path, maximumPixelSize: 320)
        frames.updateViewport(size: CGSize(width: 140, height: 70), backingScale: 2)
        let original = try XCTUnwrap(frames.image(at: 7))
        XCTAssertFalse(frames.updateViewport(size: CGSize(width: 140, height: 70), backingScale: 2))
        XCTAssertFalse(frames.updateViewport(size: .zero, backingScale: 2))
        XCTAssertFalse(frames.updateViewport(size: CGSize(width: CGFloat.infinity, height: 70), backingScale: 2))
        XCTAssertTrue(try XCTUnwrap(frames.image(at: 7)) === original)
        XCTAssertFalse(frames.load(path: artwork.path, maximumPixelSize: 320))
    }

    func testLayerUsesViewportAndRefreshesFrameAfterResize() throws {
        let view = AnimatedGIFLayerView(frame: CGRect(x: 0, y: 0, width: 140, height: 70))
        view.configure(path: artwork.path, fps: 10, maxPixelSize: 320, plays: false)
        let initial = try XCTUnwrap(view.layer?.contents) as! CGImage
        XCTAssertEqual(initial.height, 140)
        view.setFrameSize(CGSize(width: 140, height: 140))
        view.layout()
        let resized = try XCTUnwrap(view.layer?.contents) as! CGImage
        XCTAssertEqual(resized.width, 280)
        XCTAssertGreaterThan(resized.height, initial.height)
    }
}
