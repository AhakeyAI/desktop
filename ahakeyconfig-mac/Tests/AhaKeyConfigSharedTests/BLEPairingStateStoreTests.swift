import CoreBluetooth
import XCTest
@testable import AhaKeyConfigShared

final class BLEPairingStateStoreTests: XCTestCase {
    private func makeStore() -> (URL, BLEPairingStateStore) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("pairing.json")
        return (file, BLEPairingStateStore(fileURL: file))
    }

    private func record(_ address: String, paired: Bool = true, connected: Bool = false) -> MacPairingRecord {
        MacPairingRecord(address: address, isPaired: paired, isConnected: connected)
    }

    func testPairingEvidenceAndPausePersistAcrossProcesses() throws {
        let (file, store) = makeStore()
        let target = UUID()
        let address = "D0-F8-AE-1E-7E-05"

        XCTAssertEqual(store.status(for: target, pairedAddresses: []), .unknown)
        store.bind(target, to: address)
        XCTAssertEqual(store.status(for: target, pairedAddresses: ["d0-f8-ae-1e-7e-05"]), .paired)
        store.pause(target)
        XCTAssertEqual(BLEPairingStateStore(fileURL: file).status(for: target, pairedAddresses: []), .manualRequired)
        store.markVerified(target)
        XCTAssertEqual(BLEPairingStateStore(fileURL: file).status(for: target, pairedAddresses: ["d0-f8-ae-1e-7e-05"]), .paired)
    }

    func testForgottenBindingCannotAuthorizeAutomaticConnection() {
        let (_, store) = makeStore()
        let target = UUID()
        store.bind(target, to: "d0-f8-ae-1e-7e-05")
        XCTAssertEqual(store.status(for: target, pairedAddresses: []), .forgotten)
        XCTAssertEqual(store.status(for: target, pairedAddresses: nil), .unknown)
    }

    func testKnownPairedTargetCanReconnectWithoutNewHIDEvidence() {
        let (_, store) = makeStore()
        let target = UUID()
        store.bind(target, to: "d0-f8-ae-1e-7e-05")
        let directory = MacPairingDirectory(store: store, devices: { [self.record("d0-f8-ae-1e-7e-05")] })
        XCTAssertTrue(directory.allowsAutomaticConnection(to: target))
    }

    func testUnknownUUIDAndAdvertisementCannotAuthorizeConnection() {
        let (_, store) = makeStore()
        let directory = MacPairingDirectory(store: store, devices: { [self.record("d0-f8-ae-1e-7e-05")] })
        XCTAssertFalse(directory.allowsAutomaticConnection(to: UUID()))
        XCTAssertEqual(directory.status(for: UUID()), .unknown)
    }

    func testUniqueConnectedPairedAddressEstablishesHIDBindingOnlyAfterTransition() {
        let (_, store) = makeStore()
        let target = UUID()
        var devices = [record("d0-f8-ae-1e-7e-05", connected: true)]
        let directory = MacPairingDirectory(store: store, devices: { devices })
        XCTAssertFalse(directory.allowsAutomaticConnection(to: target, systemConnected: true))
        devices = []
        XCTAssertFalse(directory.allowsAutomaticConnection(to: target, systemConnected: true))
        devices = [record("d0-f8-ae-1e-7e-05", connected: true)]
        XCTAssertTrue(directory.allowsAutomaticConnection(to: target, systemConnected: true))
        XCTAssertEqual(directory.status(for: target), .paired)
    }

    func testDisconnectedIntervalRefreshesBaselineBeforeKeyboardReturns() {
        let (_, store) = makeStore()
        let target = UUID()
        let keyboard = "dc-7f-64-b0-d0-c1"
        let microphone = "9c-5a-8a-5f-3f-8f"
        var devices = [record(microphone, connected: true), record(keyboard, connected: true)]
        let directory = MacPairingDirectory(store: store, devices: { devices })
        directory.observeConnectedDevices()
        devices = [record(microphone, connected: true)]
        directory.observeConnectedDevices()
        devices.append(record(keyboard, connected: true))
        XCTAssertTrue(directory.allowsAutomaticConnection(to: target, systemConnected: true))
        XCTAssertEqual(store.binding(for: target), keyboard)
    }

    func testKeyboardAppearingBesideAlreadyConnectedMicrophoneBindsKeyboardAddress() {
        let (_, store) = makeStore()
        let target = UUID()
        let keyboard = "dc-7f-64-b0-d0-c1"
        var devices = [record("9c-5a-8a-5f-3f-8f", connected: true)]
        let directory = MacPairingDirectory(store: store, devices: { devices })
        XCTAssertFalse(directory.allowsAutomaticConnection(to: target, systemConnected: true))
        devices.append(record(keyboard, connected: true))
        XCTAssertTrue(directory.allowsAutomaticConnection(to: target, systemConnected: true))
        XCTAssertEqual(store.binding(for: target), keyboard)
    }

    func testExistingBindingIsNeverReplacedByAnotherConnectedDevice() {
        let (_, store) = makeStore()
        let target = UUID()
        let keyboard = "d0-f8-ae-1e-7e-05"
        store.bind(target, to: keyboard)
        var devices = [record(keyboard, connected: true)]
        let directory = MacPairingDirectory(store: store, devices: { devices })
        XCTAssertTrue(directory.allowsAutomaticConnection(to: target, systemConnected: true))
        devices.append(record("9c-5a-8a-5f-3f-8f", connected: true))
        XCTAssertTrue(directory.allowsAutomaticConnection(to: target, systemConnected: true))
        XCTAssertEqual(store.binding(for: target), keyboard)
    }

    func testAmbiguousConnectedAddressesDoNotGuessIdentity() {
        let (_, store) = makeStore()
        let target = UUID()
        let directory = MacPairingDirectory(store: store, devices: {
            [self.record("d0-f8-ae-1e-7e-05", connected: true), self.record("aa-bb-cc-dd-ee-ff", connected: true)]
        })
        XCTAssertFalse(directory.allowsAutomaticConnection(to: target, systemConnected: true))
        XCTAssertEqual(directory.status(for: target), .unknown)
    }

    func testForgottenTargetBecomesDurableManualPause() {
        let (file, store) = makeStore()
        let target = UUID()
        var devices = [record("d0-f8-ae-1e-7e-05", connected: true)]
        let directory = MacPairingDirectory(store: store, devices: { devices })
        XCTAssertFalse(directory.allowsAutomaticConnection(to: target, systemConnected: true))
        devices = []
        XCTAssertFalse(directory.allowsAutomaticConnection(to: target, systemConnected: true))
        devices = [record("d0-f8-ae-1e-7e-05", connected: true)]
        XCTAssertTrue(directory.allowsAutomaticConnection(to: target, systemConnected: true))

        devices = []
        XCTAssertFalse(directory.allowsAutomaticConnection(to: target))
        let reloadedStore = BLEPairingStateStore(fileURL: file)
        let reloadedDirectory = MacPairingDirectory(store: reloadedStore, devices: { devices })
        XCTAssertEqual(reloadedDirectory.status(for: target), .manualRequired)
        XCTAssertFalse(reloadedDirectory.allowsAutomaticConnection(to: target, systemConnected: true))
    }

    func testSystemReconnectionAllowsOneAttemptUntilDeviceStatusIsVerified() {
        let (_, store) = makeStore()
        let target = UUID()
        let address = "d0-f8-ae-1e-7e-05"
        store.bind(target, to: address)
        store.pause(target)
        var devices = [record(address)]
        let directory = MacPairingDirectory(store: store, devices: { devices })
        XCTAssertFalse(directory.allowsAutomaticConnection(to: target, systemConnected: true))

        devices = [record(address, connected: true)]
        XCTAssertFalse(directory.allowsAutomaticConnection(to: target))
        XCTAssertTrue(directory.allowsAutomaticConnection(to: target, systemConnected: true))
        XCTAssertEqual(directory.status(for: target), .manualRequired)
        directory.recordAutomaticRecoveryAttempt(for: target)
        XCTAssertFalse(directory.allowsAutomaticConnection(to: target, systemConnected: true))

        devices = [record(address), record("aa-bb-cc-dd-ee-ff", connected: true)]
        XCTAssertFalse(directory.allowsAutomaticConnection(to: target, systemConnected: true))
        devices = [record(address, connected: true)]
        XCTAssertTrue(directory.allowsAutomaticConnection(to: target, systemConnected: true))
        directory.markVerified(target)
        XCTAssertTrue(directory.allowsAutomaticConnection(to: target))
    }

    func testUnchangedVerificationDoesNotRewriteSharedState() throws {
        let (file, store) = makeStore()
        let target = UUID()
        store.bind(target, to: "d0-f8-ae-1e-7e-05")
        let originalDate = Date(timeIntervalSince1970: 1_000)
        try FileManager.default.setAttributes([.modificationDate: originalDate], ofItemAtPath: file.path)
        store.markVerified(target)
        store.bind(target, to: "d0-f8-ae-1e-7e-05")
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(attributes[.modificationDate] as? Date, originalDate)
    }

    func testPairingLossErrorIsNotConfusedWithOrdinaryDisconnect() {
        let error = NSError(domain: CBError.errorDomain, code: CBError.Code.peerRemovedPairingInformation.rawValue)
        XCTAssertTrue(BLEPairingFailure.isPairingLoss(error))
        XCTAssertFalse(BLEPairingFailure.isPairingLoss(nil))
        XCTAssertFalse(BLEPairingFailure.isPairingLoss(NSError(domain: CBError.errorDomain, code: 0)))
    }
}
