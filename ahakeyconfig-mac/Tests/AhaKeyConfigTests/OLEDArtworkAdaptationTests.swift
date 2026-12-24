import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AhaKeyConfigShared
@testable import AhaKeyConfig

final class OLEDArtworkAdaptationTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func gif(_ count: Int) throws -> URL {
        let url = try directory().appendingPathComponent("source.gif")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 160, height: 80, bitsPerComponent: 8, bytesPerRow: 640,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for index in 0..<count {
            let red = CGFloat(index) / CGFloat(max(1, count - 1))
            ctx.setFillColor(CGColor(red: red, green: 0, blue: 1 - red, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 80))
            CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(dest)); return url
    }
    func testOversizedAnimationSamplesAcrossTheWholeClipForBothCapacities() throws {
        let url = try gif(13)
        let all = try OLEDFrameEncoder.frames(fromGIFAt: url)
        for (entry, maximum) in [(UInt8(0), 8), (UInt8(18), 12)] {
            let result = try OLEDFrameEncoder.adaptedFrames(at: url, maximumFrames: maximum)
            XCTAssertEqual(result.sourceFrameCount, 13); XCTAssertEqual(result.frames.count, maximum)
            XCTAssertEqual(result.frames.first, all.first); XCTAssertEqual(result.frames.last, all.last)
            XCTAssertEqual(Set(result.frames).count, maximum)
            XCTAssertEqual(try WS3ResourcePayload(entryID: entry, frames: result.frames).bytes.count, maximum * 28_672)
        }
    }
    func testSamplingBoundsAndExtremeMetadataDoNotOverflow() throws {
        XCTAssertThrowsError(try OLEDFrameEncoder.frameSelection(sourceCount: 0, maximumFrames: 8))
        XCTAssertThrowsError(try OLEDFrameEncoder.frameSelection(sourceCount: 8, maximumFrames: 0))
        XCTAssertThrowsError(try OLEDFrameEncoder.frameSelection(sourceCount: 100, maximumFrames: 71))
        XCTAssertEqual(try OLEDFrameEncoder.frameSelection(sourceCount: 100, maximumFrames: 1), [0])
        XCTAssertEqual(try OLEDFrameEncoder.frameSelection(sourceCount: 3, maximumFrames: 8), [0, 1, 2])
        let indices = try OLEDFrameEncoder.frameSelection(sourceCount: Int.max, maximumFrames: 70)
        XCTAssertEqual(indices.first, 0); XCTAssertEqual(indices.last, Int.max - 1)
        XCTAssertEqual(Set(indices).count, 70); XCTAssertEqual(indices, indices.sorted())
    }
}
