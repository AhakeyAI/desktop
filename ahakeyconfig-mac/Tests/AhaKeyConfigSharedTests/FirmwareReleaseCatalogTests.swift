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
        capabilities: Set<FirmwareReleaseCatalog.Capability> = [.ordinaryKeys], automaticUpdate: Bool? = true) -> FirmwareReleaseCatalog.Entry {
        .init(key: "x1-c582-hw1-p1-1.0.0-r00\(revision)", displayName: "Test \(revision)", hardware: "x1-c582-hw1",
            protocolProfile: "p1", capabilities: capabilities, minimumDesktop: minimum, desktopVariants: ["legacy-macos"],
            visibility: visibility, channel: channel, releaseOrder: revision, automaticUpdate: automaticUpdate,
            recommended: recommended, recoverySafe: recovery,
            artifact: .init(filename: "test.hex", sha256: hash, byteCount: 20, bundledPath: path))
    }
    private func r014Entry(_ board: String, capabilities: Set<FirmwareReleaseCatalog.Capability>) -> FirmwareReleaseCatalog.Entry {
        .init(key: "x1-c582-\(board)-p1-1.0.1-r014", displayName: "R014 \(board.uppercased())",
            hardware: "x1-c582-\(board)", protocolProfile: "p1", capabilities: capabilities,
            minimumDesktop: "0.2.5", desktopVariants: ["legacy-macos"], visibility: .user,
            channel: .stable, releaseOrder: 14, automaticUpdate: true,
            artifact: .init(filename: "\(board).hex", sha256: String(repeating: "a", count: 64),
                byteCount: 20, bundledPath: "Firmware/\(board).hex"))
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

    func testAutomaticUpdateMissingFalseAndWrongTypeAreNotDiscoveryPermissions() throws {
        let current = entry(1)
        let disabled = entry(2, automaticUpdate: false)
        let legacyMissing = entry(3, automaticUpdate: nil)
        let enabled = entry(4, automaticUpdate: true)
        let catalog = try verified([current, disabled, legacyMissing, enabled])
        XCTAssertEqual(FirmwareCandidateSelection.newerRelease(catalog: catalog, identity: .key(current.key), context: context)?.key, enabled.key)
        let withoutEnabled = try verified([current, disabled, legacyMissing])
        XCTAssertNil(FirmwareCandidateSelection.newerRelease(catalog: withoutEnabled, identity: .key(current.key), context: context))

        let encoded = try JSONEncoder().encode(disabled)
        XCTAssertNotNil(String(decoding: encoded, as: UTF8.self).range(of: "\"automaticUpdate\":false"))
        let missing = try JSONEncoder().encode(legacyMissing)
        XCTAssertNil(String(decoding: missing, as: UTF8.self).range(of: "automaticUpdate"))
        XCTAssertNil(try JSONDecoder().decode(FirmwareReleaseCatalog.Entry.self, from: missing).automaticUpdate)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: missing) as? [String: Any])
        object["automaticUpdate"] = "true"
        XCTAssertThrowsError(try JSONDecoder().decode(FirmwareReleaseCatalog.Entry.self,
            from: JSONSerialization.data(withJSONObject: object)))
    }

    func testExplicitlyDisabledReleaseCannotReceiveFallbackRecommendedBadge() throws {
        let disabled = entry(2, automaticUpdate: false)
        let disabledCandidate = try XCTUnwrap(FirmwareCandidateSelection.candidates(
            catalog: verified([disabled]), identity: .legacy, context: context).first)
        XCTAssertFalse(disabledCandidate.badges.contains(.recommended))
        let legacy = entry(2, automaticUpdate: nil)
        let legacyCandidate = try XCTUnwrap(FirmwareCandidateSelection.candidates(
            catalog: verified([legacy]), identity: .legacy, context: context).first)
        XCTAssertTrue(legacyCandidate.badges.contains(.recommended))
    }

    func testHW2LegacyAndOTAContextsRejectArbitraryKeys() {
        for key in FirmwareCapabilityProfile.hw2CatalogKeys {
            XCTAssertEqual(context.forConnectedDevice(catalogKey: key).hardware, "x1-c582-hw2")
        }
        XCTAssertEqual(context.forConnectedDevice(catalogKey: "x1-c582-hw2-p1-9.9.9-r999").hardware, "x1-c582-hw1")
    }

    func testFrozenSevenCapabilitiesHavePositiveAndNegativeGates() throws {
        let all: Set<FirmwareReleaseCatalog.Capability> = [.ordinaryKeys, .voiceOnboarding, .sideSwitchBindings,
            .standby, .ws3Display, .ws3Resources, .ws3Presentation]
        let cases: [(FirmwareReleaseCatalog.Capability, Data, ConfigurationCommandPolicy.ConfirmedWrite)] = [
            (.ordinaryKeys, Data([0xAA, 0xBB, 0x87, 0, 0, 0xCC, 0xDD]), .none),
            (.voiceOnboarding, Data([0xAA, 0xBB, 0x96, 0xCC, 0xDD]), .none),
            (.sideSwitchBindings, Data([0xAA, 0xBB, 0x97, 0xCC, 0xDD]), .none),
            (.standby, Data([0xAA, 0xBB, 0x95, 0xCC, 0xDD]), .none),
            (.ws3Display, Data([0xAA, 0xBB, 0x88, 0, 0xCC, 0xDD]), .none),
            (.ws3Resources, Data([0xAA, 0xBB, 0x88, 2, 0, 0xCC, 0xDD]), .none),
            (.ws3Presentation, Data([0xAA, 0xBB, 0x98, 0, 0xCC, 0xDD]), .ws3Presentation)
        ]
        let desktop = FirmwareDesktopContext(version: FirmwareDesktopVersion("0.2.5")!)
        for board in ["hw1", "hw2"] {
            let record = r014Entry(board, capabilities: all)
            let deviceContext = desktop.forConnectedDevice(catalogKey: record.key)
            let profile = FirmwareCapabilityProfile.probeResponse(probe(record.key), hasValidStatusReadback: true,
                catalog: try verified([record]), context: deviceContext)
            XCTAssertTrue(profile.isVerifiedProtocol)
            for (capability, command, write) in cases {
                XCTAssertTrue(ConfigurationCommandPolicy.permits(command, profile: profile, confirmedWrite: write,
                    ws3DisplayReadbackVerified: true), "Declared gate failed: \(board) \(capability)")
                let limited = r014Entry(board, capabilities: all.subtracting([capability]))
                let limitedProfile = FirmwareCapabilityProfile.probeResponse(probe(limited.key), hasValidStatusReadback: true,
                    catalog: try verified([limited]), context: deviceContext)
                XCTAssertFalse(limitedProfile.supports(capability))
                XCTAssertFalse(ConfigurationCommandPolicy.permits(command, profile: limitedProfile, confirmedWrite: write,
                    ws3DisplayReadbackVerified: true), "Omitted capability opened gate: \(board) \(capability)")
            }
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(
                FirmwareReleaseCatalog(revision: 14, entries: [record]))) as? [String: Any])
            var entries = try XCTUnwrap(object["entries"] as? [[String: Any]])
            entries[0]["capabilities"] = ["ordinaryKeys", "unknownFutureCapability"]
            object["entries"] = entries
            XCTAssertThrowsError(try FirmwareReleaseCatalog.decode(JSONSerialization.data(withJSONObject: object)))
        }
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
    func testSignedRestrictionOfBuiltinKeyDoesNotRetainBuiltinGrants() throws {
        let limited = try verified([entry()])
        let profile = FirmwareCapabilityProfile.catalogResponse(probe(FirmwareCapabilityProfile.ws2CatalogKey), catalog: limited, context: context)
        XCTAssertTrue(profile.mayQueryOrdinaryKeys); XCTAssertFalse(profile.mayQuerySideSwitchBindings)
        XCTAssertFalse(profile.mayQueryWS3Resources)
        for record in [entry(2, minimum: "9.0.0"), entry(2, visibility: .factory)] {
            let blocked = FirmwareCapabilityProfile.catalogResponse(probe(record.key), catalog: try verified([record]), context: context)
            XCTAssertFalse(blocked.isVerifiedProtocol)
        }
        XCTAssertFalse(FirmwareCapabilityProfile.catalogResponse(probe(FirmwareCapabilityProfile.ws2CatalogKey), catalog: try verified([entry(2)]), context: context).isVerifiedProtocol)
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
    func testEmbeddedAgentAndAppResolveTheSameTrustAndVersion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = directory.appendingPathComponent("Test.app")
        let resources = app.appendingPathComponent("Contents/Resources/FirmwareFlasher")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let info: [String: Any] = ["CFBundleIdentifier": "labs.aha.ahakeyconfig", "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "0.2.3", "CFBundleExecutable": "AhaKeyConfig"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        try JSONEncoder().encode(keys).write(to: resources.appendingPathComponent("FirmwareCatalogTrust.json"))
        let record = entry(2)
        try envelope([record]).write(to: resources.appendingPathComponent("FirmwareCatalog.json"))
        let bundle = try XCTUnwrap(Bundle(url: app))
        let agentBundle = FirmwareRuntimeCatalog.applicationBundle(main: Bundle(for: Self.self),
            executable: app.appendingPathComponent("Contents/MacOS/ahakeyconfig-agent"))
        XCTAssertEqual(agentBundle.bundleURL, bundle.bundleURL)
        let runtime = FirmwareRuntimeCatalog(bundle: agentBundle, cacheURL: nil)
        let snapshot = await runtime.snapshot()
        XCTAssertEqual(snapshot.context.version, context.version)
        let profile = snapshot.profile(probe(record.key), hasValidStatus: true)
        XCTAssertEqual(profile.catalogKey, record.key)
        XCTAssertTrue(profile.mayQueryOrdinaryKeys)
        XCTAssertFalse(profile.mayQueryStandby)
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
    func testFailureStatesAreDistinctAndCapabilitiesFailClosed() throws {
        let catalog = try verified([entry(minimum: "0.3.0")])
        let key = catalog.value.entries[0].key
        let pairs: [(FirmwareCatalogIdentity, VerifiedFirmwareCatalog?, FirmwareCatalogState)] = [
            (.readFailed, catalog, .keyReadFailed), (.legacy, catalog, .legacy),
            (.key(key), nil, .catalogUnavailable), (.key("other"), catalog, .unknownKey("other")),
            (.key(key), catalog, .desktopTooOld(required: "0.3.0"))]
        for (identity, value, state) in pairs {
            let decision = FirmwareCatalogDecision.evaluate(identity: identity, catalog: value, context: context)
            XCTAssertEqual(decision.state, state); XCTAssertFalse(decision.permitsAdvancedOperations)
            XCTAssertTrue(decision.capabilities.isEmpty)
        }
        let builtin = try XCTUnwrap(VerifiedFirmwareCatalog.builtin)
        XCTAssertTrue(FirmwareCatalogDecision.evaluate(identity: .key(FirmwareCapabilityProfile.ws2CatalogKey), catalog: builtin, context: context).permitsAdvancedOperations)
        XCTAssertTrue(FirmwareCandidateSelection.candidates(catalog: builtin, identity: .readFailed, context: context).isEmpty)
    }
    func testCandidatesDeduplicateBadgesAndDisableTooNewVersion() throws {
        let catalog = try verified([entry(1, recommended: true, recovery: true), entry(2, minimum: "0.3.0"),
            entry(3, channel: .engineering, visibility: .engineering)])
        let candidates = FirmwareCandidateSelection.candidates(catalog: catalog, identity: .key(entry().key), context: context)
        XCTAssertEqual(candidates.count, 2)
        XCTAssertEqual(candidates[0].badges, [.latest]); XCTAssertFalse(candidates[0].canInstall)
        XCTAssertEqual(candidates[1].badges, [.recommended, .stableRecovery, .current]); XCTAssertTrue(candidates[1].canInstall)
        XCTAssertTrue(FirmwareCandidateSelection.candidates(catalog: catalog, identity: .readFailed, context: context).allSatisfy { !$0.canInstall })
        let windows = FirmwareDesktopContext(version: context.version, variant: "different")
        XCTAssertTrue(FirmwareCandidateSelection.candidates(catalog: catalog, identity: .legacy, context: windows).isEmpty)
    }
    func testCatalogUpgradeRequiresCompatibleConnectedHardware() throws {
        let hw1 = entry(recommended: true)
        let hw2Key = "x1-c582-hw2-p1-1.0.1-r001"
        let hw2 = FirmwareReleaseCatalog.Entry(key: hw2Key, displayName: "HW2", hardware: "x1-c582-hw2",
            protocolProfile: "p1", capabilities: [.ordinaryKeys], minimumDesktop: "0.2.0",
            desktopVariants: ["legacy-macos"], visibility: .user, channel: .stable, releaseOrder: 2,
            artifact: .init(filename: "hw2.hex", sha256: String(repeating: "b", count: 64), byteCount: 20,
                bundledPath: "Firmware/hw2.hex"))
        let catalog = try verified([hw1, hw2])
        let sameBoard = FirmwareCandidateSelection.candidates(catalog: catalog, identity: .key(hw1.key), context: context)
        let prepared = try XCTUnwrap(sameBoard.first)
        XCTAssertTrue(prepared.canInstall)

        for (identity, expected) in [(FirmwareCatalogIdentity.key(hw2Key), FirmwareCatalogState.unsupportedHardware),
            (.key("x1-c582-hw1-p1-1.0.1-r099"), .unknownKey("x1-c582-hw1-p1-1.0.1-r099"))] {
            let options = FirmwareCandidateSelection.candidates(catalog: catalog, identity: identity, context: context)
            let candidate = try XCTUnwrap(options.first)
            XCTAssertEqual(candidate.entry.key, hw1.key)
            XCTAssertEqual(candidate.compatibility, expected)
            XCTAssertFalse(candidate.canInstall)
            XCTAssertFalse(FirmwareCandidateSelection.isCurrent(prepared, in: options))
        }

        let hw2Context = FirmwareDesktopContext(version: context.version, hardware: hw2.hardware)
        let hw2Options = FirmwareCandidateSelection.candidates(catalog: catalog, identity: .key(hw2Key), context: hw2Context)
        XCTAssertEqual(hw2Options.map(\.entry.key), [hw2Key])
        XCTAssertTrue(try XCTUnwrap(hw2Options.first).canInstall)
        let selectedContext = context.forConnectedDevice(catalogKey: hw2Key)
        let selectedOptions = FirmwareCandidateSelection.candidates(catalog: catalog, identity: .key(hw2Key), context: selectedContext)
        XCTAssertEqual(selectedOptions.map(\.entry.key), [hw2Key], "HW2 cannot select an HW1 artifact")
        XCTAssertTrue(try XCTUnwrap(selectedOptions.first).canInstall)
        XCTAssertEqual(context.forConnectedDevice(catalogKey: "x1-c582-hw2-p1-1.0.1-r002"), context)
        XCTAssertEqual(selectedContext.version, context.version)
        XCTAssertEqual(selectedContext.variant, context.variant)
        XCTAssertEqual(selectedContext.allowedChannels, context.allowedChannels)
    }
    func testLocalImageNeedsUniqueCompatibleTrustedMatch() throws {
        let hash = String(repeating: "a", count: 64)
        XCTAssertNotNil(FirmwareCandidateSelection.trustedLocalMatch(sha256: hash, catalog: try verified([entry()]), context: context))
        XCTAssertNil(FirmwareCandidateSelection.trustedLocalMatch(sha256: hash, catalog: try verified([entry(), entry(2)]), context: context))
        XCTAssertNil(FirmwareCandidateSelection.trustedLocalMatch(sha256: hash, catalog: try verified([entry(minimum: "1.0.0")]), context: context))
    }
    func testPreparedCandidateIsInvalidatedByCatalogArtifactChange() throws {
        let before = try verified([entry()])
        let old = try XCTUnwrap(FirmwareCandidateSelection.candidates(catalog: before, identity: .legacy, context: context).first)
        XCTAssertTrue(FirmwareCandidateSelection.isCurrent(old, in: [old]))
        let after = try verified([entry(hash: String(repeating: "b", count: 64))])
        let current = FirmwareCandidateSelection.candidates(catalog: after, identity: .legacy, context: context)
        XCTAssertEqual(old.entry.key, current.first?.entry.key)
        XCTAssertFalse(FirmwareCandidateSelection.isCurrent(old, in: current))
        XCTAssertFalse(FirmwareCandidateSelection.isCurrent(old, in: []))
        let unread = FirmwareCandidateSelection.candidates(catalog: before, identity: .readFailed, context: context)
        XCTAssertFalse(FirmwareCandidateSelection.isCurrent(old, in: unread))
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
