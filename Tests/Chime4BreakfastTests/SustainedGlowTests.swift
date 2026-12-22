import XCTest
import AppKit
@testable import Chime4BreakfastApp

final class CompletionGlowPolicyTests: XCTestCase {
    func testUnattendedCompletionKeepsBreathingUntilActivity() {
        var p = CompletionGlowPolicy()
        XCTAssertEqual(p.complete(at: 0, blocked: false), .initial)
        XCTAssertEqual(p.tick(at: 3.1), .none)
        XCTAssertEqual(p.tick(at: 3.2), .sustain)
        XCTAssertEqual(p.tick(at: 600), .none)
        XCTAssertEqual(p.activity(at: 601), .fade)
        XCTAssertEqual(p.tick(at: 601.59), .none)
        XCTAssertEqual(p.tick(at: 601.6), .release)
        XCTAssertEqual(p.phase, .idle)
    }

    func testContinuousInputCannotEraseProtectedFirstRound() {
        var p = CompletionGlowPolicy()
        _ = p.complete(at: 0, blocked: false)
        XCTAssertEqual(p.activity(at: 0.1), .none)
        XCTAssertEqual(p.tick(at: 2.9), .none)
        XCTAssertEqual(p.tick(at: 3.2), .fade)
        XCTAssertEqual(p.tick(at: 3.81), .release)
    }

    func testCompletionsMergeWithoutExtendingProtectionOrRestartingPulse() {
        var p = CompletionGlowPolicy()
        _ = p.complete(at: 0, blocked: false)
        for t in [0.2, 1.0, 2.9] { XCTAssertEqual(p.complete(at: t, blocked: false), .none) }
        XCTAssertEqual(p.tick(at: 3.2), .sustain)
        XCTAssertEqual(p.complete(at: 12, blocked: false), .none)
        XCTAssertEqual(p.phase, .sustained)
        XCTAssertEqual(p.activity(at: 13), .fade)
    }

    func testLockSleepRetainsOnePendingCueAndResumesOnlySoftly() {
        var p = CompletionGlowPolicy()
        _ = p.complete(at: 0, blocked: false)
        XCTAssertEqual(p.suspend(), .release)
        XCTAssertEqual(p.phase, .suspended)
        for t in 1...100 { XCTAssertEqual(p.complete(at: Double(t), blocked: true), .none) }
        XCTAssertEqual(p.resume(isFresh: true), .sustain)
        XCTAssertEqual(p.activity(at: 105), .fade)
        // An acknowledged cue must never reappear after a lock during fade.
        XCTAssertEqual(p.suspend(), .release)
        XCTAssertEqual(p.phase, .idle)
        XCTAssertEqual(p.resume(isFresh: true), .none)
    }

    func testExpiredPendingCueIsDiscardedWithoutReplay() {
        var p = CompletionGlowPolicy()
        XCTAssertEqual(p.complete(at: 0, blocked: true), .none)
        XCTAssertEqual(p.resume(isFresh: false), .release)
        XCTAssertEqual(p.phase, .idle)
    }
}

final class GlowActivityFilterTests: XCTestCase {
    private func sample(_ x: Double = 0, _ y: Double = 0, count: UInt64 = 0, age: Double = 99) -> GlowActivitySample {
        GlowActivitySample(actionCount: count, latestActionAge: age, pointer: CGPoint(x: x, y: y))
    }
    func testSmallMouseJitterDoesNotDismissButMeaningfulMovementDoes() {
        var f = GlowActivityFilter(initial: sample(), at: 0)
        for i in 1...30 {
            XCTAssertFalse(f.observe(sample(Double(i % 3), Double(i % 2)), at: Double(i) / 4))
        }
        XCTAssertTrue(f.observe(sample(13), at: 8))
    }
    func testClickScrollKeyOrModifierCounterChangeDismisses() {
        for count: UInt64 in [1, 5, 100] {
            var f = GlowActivityFilter(initial: sample(count: 0), at: 0)
            XCTAssertTrue(f.observe(sample(count: count), at: 0.25))
        }
    }
    func testHeldKeyRepeatUsesOnlyRecentActivityAge() {
        var f = GlowActivityFilter(initial: sample(count: 5, age: 0.1), at: 0)
        XCTAssertFalse(f.observe(sample(count: 5, age: 0.35), at: 0.25))
        XCTAssertTrue(f.observe(sample(count: 5, age: 0.02), at: 0.5))
    }
}

