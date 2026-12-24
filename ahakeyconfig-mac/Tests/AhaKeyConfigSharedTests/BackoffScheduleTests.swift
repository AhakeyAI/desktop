import XCTest
@testable import AhaKeyConfigShared

final class BackoffScheduleTests: XCTestCase {
    /// 空序列注入时回落到默认序列，不崩溃。
    func testEmptyIntervalsFallBackToDefault() {
        let schedule = BackoffSchedule(intervals: [])
        XCTAssertEqual(schedule.intervals, [4, 8, 15, 30])
    }
}
