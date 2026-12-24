import XCTest
@testable import AhaKeyConfigShared

final class BLEConnectionLockTests: XCTestCase {
    private func makeTempLockURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("BLEConnectionLockTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("ble-owner.lock")
    }

    /// fd 直接 close（模拟进程死亡，不走 LOCK_UN）后锁自动释放，可再 acquire。
    func testAcquireSucceedsAfterFdCloseSimulatingProcessDeath() {
        let url = makeTempLockURL()
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let fd = url.path.withCString { open($0, O_CREAT | O_RDWR, 0o644) }
        XCTAssertGreaterThanOrEqual(fd, 0)
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        close(fd) // 进程死亡等价路径：关闭引用该 open file description 的最后一个 fd

        let lock = BLEConnectionLock(lockURL: url)
        XCTAssertTrue(lock.acquire())
        lock.release()
    }
}
