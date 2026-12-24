import Foundation
import XCTest
@testable import AhaKeyConfig

final class FirmwareImageValidatorTests: XCTestCase {
    func testBundledFirmwarePassesIntelHEXAndHashValidation() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = packageRoot
            .appendingPathComponent("Resources/FirmwareFlasher/firmware")
            .appendingPathComponent(AhaKeyFirmwareFlasherResources.bundledFirmwareFileName)

        let descriptor = try FirmwareImageValidator.validate(url: url, isBundled: true)

        XCTAssertEqual(descriptor.sha256, AhaKeyFirmwareFlasherResources.bundledFirmwareSHA256)
        XCTAssertTrue(descriptor.isBundled)
    }

    func testInvalidIntelHEXRecordsAreRejected() throws {
        let cases: [(String, FirmwareImageValidationError)] = [
            (":0100000001FF\n:00000001FF\n", .invalidChecksum(line: 1)),
            (":00000001FF\n", .missingDataRecord),
            (":0100000001FE\n", .missingEOF),
            (":020000040007F3\n:0100000001FE\n:00000001FF\n", .addressOutOfRange(line: 2, maximumExclusive: 0x70000)),
            (":0100000400FB\n:00000001FF\n", .malformedRecord(line: 1)),
            (":0100000001FE\n:00000001FF\n:0400000500000000F7\n", .malformedRecord(line: 3))
        ]
        for (contents, expected) in cases {
            let url = try temporaryHEX(contents: contents)
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertThrowsError(try FirmwareImageValidator.validate(url: url), contents) {
                XCTAssertEqual($0 as? FirmwareImageValidationError, expected, contents)
            }
        }
    }

    func testStagerRejectsFirmwareChangedAfterValidation() throws {
        let url = try temporaryHEX(contents: ":0100000001FE\n:00000001FF\n")
        defer { try? FileManager.default.removeItem(at: url) }
        let descriptor = try FirmwareImageValidator.validate(url: url)

        try Data(":0100000002FD\n:00000001FF\n".utf8).write(to: url, options: .atomic)

        XCTAssertThrowsError(try FirmwareImageStager.stage(descriptor)) { error in
            XCTAssertEqual(error as? FirmwareFlasherError, .firmwareChanged)
        }
    }

    private func temporaryHEX(contents: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("hex")
        try Data(contents.utf8).write(to: url, options: .atomic)
        return url
    }
}
