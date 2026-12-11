import SwiftUI
import XCTest
@testable import VibeBar

final class VibeBarViewStateTests: XCTestCase {
    func testCompactLeadingStatusPrioritizesVoiceOverAgentArtwork() {
        XCTAssertEqual(
            VibeBarCompactLeadingStatus(voiceRecording: true, agentIsWorking: true),
            .voiceInput
        )
    }

    func testCompactLeadingStatusShowsAgentArtworkWhileWorking() {
        XCTAssertEqual(
            VibeBarCompactLeadingStatus(voiceRecording: false, agentIsWorking: true),
            .agentArtwork
        )
    }

    func testCompactLeadingStatusShowsAgentArtworkAfterCompletion() {
        XCTAssertEqual(
            VibeBarCompactLeadingStatus(voiceRecording: false, agentIsWorking: false, agentIsCompleted: true),
            .agentArtwork
        )
    }

    func testCompactLeadingStatusFallsBackToBattery() {
        XCTAssertEqual(
            VibeBarCompactLeadingStatus(voiceRecording: false, agentIsWorking: false),
            .battery
        )
    }

    @MainActor
    func testCompletedTaskKeepsConfiguredStoppedEffect() {
        let state = VibeBarState()
        state.agentIsWorking = false
        state.agentIsCompleted = true
        state.hookSingleStateValue = 0
        state.hookLightMode = 6

        let colors = VibeBarHookLightPalette.colors(state: state, at: 1)
        XCTAssertEqual(colors.count, 8)
        XCTAssertNotEqual(colors, Array(repeating: .white.opacity(0.12), count: 8))
        XCTAssertFalse(VibeBarHookLightPalette.isAnimated(state: state, reduceMotion: false))
    }

    @MainActor
    func testExtendedHookEffectsRenderInsteadOfFallingBackToOff() {
        let state = VibeBarState()
        state.hookSingleStateValue = 3
        state.hookLightMode = 0
        let off = VibeBarHookLightPalette.colors(state: state, at: 0)
        for mode in 1...16 {
            state.hookLightMode = mode
            let colors = VibeBarHookLightPalette.colors(state: state, at: 1)
            XCTAssertEqual(colors.count, 8)
            XCTAssertNotEqual(colors, off, "Effect \(mode) should render")
            XCTAssertEqual(
                VibeBarHookLightPalette.isAnimated(state: state, reduceMotion: false),
                mode != 6
            )
        }
    }

    @MainActor
    func testMissingEffectUsesAnimatedBlueFallback() {
        let state = VibeBarState()
        state.hookSingleStateValue = 3
        state.hookLightMode = nil
        XCTAssertEqual(VibeBarHookLightPalette.colors(state: state, at: 1).count, 8)
        XCTAssertTrue(VibeBarHookLightPalette.isAnimated(state: state, reduceMotion: false))
    }
}
