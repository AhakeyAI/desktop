import Foundation
import XCTest
@testable import AhaKeyConfigShared

final class FirmwareCapabilityProfileTests: XCTestCase {
    func testHW2ModeFourSessionEndAndBrightnessUseNarrowLightingReadback() throws {
        let context = FirmwareDesktopContext(version: FirmwareDesktopVersion("0.2.3")!)
        let runtime = FirmwareRuntimeCatalog.Snapshot(catalog: .builtin, context: context)
        let key = FirmwareCapabilityProfile.hw2FeatureSyncCatalogKey
        let frame = Data([0xAA, 0xBB, 0x9F, 0]) + Data(key.utf8) + Data([0xCC, 0xDD])
        let profile = runtime.profile(frame, hasValidStatus: true)
        let unverified = runtime.profile(frame, hasValidStatus: false)
        let reads: [WS3DisplayItem] = [.brightness, .singleLight(mode: 3, state: 8)]
        for item in reads {
            let query = try XCTUnwrap(item.request)
            XCTAssertTrue(ConfigurationCommandPolicy.permits(query, profile: profile))
            XCTAssertFalse(ConfigurationCommandPolicy.permits(query, profile: unverified))
        }
        let writes = [
            try XCTUnwrap(WS3DisplayPreview.light(effect: 1, brightness: 35).request),
            try XCTUnwrap(WS3DisplaySetting.brightness(35).saveRequest),
            try XCTUnwrap(WS3DisplaySetting.singleLight(mode: 3, state: 8, effect: 1).saveRequest)
        ]
        for write in writes {
            XCTAssertFalse(ConfigurationCommandPolicy.permits(write, profile: profile, confirmedWrite: .ws3Display))
            XCTAssertFalse(ConfigurationCommandPolicy.permits(write, profile: profile, ws3LightingReadbackVerified: true))
            XCTAssertTrue(ConfigurationCommandPolicy.permits(write, profile: profile, confirmedWrite: .ws3Display,
                ws3LightingReadbackVerified: true))
            XCTAssertFalse(ConfigurationCommandPolicy.permits(write, profile: unverified, confirmedWrite: .ws3Display,
                ws3LightingReadbackVerified: true))
        }
    }

    @MainActor
    func testHW2StandbyAndLeverAllowVerifiedEditing() async throws {
        let context = FirmwareDesktopContext(version: FirmwareDesktopVersion("0.2.3")!)
        let runtime = FirmwareRuntimeCatalog.Snapshot(catalog: .builtin, context: context)
        let key = FirmwareCapabilityProfile.hw2FeatureSyncCatalogKey
        let frame = Data([0xAA, 0xBB, 0x9F, 0]) + Data(key.utf8) + Data([0xCC, 0xDD])
        let profile = runtime.profile(frame, hasValidStatus: true)
        let unverified = runtime.profile(frame, hasValidStatus: false)
        let standby = try XCTUnwrap(ConfirmedStandbySetting.request(minutes: 60))
        let positions: [SideSwitchReadback.Position] = [
            .init(bindType: 0, action: Data()), .init(bindType: 1, action: Data())
        ]
        let lever = try XCTUnwrap(SideSwitchBindingConfiguration.request(positions: positions))

        for (read, write, grant) in [
            (Data([0xAA, 0xBB, 0x95, 0xCC, 0xDD]), standby, ConfigurationCommandPolicy.ConfirmedWrite.standby),
            (Data([0xAA, 0xBB, 0x97, 0xCC, 0xDD]), lever, .sideSwitch)
        ] {
            XCTAssertTrue(ConfigurationCommandPolicy.permits(read, profile: profile))
            XCTAssertFalse(ConfigurationCommandPolicy.permits(read, profile: unverified))
            XCTAssertFalse(ConfigurationCommandPolicy.permits(write, profile: profile))
            XCTAssertTrue(ConfigurationCommandPolicy.permits(write, profile: profile, confirmedWrite: grant))
            XCTAssertFalse(ConfigurationCommandPolicy.permits(write, profile: unverified, confirmedWrite: grant))
        }
        let binding = SideSwitchReadback(physicalState: 0, positions: positions)
        XCTAssertFalse(ApprovalBindingPolicy.mayAutoApprove(physicalState: 0, fresh: true, profile: profile, binding: nil))
        XCTAssertFalse(ApprovalBindingPolicy.mayAutoApprove(physicalState: 0, fresh: false, profile: profile, binding: binding))
        XCTAssertTrue(ApprovalBindingPolicy.mayAutoApprove(physicalState: 0, fresh: true, profile: profile, binding: binding))
    }

