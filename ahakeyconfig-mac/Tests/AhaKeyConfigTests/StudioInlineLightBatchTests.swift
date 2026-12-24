import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

@MainActor
final class StudioInlineLightBatchTests: XCTestCase {
    private typealias Target = StudioLightDrafts.Target
    private typealias Fact = StudioLightDrafts.Fact
    private let first = Target.effect(mode: 2, state: 0)
    private let second = Target.effect(mode: 2, state: 1)
    private func fact(_ value: UInt8) -> Fact { .init(deviceID: "A", value: value) }
    private func plan(uncertain: Bool = false) -> StudioLightWritePlan {
        .init(mode: 2, items: [
            .init(target: first, baseline: fact(10), desired: 5, requiresPersistence: uncertain),
            .init(target: second, baseline: fact(9), desired: 3, requiresPersistence: false)])
    }
    private func host(generation: @escaping () -> UInt64 = { 1 }, release: @escaping () -> Void = {}) -> StudioInspectorSession {
        .init(access: .init(begin: { 1 }, isCurrent: { $0 == 1 }, isReady: { true }, generation: generation,
                            deviceID: { "A" }, release: { _ in release() }, pause: {}))
    }
    private func reading(_ plan: StudioLightWritePlan) -> StudioInlineLightBatch.Reading {
        .init(values: Dictionary(uniqueKeysWithValues: plan.items.map { ($0.target, $0.baseline) }), brightness: fact(35))
    }
    func testPlanScopesCurrentModeAndOrdersGlobalBrightnessLast() throws {
        var values = StudioLightDrafts()
        for target in [first, second, .effect(mode: 1, state: 0), .brightness] {
            values.observe(target, fact: fact(target == .brightness ? 35 : 10))
            values.edit(target, value: target == .brightness ? 40 : 5)
        }
        let result = try StudioLightWritePlan.make(mode: 2, values: values)
        XCTAssertEqual(result.items.map(\.target), [first, second, .brightness])
        for item in result.items { values.confirm(item.target, fact: fact(item.desired)) }
        XCTAssertEqual(values.dirtyTargets, [.effect(mode: 1, state: 0)])
    }
    func testConflictPreventsEveryWriteAndConfirmationRechecks() async throws {
        var plan = plan()
        for actual: UInt8 in [7, 8] {
            let result = try await StudioInlineLightBatch.run(plan: plan, session: host(), read: { _, _ in
                var read = self.reading(plan); read.values[self.second] = self.fact(actual); return read
            }, save: { _, _, _ in XCTFail("Conflict must precede all writes") }, verify: { _, _ in XCTFail(); return self.fact(0) }, writeStarted: { _ in XCTFail() })
            guard case .conflict(let conflict) = result else { return XCTFail("Expected conflict") }
            XCTAssertEqual(conflict.changed, [second]); XCTAssertEqual(conflict.plan.items[1].baseline.value, actual)
            plan = conflict.plan
        }
    }
    func testFinalVerificationMismatchOrGenerationChangeRejectsSuccess() async {
        for changeGeneration in [false, true] {
            var generation: UInt64 = 1, releases = 0
            let plan = plan()
            do {
                _ = try await StudioInlineLightBatch.run(plan: plan, session: host(generation: { generation }, release: { releases += 1 }), read: { _, _ in self.reading(plan) }, save: { _, _, _ in }, verify: { item, _ in
                    if changeGeneration { generation = 2 }
                    return self.fact(changeGeneration ? item.desired : 0)
                }, writeStarted: { _ in })
                XCTFail("Cannot report completion")
            } catch { }
            XCTAssertEqual(releases, 1)
        }
    }
}
