import XCTest
@testable import AhaKeyConfigShared

final class BLELogPolicyTests: XCTestCase {
    /// 一次性运行信息（扫描、特征就绪、用户写操作）：内存诊断级——进内存 Store，但不写 ble-comm.log。
    func testDiagnosticCategorySkipsPersistentLog() {
        let routing = BLELogCategory.diagnostic.routing
        XCTAssertTrue(routing.entersMemoryStore)
        XCTAssertTrue(routing.entersSystemLog)
        XCTAssertFalse(routing.entersPersistentLog)
        XCTAssertFalse(routing.requiresVerboseSession)
    }
}

final class CoreSnapshotChangeSummaryTests: XCTestCase {
    /// 拨杆与模式同时变化：一条摘要，不逐字段多条。
    func testMultipleFieldChangesProduceSingleSummaryLine() {
        var old = CoreDeviceSnapshot()
        old.switchState = 0
        old.workMode = 1
        var new = old
        new.switchState = 1
        new.workMode = 2
        let summary = CoreSnapshotChangeSummary.summarize(from: old, to: new)
        XCTAssertEqual(summary, "模式 1→2, 拨杆 0→1")
    }
}
