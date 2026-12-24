import Foundation
import CryptoKit
import XCTest
@testable import AhaKeyConfigShared

final class FirmwareReleaseCatalogTests: XCTestCase {
    private let signer = Curve25519.Signing.PrivateKey()
    private var keys: [String: Data] { ["test": signer.publicKey.rawRepresentation] }
    private let context = FirmwareDesktopContext(version: FirmwareDesktopVersion("0.2.3")!)
    private func entry(_ revision: Int = 1, minimum: String = "0.2.0", channel: FirmwareReleaseCatalog.Channel = .stable,
        visibility: FirmwareReleaseCatalog.Visibility = .user, recommended: Bool = false, recovery: Bool = false,
        path: String = "Firmware/test.hex", hash: String = String(repeating: "a", count: 64),
        capabilities: Set<FirmwareReleaseCatalog.Capability> = [.ordinaryKeys]) -> FirmwareReleaseCatalog.Entry {
        .init(key: "x1-c582-hw1-p1-1.0.0-r00\(revision)", displayName: "Test \(revision)", hardware: "x1-c582-hw1",
            protocolProfile: "p1", capabilities: capabilities, minimumDesktop: minimum, desktopVariants: ["legacy-macos"],
            visibility: visibility, channel: channel, releaseOrder: revision, recommended: recommended, recoverySafe: recovery,
            artifact: .init(filename: "test.hex", sha256: hash, byteCount: 20, bundledPath: path))
    }
    private func envelope(_ entries: [FirmwareReleaseCatalog.Entry], revision: Int = 2) throws -> Data {
        let payload = try JSONEncoder().encode(FirmwareReleaseCatalog(revision: revision, entries: entries))
        return try signed(payload)
    }
    private func signed(_ payload: Data) throws -> Data {
        try JSONEncoder().encode(FirmwareCatalogEnvelope(keyID: "test", payload: payload,
            sha256: SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined(), signature: signer.signature(for: payload)))
    }
    private func verified(_ entries: [FirmwareReleaseCatalog.Entry]) throws -> VerifiedFirmwareCatalog {
        try FirmwareCatalogEnvelope.decodeAndVerify(envelope(entries), publicKeys: keys)
    }
    private func probe(_ key: String) -> Data { Data([0xAA, 0xBB, 0x9F, 0] + Array(key.utf8) + [0xCC, 0xDD]) }

    func testAutomaticUpdateRequiresKnownCurrentIdentityAndNewerInstallableRelease() throws {
        let current = entry(1), newer = entry(2), tooNew = entry(3, minimum: "9.0.0")
        let catalog = try verified([current, newer, tooNew, entry(4, visibility: .engineering)])
        XCTAssertEqual(FirmwareCandidateSelection.newerRelease(catalog: catalog, identity: .key(current.key), context: context)?.key, newer.key)
        XCTAssertNil(FirmwareCandidateSelection.newerRelease(catalog: catalog, identity: .key(newer.key), context: context))
        XCTAssertNil(FirmwareCandidateSelection.newerRelease(catalog: catalog, identity: .key("x1-c582-hw1-p1-1.0.0-r099"), context: context))
        XCTAssertNil(FirmwareCandidateSelection.newerRelease(catalog: catalog, identity: .legacy, context: context))
        XCTAssertNil(FirmwareCandidateSelection.newerRelease(catalog: nil, identity: .key(current.key), context: context))
        let otherHardware = FirmwareDesktopContext(version: FirmwareDesktopVersion("0.2.3")!, hardware: "x1-c582-hw2")
        XCTAssertNil(FirmwareCandidateSelection.newerRelease(catalog: catalog, identity: .key(current.key), context: otherHardware))
    }

