import CoreBluetooth
import AhaKeyConfigShared
import XCTest
@testable import AhaKeyConfig

/// AHK-061：图片数据块的 0x81 确认等待必须在超时 / 断线 / 设备回包任一路径上及时结束。
@MainActor
final class OLEDDataWriteResultTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testDeviceRejectionIsReported() async {
        let manager = makeManager()
        let reject = Data([0xAA, 0xBB, AhaKeyCommand.cmdWriteResult, 0x02, 0xCC, 0xDD])

        do {
            try await manager.awaitDataWriteResult(timeoutSeconds: 5) {
                manager.parseProtocolResponse(reject)
            }
            XCTFail("expected rejection")
        } catch OLEDUploadError.deviceRejected(let command, let status) {
            XCTAssertEqual(command, AhaKeyCommand.cmdWriteResult)
            XCTAssertEqual(status, 0x02)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testLateWriteResultAfterTimeoutIsIgnored() async {
        let manager = makeManager()
        let ack = Data([0xAA, 0xBB, AhaKeyCommand.cmdWriteResult, 0x00, 0xCC, 0xDD])

        do {
            try await manager.awaitDataWriteResult(timeoutSeconds: 0.1) {}
            XCTFail("expected timeout")
        } catch {}
        manager.parseProtocolResponse(ack)
        manager.finishDataWrite(.success(()))
    }

    func testTimedOutConnectionRejectsRetryBeforeLateAckCanConfirmIt() async {
        let manager = makeManager()
        do {
            try await manager.awaitDataWriteResult(timeoutSeconds: 0.01) {}
            XCTFail("expected timeout")
        } catch {}
        XCTAssertTrue(manager.dataWriteRequiresReconnect)
        var sentRetry = false
        do {
            try await manager.awaitDataWriteResult(timeoutSeconds: 1) {
                sentRetry = true
                manager.parseProtocolResponse(Data([0xAA, 0xBB, 0x81, 0x00, 0xCC, 0xDD]))
            }
            XCTFail("must reconnect before retry")
        } catch OLEDUploadError.reconnectRequired {
        } catch { XCTFail("unexpected error: \(error)") }
        XCTAssertFalse(sentRetry)
    }

    func testStandardTelemetryIsNotFilteredAsProtocolAcknowledgement() {
        let manager = makeManager()
        for uuid in [AhaKeyBLEManager.batteryLevelCharUUID, AhaKeyBLEManager.firmwareRevisionCharUUID,
                     AhaKeyBLEManager.modelNumberCharUUID] {
            let characteristic = CBMutableCharacteristic(type: uuid, properties: .read, value: nil, permissions: .readable)
            XCTAssertTrue(manager.acceptsNotification(characteristic))
        }
        let staleAck = CBMutableCharacteristic(type: AhaKeyBLEManager.notifyCharUUID, properties: .notify, value: nil, permissions: .readable)
        XCTAssertFalse(manager.acceptsNotification(staleAck))
    }

    private func makeManager() -> AhaKeyBLEManager {
        AhaKeyBLEManager(
            startServices: false,
            logStore: BLELogStore(
                verboseLogFileURL: directory.appendingPathComponent("verbose.log"),
                persistentLogFileURL: directory.appendingPathComponent("persistent.log")
            ),
            connectionLock: BLEConnectionLock(lockURL: directory.appendingPathComponent("owner.lock")),
            ideStateDirectoryURL: directory.appendingPathComponent("state")
        )
    }
}