@MainActor
final class SustainedGlowRenderingTests: XCTestCase {
    func testSustainedPlumesRemainInsideDisplayAtBothEndsOfBreath() throws {
        let size = CGSize(width: 640, height: 360)
        let view = MistBreathView(frame: CGRect(origin: .zero, size: size), color: .blue, intensity: 1, reducedMotion: false, continues: true)
        let root = try XCTUnwrap(view.layer)
        root.bounds = CGRect(origin: .zero, size: size)
        let layers = try XCTUnwrap(root.sublayers)
        for layer in layers {
            let flow = try XCTUnwrap(layer.animation(forKey: "flow") as? CAKeyframeAnimation)
            let endpoint = try XCTUnwrap(flow.values?.last as? NSValue).caTransform3DValue
            XCTAssertTrue(CATransform3DIsIdentity(endpoint), "The first round must land at the visible resting position")
        }
        view.beginSustained()
        // Render the actual layer tree, with halo hidden: opacity alone cannot
        // detect a plume that has drifted completely beyond the display edge.
        layers.forEach { $0.removeAllAnimations() }
        layers[1].opacity = 0
        for (name, opacity) in [("minimum", MistBreath.minimumOpacity), ("maximum", MistBreath.maximumOpacity)] {
            layers[0].opacity = Float(opacity)
            let context = try XCTUnwrap(CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 640 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            root.render(in: context)
            let data = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            for columns in [0..<20, 620..<640] {
                let visible = (0..<360).reduce(0) { total, y in
                    total + columns.filter { data[(y * 640 + $0) * 4 + 3] >= 4 }.count
                }
                XCTAssertGreaterThan(visible, 720, "\(name) must retain visible pixels on each screen edge")
            }
        }
        // Save full native compositions for human review on light/dark desktops.
        for (name, opacity) in [("minimum", MistBreath.minimumOpacity), ("maximum", MistBreath.maximumOpacity)] {
            layers[0].opacity = Float(opacity); layers[1].opacity = Float(opacity * 0.8)
            for (background, white) in [("dark", 0.08), ("light", 0.94)] {
                let context = try XCTUnwrap(CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.setFillColor(CGColor(gray: white, alpha: 1)); context.fill(root.bounds)
                root.render(in: context)
                let image = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
                let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
                attachPNG(png, name: "chime-sustained-\(name)-\(background).png")
            }
        }
        view.stop()
    }

    func testPersistentCycleHasNonzeroFloorAndNoAnimatedBlurOrMotion() throws {
        let view = MistBreathView(frame: CGRect(x: 0, y: 0, width: 640, height: 360), color: .blue, intensity: 1, reducedMotion: false, continues: true)
        let layers = try XCTUnwrap(view.layer?.sublayers)
        for layer in layers {
            let first = try XCTUnwrap(layer.animation(forKey: "breath") as? CAKeyframeAnimation)
            XCTAssertGreaterThan((first.values?.last as? NSNumber)?.doubleValue ?? 0, 0)
        }
        view.beginSustained()
        for layer in layers {
            let pulse = try XCTUnwrap(layer.animation(forKey: "sustained") as? CAKeyframeAnimation)
            XCTAssertEqual(pulse.duration, 6)
            XCTAssertEqual(pulse.repeatCount, .infinity)
            XCTAssertEqual(pulse.preferredFrameRateRange.maximum, 30)
            XCTAssertEqual(pulse.preferredFrameRateRange.preferred, 20)
            XCTAssertTrue((pulse.values as? [NSNumber])?.allSatisfy { $0.doubleValue > 0 } == true)
            XCTAssertNil(layer.filters)
            XCTAssertNil(layer.animation(forKey: "flow"))
        }
        view.stop()
        XCTAssertTrue(layers.allSatisfy { $0.contents == nil && $0.animationKeys() == nil })
    }

    func testControllerMergesAndReleasesAllWindowsAfterRealPolicyFade() {
        var clock = 0.0
        var input = GlowActivitySample(actionCount: 0, latestActionAge: 99, pointer: .zero)
        let c = ScreenGlowController(clock: { clock }, sample: { input }, observesLifecycle: false, automaticTicks: false, presentPanel: { _ in })
        c.flashCompletion(color: .blue, intensity: 1)
        let count = c.overlayWindowCount
        XCTAssertGreaterThan(count, 0)
        for _ in 0..<100 { c.flashCompletion(color: .blue, intensity: 1) }
        XCTAssertEqual(c.overlayWindowCount, count)
        clock = 3.2; c.poll()
        XCTAssertEqual(c.completionPhase, .sustained)
        clock = 15; input.actionCount = 1; c.poll()
        XCTAssertEqual(c.completionPhase, .fading)
        clock = 15.7; c.poll()
        XCTAssertEqual(c.overlayWindowCount, 0)
        XCTAssertEqual(c.completionPhase, .idle)
        XCTAssertFalse(c.isPollingActivity)
    }

    func testFourIndependentCompletionsRearmAfterActivityAndRelease() {
        var clock = 0.0
        var input = GlowActivitySample(actionCount: 0, latestActionAge: 99, pointer: .zero)
        let c = ScreenGlowController(clock: { clock }, sample: { input }, observesLifecycle: false, automaticTicks: false, presentPanel: { _ in })
        for _ in 0..<4 {
            c.flashCompletion(color: .blue, intensity: 1)
            XCTAssertGreaterThan(c.overlayWindowCount, 0)
            XCTAssertEqual(c.completionPhase, .initial)
            clock += 3.3; c.poll()
            XCTAssertEqual(c.completionPhase, .sustained)
            clock += 12; c.poll()
            XCTAssertEqual(c.completionPhase, .sustained)
            input.actionCount += 1; c.poll()
            XCTAssertEqual(c.completionPhase, .fading)
            clock += 0.7; c.poll()
            XCTAssertEqual(c.completionPhase, .idle)
            XCTAssertEqual(c.overlayWindowCount, 0)
            XCTAssertFalse(c.isPollingActivity)
        }
    }

    func testLockAndSleepOverlapDoNotResumeEarlyAndExpiredCueIsReleased() {
        var clock = 0.0
        var wall = Date(timeIntervalSince1970: 0)
        let c = ScreenGlowController(clock: { clock }, wallClock: { wall }, observesLifecycle: false, automaticTicks: false, presentPanel: { _ in })
        c.flashCompletion(color: .blue, intensity: 1)
        c.setSuspension(.locked, active: true)
        c.setSuspension(.sleep, active: true)
        XCTAssertEqual(c.overlayWindowCount, 0)
        XCTAssertFalse(c.isPollingActivity)
        c.setSuspension(.sleep, active: false)
        XCTAssertEqual(c.completionPhase, .suspended)
        // The pending reminder expires while asleep; no sound/bright replay.
        clock = 700; wall = Date(timeIntervalSince1970: 700)
        c.setSuspension(.locked, active: false)
        c.resumePending()
        XCTAssertEqual(c.completionPhase, .idle)
        XCTAssertEqual(c.overlayWindowCount, 0)
    }

    func testFreshResumeHasNoProtectedBrightRoundAndAttentionCannotEraseIt() {
        let c = ScreenGlowController(observesLifecycle: false, automaticTicks: false, presentPanel: { _ in })
        c.flashCompletion(color: .blue, intensity: 1)
        c.setSuspension(.locked, active: true)
        c.setSuspension(.locked, active: false)
        c.resumePending()
        XCTAssertEqual(c.completionPhase, .sustained)
        let count = c.overlayWindowCount
        c.dismissAttention()
        c.showAttention(color: .orange, intensity: 1)
        XCTAssertEqual(c.overlayWindowCount, count)
        XCTAssertEqual(c.completionPhase, .sustained)
        c.dismiss()
        XCTAssertEqual(c.overlayWindowCount, 0)
    }
}
