import XCTest
@testable import AhaKeyConfigShared

final class RotatingLogFileTests: XCTestCase {
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RotatingLogFileTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    private func makeLogFile(maxFileSize: Int = 64, maxArchiveCount: Int = 2) -> RotatingLogFile {
        RotatingLogFile(
            fileURL: tempDirectory.appendingPathComponent("ble-verbose.log"),
            maxFileSize: maxFileSize,
            maxArchiveCount: maxArchiveCount
        )
    }

    private func contents(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    /// 持续写入：最多保留当前 + .1 + .2 共 3 份，最旧的内容被删除。
    func testKeepsAtMostThreeFilesAndDropsOldest() throws {
        let log = makeLogFile(maxFileSize: 8)
        // 每行 8B（"batch-N\n"），每追加一行就触发一次轮转
        for batch in 1 ... 5 {
            try log.append("batch-\(batch)\n")
        }
        XCTAssertEqual(contents(log.fileURL), "batch-5\n")
        XCTAssertEqual(contents(log.archiveURL(index: 1)), "batch-4\n")
        XCTAssertEqual(contents(log.archiveURL(index: 2)), "batch-3\n")
        // 不会产生第 4 份；batch-1 / batch-2 已被删除
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.archiveURL(index: 3).path))
        let files = try FileManager.default.contentsOfDirectory(atPath: tempDirectory.path)
        XCTAssertEqual(files.count, 3)
    }
}
