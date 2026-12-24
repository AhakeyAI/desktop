import XCTest
@testable import AhaKeyConfig

final class SpeechTranscriptAccumulatorTests: XCTestCase {
    private func span(_ start: Double, _ duration: Double) -> SpeechTranscriptAccumulator.AudioSpan {
        SpeechTranscriptAccumulator.AudioSpan(start: start, duration: duration)!
    }

    func testCapturedPauseTraceKeepsBothUtterancesWithoutDuplicatingPartials() {
        var stream = SpeechTranscriptAccumulator()
        // Actual observation sizes/timing; only the volunteered test text is used.
        for text in ["长", "长按", "长按语音", "长按语音测", "长按语音测试"] {
            _ = stream.apply(text, completion: nil)
        }
        _ = stream.apply("长按语音测试", completion: .init(audio: span(2.640, 2.250)))
        for text in ["前", "前后", "前后内", "前后内容", "前后内容都", "前后内容都保留"] {
            _ = stream.apply(text, completion: nil)
        }
        XCTAssertEqual(stream.apply("前后内容都保留", completion: .init(audio: span(7.680, 2.100))),
                       "长按语音测试 前后内容都保留")
    }

    private func cumulativeWords() -> SpeechTranscriptAccumulator.Completion {
        .init(audio: span(1, 4), segments: [
            .init(audio: span(1, 1), textRange: NSRange(location: 0, length: 5)),
            .init(audio: span(4, 1), textRange: NSRange(location: 7, length: 6))])
    }

    func testCompleteWordCoverageCanResolveEarlierAmbiguity() {
        var stream = SpeechTranscriptAccumulator()
        _ = stream.apply("First. Second.", completion: .init(audio: span(1, 4)))
        _ = stream.apply("Second!", completion: .init(audio: span(4, 1)))
        _ = stream.apply("First. Second!", completion: cumulativeWords())
        XCTAssertEqual(stream.finalization, .ready("First. Second!"))
    }

    func testInvalidUTF16BoundaryRetainsWholeHypothesisForReview() {
        var stream = SpeechTranscriptAccumulator()
        _ = stream.apply("😀", completion: .init(audio: span(1, 1), segments: [
            .init(audio: span(1, 1), textRange: NSRange(location: 0, length: 1))]))
        XCTAssertEqual(stream.finalization, .review(previous: "", latest: "😀"))
    }
}
