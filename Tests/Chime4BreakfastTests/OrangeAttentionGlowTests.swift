import AppKit
import SwiftUI
import XCTest
@testable import Chime4BreakfastApp

@MainActor
final class OrangeAttentionGlowTests: XCTestCase {
    func testOrangeArtworkIsActuallyOrangeAndCompletionArtworkStaysBlue() throws {
        for halo in [false, true] {
            for (hex, orange) in [(GlowPreviewColor.sunsetOrange.tintHex, true), (GlowPreviewColor.starSeaBlue.tintHex, false)] {
                let image = try XCTUnwrap(MistBreath.artwork(size: CGSize(width: 640, height: 360), halo: halo,
                                                           tint: NSColor(try XCTUnwrap(Color(hex: hex)))))
                let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height,
                    bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
                var red = 0, green = 0, blue = 0
                for pixel in 0..<(image.width * image.height) where bytes[pixel * 4 + 3] >= 8 {
                    red += Int(bytes[pixel * 4]); green += Int(bytes[pixel * 4 + 1]); blue += Int(bytes[pixel * 4 + 2])
                }
                if orange {
                    XCTAssertGreaterThan(red, green)
                    XCTAssertGreaterThan(green, blue)
                    XCTAssertGreaterThan(red, blue * 2, "Attention must visibly be orange, not blue with a tiny warm tint")
                } else {
                    XCTAssertGreaterThan(blue, red * 2, "The approved completion palette must stay blue")
                }
                let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                attachPNG(png, name: "codex-status-\(orange ? "orange" : "blue")-\(halo ? "halo" : "core").png")
            }
        }
    }

    func testOrangeOverlaySurvivesBluePhaseChangeAndRestoresOnlyOriginalLayers() throws {
        let view = MistBreathView(frame: CGRect(x: 0, y: 0, width: 640, height: 360),
                                  color: .blue, intensity: 0.6, reducedMotion: false, continues: true)
        defer { view.stop() }
        let originalLayers = try XCTUnwrap(view.layer?.sublayers)
        for _ in 0..<4 { view.showAttention(color: .orange) }
        view.beginSustained()
        XCTAssertEqual(view.subviews.count, 1, "Repeated attention must replace rather than stack overlays")
        XCTAssertTrue(originalLayers.allSatisfy { $0.isHidden })
        let overlay = try XCTUnwrap(view.subviews.first as? MistBreathView)
        XCTAssertEqual(overlay.layer?.opacity, 1, "Only the parent applies the user's intensity")
        let orangeLayers = try XCTUnwrap(overlay.layer?.sublayers)
        XCTAssertTrue(orangeLayers.allSatisfy { $0.contents != nil && $0.animation(forKey: "attentionPulse") != nil })
        view.clearAttention()
        XCTAssertTrue(view.subviews.isEmpty)
        XCTAssertFalse(view.isShowingAttention)
        XCTAssertTrue(originalLayers.allSatisfy { !$0.isHidden && $0.animation(forKey: "sustained") != nil })
        XCTAssertTrue(orangeLayers.allSatisfy { $0.contents == nil && $0.animationKeys() == nil })
    }

    func testAttentionIsEightShortStationaryPulsesAndBlueKeepsItsBreath() throws {
        let orange = MistBreathView(frame: CGRect(x: 0, y: 0, width: 640, height: 360), color: .orange,
                                    intensity: 1, reducedMotion: false, style: .attentionPulse)
        let blue = MistBreathView(frame: orange.frame, color: .blue, intensity: 1, reducedMotion: false)
        defer { orange.stop(); blue.stop() }
        for layer in try XCTUnwrap(orange.layer?.sublayers) {
            let pulse = try XCTUnwrap(layer.animation(forKey: "attentionPulse") as? CAKeyframeAnimation)
            XCTAssertEqual(pulse.duration, 0.4, accuracy: 0.001)
            XCTAssertEqual(pulse.repeatCount, 8)
            XCTAssertEqual(pulse.duration * Double(pulse.repeatCount), 3.2, accuracy: 0.001)
            let levels = try XCTUnwrap(pulse.values as? [NSNumber])
            XCTAssertGreaterThan(levels[1].doubleValue, levels[0].doubleValue * 5)
            XCTAssertEqual(levels[1], levels[2], "A crisp held peak replaces the slow breath envelope")
            XCTAssertNil(layer.animation(forKey: "breath"))
            XCTAssertNil(layer.animation(forKey: "flow"))
            XCTAssertNil(layer.animation(forKey: "diffuse"))
            XCTAssertNil(layer.filters)
        }
        for layer in try XCTUnwrap(blue.layer?.sublayers) {
            XCTAssertEqual(layer.animation(forKey: "breath")?.duration, 3.2)
            XCTAssertNotNil(layer.animation(forKey: "flow"))
            XCTAssertNil(layer.animation(forKey: "attentionPulse"))
        }
    }