    func testHW2ArtworkReadsNegotiatesAndRequiresCurrentReadbackForWrites() throws {
        let context = FirmwareDesktopContext(version: FirmwareDesktopVersion("0.2.3")!)
        let runtime = FirmwareRuntimeCatalog.Snapshot(catalog: .builtin, context: context)
        let key = FirmwareCapabilityProfile.hw2FeatureSyncCatalogKey
        let frame = Data([0xAA, 0xBB, 0x9F, 0]) + Data(key.utf8) + Data([0xCC, 0xDD])
        let profile = runtime.profile(frame, hasValidStatus: true)
        let unknownKey = "x1-c582-hw2-p1-1.0.1-r002"
        let unknown = runtime.profile(Data([0xAA, 0xBB, 0x9F, 0]) + Data(unknownKey.utf8) + Data([0xCC, 0xDD]),
            hasValidStatus: true)
        let metadata = try XCTUnwrap(WS3DisplayItem.resourceIntegrity(18).request)
        XCTAssertTrue(ConfigurationCommandPolicy.permits(metadata, profile: profile))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(metadata, profile: unknown))
        for caps in [ACR4Command(.caps, token: 1).request, CompactResourceCommand(.caps, token: 2).request] {
            XCTAssertTrue(ConfigurationCommandPolicy.permits(caps, profile: profile))
            XCTAssertFalse(ConfigurationCommandPolicy.permits(caps, profile: unknown))
        }

        let restore = try XCTUnwrap(WS3ResourceRestoreCommand.request(entry: 18))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(restore, profile: profile, confirmedWrite: .ws3ResourceRestore,
            ws3LightingReadbackVerified: true))
        XCTAssertTrue(ConfigurationCommandPolicy.permits(restore, profile: profile, confirmedWrite: .ws3ResourceRestore,
            ws3DisplayReadbackVerified: true))
        let mode = try XCTUnwrap(WS3PresentationCommand.setMode(.multi).request)
        XCTAssertTrue(runtime.permitsPresentation(key: key))
        XCTAssertFalse(runtime.permitsPresentation(key: unknownKey))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(mode, profile: profile, confirmedWrite: .ws3Presentation,
            ws3LightingReadbackVerified: true))
        XCTAssertTrue(ConfigurationCommandPolicy.permits(mode, profile: profile, confirmedWrite: .ws3Presentation,
            ws3DisplayReadbackVerified: true))
    }

    func testUnknownCatalogDoesNotOpenWrites() {
        let frame = Data([0xAA, 0xBB, 0x9F, 0x00]
            + Array("x1-c582-hw1-p1-1.0.1-r002".utf8) + [0xCC, 0xDD])
        let profile = FirmwareCapabilityProfile.catalogResponse(frame)
        XCTAssertEqual(profile.identity, .unknown("x1-c582-hw1-p1-1.0.1-r002"))
        XCTAssertFalse(profile.canWriteWithoutReadback)
        XCTAssertFalse(profile.canWriteWS3Resources)
    }

    func testOnlyExactSuccessAckWithIndependentStatusOpensLegacyWrites() {
        let ack = Data([0xAA, 0xBB, 0x9F, 0, 0xCC, 0xDD])
        let profile = FirmwareCapabilityProfile.probeResponse(ack, hasValidStatusReadback: true)
        XCTAssertEqual(profile.identity, .legacy)
        XCTAssertTrue(ConfigurationCommandPolicy.permits(Data([0xAA, 0xBB, 0x04, 0xCC, 0xDD]), profile: profile))
        let noStatus = FirmwareCapabilityProfile.probeResponse(ack, hasValidStatusReadback: false)
        XCTAssertEqual(noStatus.identity, .unknown(nil))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(Data([0xAA, 0xBB, 0x04, 0xCC, 0xDD]), profile: noStatus))
    }

    func testAllCatalogErrorStatusesCannotEnableLegacyWritesOrAutoApproval() {
        let save = Data([0xAA, 0xBB, 0x04, 0xCC, 0xDD])
        for status: UInt8 in 1...255 {
            let error = Data([0xAA, 0xBB, 0x9F, status, 0xCC, 0xDD])
            let profile = FirmwareCapabilityProfile.probeResponse(error, hasValidStatusReadback: true)
            XCTAssertEqual(profile.identity, .unknown(nil), "status=\(status)")
            XCTAssertFalse(ConfigurationCommandPolicy.permits(save, profile: profile), "status=\(status)")
            XCTAssertFalse(ApprovalBindingPolicy.mayAutoApprove(physicalState: 0, fresh: true, profile: profile, binding: nil))
        }
    }
}