    func testSignedCompatibleKeyHasOnlyItsDeclaredImplementedCapabilities() throws {
        let record = entry(2), catalog = try verified([record])
        let profile = FirmwareCapabilityProfile.probeResponse(probe(record.key), hasValidStatusReadback: true, catalog: catalog, context: context)
        XCTAssertEqual(profile.catalogKey, record.key)
        XCTAssertTrue(profile.mayQueryOrdinaryKeys)
        XCTAssertFalse(profile.mayQueryStandby); XCTAssertFalse(profile.mayQueryVoiceOnboarding)
        XCTAssertFalse(profile.mayQueryWS3Display); XCTAssertFalse(profile.mayUseWS3Presentation)
        XCTAssertFalse(profile.canWriteWithoutReadback)
        XCTAssertFalse(ApprovalBindingPolicy.mayAutoApprove(physicalState: 0, fresh: true, profile: profile, binding: nil))
        XCTAssertTrue(ConfigurationCommandPolicy.permits(Data([0xAA, 0xBB, 0x87, 0, 0, 0xCC, 0xDD]), profile: profile))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(Data([0xAA, 0xBB, 0x95, 0xCC, 0xDD]), profile: profile))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(Data([0xAA, 0xBB, 0x98, 1, 0xCC, 0xDD]), profile: profile,
            confirmedWrite: .ws3Presentation, ws3DisplayReadbackVerified: true))
        XCTAssertFalse(FirmwareCapabilityProfile.probeResponse(probe(record.key), hasValidStatusReadback: false, catalog: catalog, context: context).isVerifiedProtocol)
        XCTAssertFalse(FirmwareCapabilityProfile.catalogResponse(probe(record.key)).isVerifiedProtocol)
    }
    func testIndependentOwnerSeesNewSignedCacheWithoutRestartAndRejectsRollback() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = directory.appendingPathComponent("cache.json"), baseline = try envelope([entry()], revision: 2)
        let app = FirmwareCatalogStore(publicKeys: keys, embeddedEnvelope: baseline, cacheURL: cache)
        let agent = FirmwareCatalogStore(publicKeys: keys, embeddedEnvelope: baseline, cacheURL: cache)
        let newer = try envelope([entry(2)], revision: 3)
        _ = try await app.acceptRefresh(newer)
        await agent.reloadPersistedIfChanged()
        var snapshot = await agent.snapshot()
        XCTAssertEqual(snapshot.catalog?.value.revision, 3)
        XCTAssertEqual(snapshot.catalog?.value.entries.first?.key, entry(2).key)
        try baseline.write(to: cache, options: .atomic)
        await agent.reloadPersistedIfChanged()
        snapshot = await agent.snapshot(); XCTAssertEqual(snapshot.catalog?.value.revision, 3)
        try Data("bad signature".utf8).write(to: cache, options: .atomic)
        await agent.reloadPersistedIfChanged()
        snapshot = await agent.snapshot(); XCTAssertEqual(snapshot.catalog?.value.revision, 3)
    }
    @MainActor
    func testSharedPresentationOwnerStopsWritesWhenCurrentCatalogRevokesCapability() async throws {
        let key = FirmwareCapabilityProfile.ws2CatalogKey
        var current = FirmwareRuntimeCatalog.Snapshot(catalog: .builtin, context: context)
        var requests: [Data] = []
        var faults = 0
        let session = WS3PresentationSession(exchange: { request in
            requests.append(request)
            let b = [UInt8](request)
            if b[2] == 0x9F { return self.probe(key) }
            if b[2] == 0x88 {
                if b[3] == 0 { return Data([0xAA, 0xBB, 0x88, 0, 0, 35, 0xCC, 0xDD]) }
                if b[3] == 2 { return Data([0xAA, 0xBB, 0x88, 0, 2, b[4], 0, 0, 0xCC, 0xDD]) }
                return Data([0xAA, 0xBB, 0x88, 0, 3, b[4]] + Array(repeating: 0, count: 10) + [0xCC, 0xDD])
            }
            return Data([0xAA, 0xBB, b[2], 0, 0xCC, 0xDD])
        }, sendSingleDefault: { true }, onFault: { faults += 1 }, catalogSnapshot: { current })
        session.updateConnection(connected: true, generation: 1)
        _ = try await session.activate(.multi)
        let before = requests.count
        // A new, validly signed record keeps ordinary keys but revokes WS3.
        current = .init(catalog: try verified([entry()]), context: context)
        session.observe(WS3TaskMetadata(client: .codex, session: "revoked", event: "CodexPreToolUse")!, state: 2)
        for _ in 0..<50 where faults == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(faults, 1)
        XCTAssertEqual(requests.count, before)
        XCTAssertNil(session.requestedMode)
        XCTAssertFalse(session.overview().connected)
        current = .init(catalog: .builtin, context: context)
        session.updateConnection(connected: true, generation: 2)
        _ = try await session.activate(.multi)
        let beforeRepeat = requests.count
        current = .init(catalog: try verified([entry()]), context: context)
        do { _ = try await session.activate(.multi); XCTFail("Idempotent mode must recheck authority") }
        catch { XCTAssertEqual(error as? WS3PresentationError, .unsupported) }
        XCTAssertEqual(requests.count, beforeRepeat)
        XCTAssertEqual(faults, 2)
    }
    func testAuthenticityAndRollbackAreRequired() throws {
        let bytes = try envelope([entry()])
        XCTAssertEqual(try FirmwareCatalogEnvelope.decodeAndVerify(bytes, publicKeys: keys).value.revision, 2)
        XCTAssertThrowsError(try FirmwareCatalogEnvelope.decodeAndVerify(bytes, publicKeys: [:]))
        XCTAssertThrowsError(try FirmwareCatalogEnvelope.decodeAndVerify(bytes, publicKeys: keys, minimumRevision: 3))
        let original = try JSONDecoder().decode(FirmwareCatalogEnvelope.self, from: bytes)
        let tampered = FirmwareCatalogEnvelope(keyID: original.keyID, payload: original.payload + Data([32]),
            sha256: original.sha256, signature: original.signature)
        XCTAssertThrowsError(try tampered.verified(publicKeys: keys))
        let wrongDigest = FirmwareCatalogEnvelope(keyID: original.keyID, payload: original.payload,
            sha256: String(repeating: "0", count: 64), signature: original.signature)
        XCTAssertThrowsError(try wrongDigest.verified(publicKeys: keys))
    }
    func testMalformedCatalogNeverBecomesAuthority() throws {
        XCTAssertThrowsError(try verified([entry(), entry()]))
        XCTAssertThrowsError(try verified([entry(path: "../escape.hex")]))
        XCTAssertThrowsError(try verified([entry(path: "/absolute.hex")]))
        XCTAssertThrowsError(try verified([entry(hash: "invalid")]))
        XCTAssertThrowsError(try verified([entry(minimum: "current")]))
        XCTAssertThrowsError(try verified([entry(channel: .engineering, recommended: true)]))
        XCTAssertThrowsError(try FirmwareCatalogEnvelope.decodeAndVerify(Data(repeating: 0, count: 2_097_153), publicKeys: keys))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(FirmwareReleaseCatalog(revision: 2, entries: [entry()]))) as? [String: Any])
        object["schemaVersion"] = 99
        XCTAssertThrowsError(try FirmwareCatalogEnvelope.decodeAndVerify(signed(JSONSerialization.data(withJSONObject: object)), publicKeys: keys))
    }
    func testLocalImageNeedsUniqueCompatibleTrustedMatch() throws {
        let hash = String(repeating: "a", count: 64)
        XCTAssertNotNil(FirmwareCandidateSelection.trustedLocalMatch(sha256: hash, catalog: try verified([entry()]), context: context))
        XCTAssertNil(FirmwareCandidateSelection.trustedLocalMatch(sha256: hash, catalog: try verified([entry(), entry(2)]), context: context))
        XCTAssertNil(FirmwareCandidateSelection.trustedLocalMatch(sha256: hash, catalog: try verified([entry(minimum: "1.0.0")]), context: context))
    }
    func testPostFlashRequiresActualRuntimeIdentityAndStatus() {
        let key = entry().key
        XCTAssertEqual(FirmwarePostFlashVerification.evaluate(expectedKey: key, actualKey: key, hasValidStatus: true, sameConnection: true), .verified)
        XCTAssertEqual(FirmwarePostFlashVerification.evaluate(expectedKey: nil, actualKey: key, hasValidStatus: true, sameConnection: true), .missingExpectedIdentity)
        XCTAssertEqual(FirmwarePostFlashVerification.evaluate(expectedKey: key, actualKey: key, hasValidStatus: false, sameConnection: true), .missingStatus)
        XCTAssertEqual(FirmwarePostFlashVerification.evaluate(expectedKey: key, actualKey: key, hasValidStatus: true, sameConnection: false), .connectionChanged)
        XCTAssertEqual(FirmwarePostFlashVerification.evaluate(expectedKey: key, actualKey: nil, hasValidStatus: true, sameConnection: true), .keyUnavailable)
        XCTAssertEqual(FirmwarePostFlashVerification.evaluate(expectedKey: key, actualKey: entry(2).key, hasValidStatus: true, sameConnection: true), .identityMismatch)
    }
    func testArtifactMustMatchExactSignedBytesAndCompatibility() throws {
        let data = Data(repeating: 42, count: 20)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let catalog = try verified([entry(hash: hash)])
        let candidate = try XCTUnwrap(FirmwareCandidateSelection.candidates(catalog: catalog, identity: .legacy, context: context).first)
        XCTAssertNoThrow(try FirmwareArtifactVerification.verify(data, candidate: candidate))
        XCTAssertThrowsError(try FirmwareArtifactVerification.verify(data + Data([0]), candidate: candidate))
        XCTAssertThrowsError(try FirmwareArtifactVerification.verify(Data(repeating: 0, count: 20), candidate: candidate))
        let disabled = try XCTUnwrap(FirmwareCandidateSelection.candidates(catalog: catalog, identity: .readFailed, context: context).first)
        XCTAssertThrowsError(try FirmwareArtifactVerification.verify(data, candidate: disabled))
    }
    func testCacheFallbackRejectsCorruptionRollbackAndRevisionConflict() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = directory.appendingPathComponent("catalog.json")
        let baseline = try envelope([entry()], revision: 3)
        let store = FirmwareCatalogStore(publicKeys: keys, embeddedEnvelope: baseline, cacheURL: cache)
        let newer = try envelope([entry(2)], revision: 4)
        _ = try await store.acceptRefresh(newer)
        do { _ = try await store.acceptRefresh(baseline); XCTFail("rollback") } catch {}
        do { _ = try await store.acceptRefresh(envelope([entry(3)], revision: 4)); XCTFail("same revision changed") } catch {}
        do { _ = try await store.acceptRefresh(Data("broken".utf8)); XCTFail("invalid") } catch {}
        XCTAssertEqual(try Data(contentsOf: cache), newer)
        let restored = FirmwareCatalogStore(publicKeys: keys, embeddedEnvelope: baseline, cacheURL: cache)
        let snapshot = await restored.snapshot()
        XCTAssertEqual(snapshot.source, .cache); XCTAssertEqual(snapshot.catalog?.value.revision, 4)
        try Data("corrupt".utf8).write(to: cache)
        let fallback = await FirmwareCatalogStore(publicKeys: keys, embeddedEnvelope: baseline, cacheURL: cache).snapshot()
        XCTAssertEqual(fallback.source, .embedded); XCTAssertEqual(fallback.catalog?.value.revision, 3)
    }
}
