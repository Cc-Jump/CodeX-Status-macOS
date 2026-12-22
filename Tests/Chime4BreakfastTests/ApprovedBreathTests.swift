import XCTest
import AppKit
import AVFoundation
@testable import Chime4BreakfastApp

@MainActor
final class ApprovedBreathTests: XCTestCase {
    func testApprovedAudioIsBundledAtPreviewGainAndDuration() throws {
        let option = try XCTUnwrap(SoundOption.option(for: "breath-air"))
        let url = try XCTUnwrap(Bundle.main.url(forResource: "chime-breath-air-cue", withExtension: "wav"))
        XCTAssertEqual(option.filename, url.lastPathComponent)
        let player = try AVAudioPlayer(contentsOf: url)
        XCTAssertEqual(player.duration, 3.2, accuracy: 0.001)
    }
    func testLayersHaveFiniteAnimationAndReleaseAfterDuration() async throws {
        let view = MistBreathView(frame: CGRect(x: 0, y: 0, width: 640, height: 360), color: .white, intensity: 1, reducedMotion: false)
        let layers = try XCTUnwrap(view.layer?.sublayers)
        XCTAssertEqual(layers.count, 2)
        for layer in layers {
            XCTAssertEqual(layer.animation(forKey: "breath")?.duration, 3.2)
            XCTAssertNotNil(layer.animation(forKey: "diffuse"))
            XCTAssertEqual(layer.borderWidth, 0)
        }
        view.stop()
        XCTAssertTrue(view.layer?.sublayers?.isEmpty != false)
        XCTAssertTrue(layers.allSatisfy { $0.contents == nil && $0.animationKeys() == nil && $0.filters == nil })
        var panels = [NSPanel]()
        let controller = ScreenGlowController(observesLifecycle: false, presentPanel: { panels.append($0) })
        defer { controller.dismiss() }
        controller.preview(color: .blue, intensity: 0.8)
        XCTAssertGreaterThan(controller.overlayWindowCount, 0)
        XCTAssertEqual(controller.overlayWindowCount, panels.count)
        XCTAssertTrue(panels.allSatisfy { !$0.isVisible && $0.contentView != nil })
        // Yield the actor to the actual cleanup task, with a bounded failure
        // deadline. Check the panels themselves, not just a counter.
        let deadline = ContinuousClock.now + .seconds(MistBreath.duration + 1)
        while controller.overlayWindowCount > 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(controller.overlayWindowCount, 0)
        XCTAssertTrue(panels.allSatisfy { $0.contentView == nil && !$0.isVisible })
        XCTAssertFalse(controller.isPollingActivity)
    }
    func testStalePreviewDeadlineDoesNotDismissAnUnattendedCompletion() async throws {
        let controller = ScreenGlowController(observesLifecycle: false, automaticTicks: false, presentPanel: { _ in })
        defer { controller.dismiss() }
        controller.preview(color: .orange, intensity: 1)
        controller.flashCompletion(color: .blue, intensity: 1)
        let count = controller.overlayWindowCount
        XCTAssertGreaterThan(count, 0)
        try await Task.sleep(for: .seconds(MistBreath.duration + 0.25))
        XCTAssertEqual(controller.overlayWindowCount, count)
        XCTAssertTrue(controller.isPollingActivity)
        controller.dismiss()
        XCTAssertEqual(controller.overlayWindowCount, 0)
        XCTAssertFalse(controller.isPollingActivity)
    }

    func testPositiveTerminalLabelsExcludeProgressReasoningAndProse() {
        for text in ["评价回复", "Rate response"] {
            XCTAssertTrue(CompletionEvidence.isTerminalLabel(text, app: .codex), text)
        }
        for text in ["正在思考", "已思考 5秒", "Thought for 5s", "用时 5秒", "用时 3分 12秒", "Worked for 1m 2s", "已工作 2秒", "复制", "复制消息", "Copy", "I am still checking the next step.", "本任务用时5秒但还未完成"] {
            XCTAssertFalse(CompletionEvidence.isTerminalLabel(text, app: .codex), text)
        }
    }
}
