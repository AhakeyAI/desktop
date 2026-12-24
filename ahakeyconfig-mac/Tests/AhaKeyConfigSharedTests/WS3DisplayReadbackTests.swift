import XCTest
@testable import AhaKeyConfigShared

final class WS3DisplayReadbackTests: XCTestCase {
    private let integrity = Data([0xAA, 0xBB, 0x88, 0, 3, 0, 1, 0, 0, 0x70, 0, 0, 0xCC, 0xDD, 0x11, 0x22, 0xCC, 0xDD])
    private let basic = Data([0xAA, 0xBB, 0x88, 0, 2, 0, 1, 2, 0xCC, 0xDD])
    func testDecoderHandlesEveryFragmentationAndCoalescingBoundary() {
        for split in 0...integrity.count {
            var decoder = DeviceFrameDecoder()
            let frames = decoder.append(Data(integrity.prefix(split))) + decoder.append(Data(integrity.dropFirst(split)))
            XCTAssertEqual(frames, [integrity], "split=\(split)")
        }
        var decoder = DeviceFrameDecoder()
        XCTAssertEqual(decoder.append(integrity + basic), [integrity, basic])
    }
}
