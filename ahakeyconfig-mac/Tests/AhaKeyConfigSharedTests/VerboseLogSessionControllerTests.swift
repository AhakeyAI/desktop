import XCTest
@testable import AhaKeyConfigShared

final class VerboseLogSessionControllerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    /// 手动关闭立即生效，之后的时钟推进不再报自动关闭。
    func testManualStopTakesEffectImmediately() {
        var session = VerboseLogSessionController()
        session.start(now: t0)
        session.stop()
        XCTAssertFalse(session.isActive)
        XCTAssertNil(session.endDate)
        XCTAssertFalse(session.advance(to: t0.addingTimeInterval(15 * 60)))
    }
}
