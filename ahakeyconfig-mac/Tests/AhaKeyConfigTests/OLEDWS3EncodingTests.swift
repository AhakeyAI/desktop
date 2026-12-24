import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AhaKeyConfigShared
@testable import AhaKeyConfig

final class OLEDWS3EncodingTests: XCTestCase {
    private func gif(frameCount: Int, distinctFrames: Bool = false) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("frames.gif")
        let space = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(data: nil, width: 160, height: 80, bitsPerComponent: 8,
            bytesPerRow: 160 * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 80))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frameCount, nil))
        for index in 0..<frameCount {
            if distinctFrames {
                let colors: [CGColor] = [CGColor(red: 1, green: 0, blue: 0, alpha: 1),
                    CGColor(red: 0, green: 1, blue: 0, alpha: 1), CGColor(red: 0, green: 0, blue: 1, alpha: 1)]
                context.setFillColor(colors[index % colors.count])
                context.fill(CGRect(x: 0, y: 0, width: 160, height: 80))
                CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
            } else { CGImageDestinationAddImage(destination, image, nil) }
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    func testGIFOverTargetCapacityIsRejectedWithoutTruncationButLegacyLimitRemains() throws {
        let url = try gif(frameCount: 9)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        XCTAssertEqual(OLEDFrameEncoder.frameCount(at: url), 9)
        XCTAssertThrowsError(try OLEDFrameEncoder.frames(fromGIFAt: url, maximumFrames: 8))
        XCTAssertEqual(try OLEDFrameEncoder.frames(fromGIFAt: url, maximumFrames: 12).count, 9)
        XCTAssertEqual(try OLEDFrameEncoder.frames(fromGIFAt: url).count, 9)
    }
}