    func testReducedMotionAttentionIsStaticAndStillReleasesItsArtwork() throws {
        let orange = MistBreathView(frame: CGRect(x: 0, y: 0, width: 640, height: 360), color: .orange,
                                    intensity: 1, reducedMotion: true, style: .attentionPulse)
        let layers = try XCTUnwrap(orange.layer?.sublayers)
        XCTAssertTrue(layers.allSatisfy { $0.opacity > 0 && $0.animationKeys() == nil })
        orange.stop()
        XCTAssertTrue(layers.allSatisfy { $0.contents == nil && $0.animationKeys() == nil })
    }

    func testAttentionUsesExistingPanelsAndRestoresUnattendedBlue() {
        var now = 0.0
        let controller = ScreenGlowController(clock: { now },
            sample: { GlowActivitySample(actionCount: 0, latestActionAge: TimeInterval.greatestFiniteMagnitude, pointer: .zero) },
            observesLifecycle: false, automaticTicks: false, presentPanel: { _ in })
        defer { controller.dismiss() }
        controller.flashCompletion(color: .blue, intensity: 1)
        let panels = controller.overlayWindowCount
        controller.showAttention(color: .orange, intensity: 1)
        XCTAssertEqual(controller.attentionOverlayCount, panels)
        XCTAssertGreaterThan(controller.attentionOverlayCount, 0)
        // Crossing the protected-first-round boundary must not erase orange.
        now = 3.2; controller.poll()
        XCTAssertEqual(controller.completionPhase, .sustained)
        XCTAssertEqual(controller.attentionOverlayCount, panels)
        for _ in 0..<4 { controller.showAttention(color: .orange, intensity: 1) }
        controller.flashCompletion(color: .blue, intensity: 1)
        XCTAssertEqual(controller.overlayWindowCount, panels)
        XCTAssertEqual(controller.attentionOverlayCount, panels)
        controller.dismissAttention()
        XCTAssertEqual(controller.attentionOverlayCount, 0)
        XCTAssertEqual(controller.completionPhase, .sustained)
        now = 600; controller.poll()
        XCTAssertEqual(controller.completionPhase, .sustained)
        XCTAssertEqual(controller.overlayWindowCount, panels)
    }

    func testOrangeExpiresWithoutExpiringOrRestartingBlueAndReleasesOnLock() async throws {
        var now = 0.0
        let controller = ScreenGlowController(clock: { now },
            sample: { GlowActivitySample(actionCount: 0, latestActionAge: TimeInterval.greatestFiniteMagnitude, pointer: .zero) },
            observesLifecycle: false, automaticTicks: false, presentPanel: { _ in })
        defer { controller.dismiss() }
        controller.flashCompletion(color: .blue, intensity: 1)
        now = 3.2; controller.poll()
        controller.showAttention(color: .orange, intensity: 1)
        XCTAssertGreaterThan(controller.attentionOverlayCount, 0)
        try await Task.sleep(for: .seconds(MistBreath.duration + 0.3))
        XCTAssertEqual(controller.attentionOverlayCount, 0)
        XCTAssertEqual(controller.completionPhase, .sustained)
        XCTAssertGreaterThan(controller.overlayWindowCount, 0)
        controller.showAttention(color: .orange, intensity: 1)
        controller.setSuspension(.locked, active: true)
        XCTAssertEqual(controller.overlayWindowCount, 0)
        XCTAssertEqual(controller.attentionOverlayCount, 0)
        XCTAssertEqual(controller.completionPhase, .suspended)
    }
}
