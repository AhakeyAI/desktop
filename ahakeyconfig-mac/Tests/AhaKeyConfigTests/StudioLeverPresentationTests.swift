import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

final class StudioLeverPresentationTests: XCTestCase {
    func testOnlyPhysicalCodexModeOffersManagement() {
        for mode in 0..<4 {
            let notice = StudioLeverPresentation.notice(position: 1, action: .automatic, mode: mode, codexManaged: false,
                                                        backgroundConnected: true, hooksInstalled: true)
            XCTAssertEqual(notice.offersCodexManagement, mode == 2)
            XCTAssertEqual(notice.title, "拨杆在下")
            XCTAssertEqual(notice.subtitle, "自动批准")
            if mode != 2 { XCTAssertFalse(notice.message.contains("Codex")) }
        }
    }

    func testCustomNotificationsUsePhysicalPositionAndActualAction() {
        let shortcut = StudioLeverPresentation.notice(position: 0, action: .shortcut,
            bytes: Data([0x73, 2, 0xE3, 4]), mode: 2, codexManaged: false,
            backgroundConnected: true, hooksInstalled: true)
        XCTAssertEqual(shortcut.title, "拨杆在上")
        XCTAssertEqual(shortcut.subtitle, "快捷键")
        XCTAssertEqual(shortcut.message, "\(HIDUsage.name(for: 0xE3)) + \(HIDUsage.name(for: 4))")
        XCTAssertFalse(shortcut.offersCodexManagement)

        let macro = StudioLeverPresentation.notice(position: 1, action: .macro,
            bytes: Data([0x74, 6, 1, 4, 3, 17, 2, 4]), mode: 2, codexManaged: false,
            backgroundConnected: true, hooksInstalled: true)
        XCTAssertEqual(macro.title, "拨杆在下")
        XCTAssertEqual(macro.subtitle, "宏")
        XCTAssertEqual(macro.message, "按下 A → 延时 51 ms → 松开 A")
        XCTAssertFalse(macro.offersCodexManagement)
    }
}
