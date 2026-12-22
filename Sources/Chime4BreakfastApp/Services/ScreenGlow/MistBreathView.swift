import AppKit
import CoreImage
import QuartzCore

enum AttentionPulse {
    static let period: TimeInterval = 0.4
    static let count: Float = 8
    static let duration: TimeInterval = period * Double(count)
    static let times: [NSNumber] = [0, 0.10, 0.25, 0.50, 1]
    static let opacity: [NSNumber] = [0.08, 0.90, 0.90, 0.08, 0.08]
}

enum MistBreath {
    static let duration: TimeInterval = 3.2
    static let sustainedPeriod: TimeInterval = 6
    static let fadeDuration: TimeInterval = 0.6
    static let minimumOpacity: Double = 0.20
    static let maximumOpacity: Double = 0.40
    static let times: [NSNumber] = [0, 0.16, 0.32, 0.48, 0.75, 1]
    static let opacity: [NSNumber] = [0, 0.22, 0.82, 0.64, 0.17, 0]
    static let blur: [NSNumber] = [16, 12, 9, 14, 24, 34]
    static let scale: [CGFloat] = [1.04, 1.02, 1, 1.04, 1.12, 1.21]
    static let drift: [CGFloat] = [0.03, 0.015, 0, -0.01, -0.03, -0.05]

    static func isWarmTint(_ tint: NSColor) -> Bool {
        guard let rgb = tint.usingColorSpace(.sRGB) else { return false }
        return rgb.redComponent > rgb.blueComponent + 0.15 && rgb.redComponent > rgb.greenComponent
    }

    /// Small transparent artwork; soft ellipses never draw a closed border.
    static func artwork(size: CGSize, halo: Bool, tint: NSColor) -> CGImage? {
        let ratio = min(1, 960 / max(size.width, size.height))
        let width = max(1, Int(size.width * ratio)), height = max(1, Int(size.height * ratio))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: CGFloat(width), y: CGFloat(height))
        let ellipses: [(CGFloat, CGFloat, CGFloat, CGFloat, NSColor, CGFloat)] = halo ? [
            (0.25, 0.12, 0.32, 0.09, .init(srgbRed: 0.02, green: 0.32, blue: 1, alpha: 1), 0.60),
            (0.74, 0.88, 0.37, 0.10, .init(srgbRed: 0.02, green: 0.72, blue: 1, alpha: 1), 0.64),
            (0.01, 0.38, 0.20, 0.60, .init(srgbRed: 0.06, green: 0.18, blue: 0.95, alpha: 1), 0.42),
            (0.99, 0.62, 0.20, 0.60, .init(srgbRed: 0.32, green: 0.12, blue: 0.96, alpha: 1), 0.36)
        ] : [
            (0.03, 0.28, 0.08, 0.39, .init(srgbRed: 0.02, green: 0.36, blue: 1, alpha: 1), 0.92),
            (0.97, 0.72, 0.09, 0.35, .init(srgbRed: 0.02, green: 0.68, blue: 1, alpha: 1), 0.86)
        ]
        let warm = isWarmTint(tint)
        for (x, y, rx, ry, blue, alpha) in ellipses {
            // PS5-inspired reflected energy: a small cool highlight, saturated
            // electric/cyan light, and deeper cobalt/violet falloff. Keep the
            // same two textures and open plume geometry, without a frame.
            let color: NSColor
            if warm {
                // Carry the same open geometry and highlights into a warm
                // amber/copper palette. A 4% tint over cobalt stays visibly blue.
                let reflected = NSColor(srgbRed: 0.98, green: 0.30 + 0.30 * blue.greenComponent,
                                        blue: 0.08 + 0.06 * blue.blueComponent, alpha: 1)
                color = reflected.blended(withFraction: 0.15, of: tint) ?? reflected
            } else {
                // Preserve the approved PS5-inspired completion artwork exactly.
                color = blue.blended(withFraction: 0.04, of: tint) ?? blue
            }
            let highlight = color.blended(withFraction: halo ? 0.04 : 0.18, of: .white) ?? color
            let colors = [highlight.withAlphaComponent(alpha).cgColor,
                          color.withAlphaComponent(alpha * 0.60).cgColor,
                          color.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.38, 1]) else { continue }
            context.saveGState()
            context.translateBy(x: x, y: 1-y)
            context.scaleBy(x: rx, y: ry)
            context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
            context.restoreGState()
        }
        return context.makeImage()
    }
}

/// One reusable layer tree per display. Sustained mode animates opacity only;
/// it never regenerates artwork or animates a blur/filter every frame.
@MainActor
final class MistBreathView: NSView {
    enum AnimationStyle { case breath, attentionPulse }
    private let reducedMotion: Bool
    private var mistLayers: [CALayer] = []
    private var attentionOverlay: MistBreathView?
    var isShowingAttention: Bool { attentionOverlay != nil }

    init(frame: CGRect, color: NSColor, intensity: Double, reducedMotion: Bool, continues: Bool = false, style: AnimationStyle = .breath) {
        self.reducedMotion = reducedMotion
        super.init(frame: frame)
        wantsLayer = true
        guard let root = layer else { return }
        root.masksToBounds = true
        setIntensity(intensity)
        for halo in [false, true] {
            let mist = CALayer()
            mist.bounds = CGRect(origin: .zero, size: CGSize(width: frame.width * 1.1, height: frame.height * (halo ? 1.3 : 1.24)))
            mist.position = CGPoint(x: frame.width / 2, y: frame.height / 2)
            mist.contents = MistBreath.artwork(size: mist.bounds.size, halo: halo, tint: color)
            mist.opacity = 0
            let blur = CIFilter(name: "CIGaussianBlur")
            blur?.name = "mistBlur"
            blur?.setValue(16, forKey: kCIInputRadiusKey)
            mist.filters = blur.map { [$0] }
            root.addSublayer(mist)
            mistLayers.append(mist)
            if style == .attentionPulse {
                // A stationary soft plume with a crisp short attack, not the
                // completion's slow spreading/blur envelope.
                mist.filters = nil
                let factor = halo ? 0.8 : 1.0
                if reducedMotion {
                    mist.opacity = Float(0.45 * factor)
                } else {
                    let pulse = CAKeyframeAnimation(keyPath: "opacity")
                    pulse.values = AttentionPulse.opacity.map { NSNumber(value: $0.doubleValue * factor) }
                    pulse.keyTimes = AttentionPulse.times
                    pulse.duration = AttentionPulse.period
                    pulse.repeatCount = AttentionPulse.count
                    pulse.timingFunctions = [.init(name: .linear), .init(name: .linear),
                                             .init(name: .easeOut), .init(name: .linear)]
                    mist.add(pulse, forKey: "attentionPulse")
                }
                continue
            }
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            var firstOpacity = MistBreath.opacity
            if continues {
                firstOpacity[4] = NSNumber(value: max(firstOpacity[4].doubleValue, MistBreath.minimumOpacity))
            }
            opacity.values = firstOpacity.map { NSNumber(value: $0.doubleValue * (halo ? 0.8 : 1) * (reducedMotion ? 0.5 : 1)) }
            if continues {
                let floor = MistBreath.minimumOpacity * (halo ? 0.8 : 1) * (reducedMotion ? 0.5 : 1)
                opacity.values?[5] = NSNumber(value: floor)
                // Hold the same nonzero value between first and sustained rounds.
                mist.opacity = Float(floor)
            }
            add(opacity, to: mist, key: "breath")
            if !reducedMotion {
                let spread = CAKeyframeAnimation(keyPath: "filters.mistBlur.inputRadius")
                // A finite preview disperses offscreen. A completion instead
                // settles back into the visible resting geometry before its
                // opacity-only cycle; never freeze the dispersal endpoint.
                spread.values = continues ? [16, 12, 9, 14, 12, 0] : MistBreath.blur
                add(spread, to: mist, key: "diffuse")
                let drift = CAKeyframeAnimation(keyPath: "transform")
                let scales: [CGFloat] = continues ? [1.04, 1.02, 1, 1.04, 1.01, 1] : MistBreath.scale
                let offsets: [CGFloat] = continues ? [0.03, 0.015, 0, -0.01, -0.005, 0] : MistBreath.drift
                drift.values = zip(scales, offsets).map { scale, offset in
                    var t = CATransform3DMakeScale(scale, scale, 1)
                    t = CATransform3DTranslate(t, halo ? offset * frame.width : 0, halo ? 0 : -offset * frame.height, 0)
                    return NSValue(caTransform3D: t)
                }
                add(drift, to: mist, key: "flow")
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    func beginSustained() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (index, mist) in mistLayers.enumerated() {
            mist.removeAllAnimations()
            mist.filters = nil
            // Also normalize direct soft resumes, independent of the first
            // round or a previous presentation transform.
            mist.transform = CATransform3DIdentity
            let factor = (index == 1 ? 0.8 : 1.0) * (reducedMotion ? 0.5 : 1.0)
            mist.opacity = Float(MistBreath.minimumOpacity * factor)
            guard !reducedMotion else { continue }
            let pulse = CAKeyframeAnimation(keyPath: "opacity")
            pulse.values = [MistBreath.minimumOpacity, MistBreath.maximumOpacity, MistBreath.minimumOpacity].map { NSNumber(value: $0 * factor) }
            pulse.keyTimes = [0, 0.5, 1]
            pulse.duration = MistBreath.sustainedPeriod
            pulse.repeatCount = .infinity
            // A six-second opacity cycle needs no high-refresh animation.
            // Core Animation may align this hint with other system content.
            pulse.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
            pulse.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            mist.add(pulse, forKey: "sustained")
        }
        CATransaction.commit()
    }

    /// Reuse this panel for a finite train of short attention pulses. The original layers
    /// keep their animation phase underneath and reappear without a new round.
    func showAttention(color: NSColor) {
        clearAttention()
        let overlay = MistBreathView(frame: bounds, color: color, intensity: 1,
                                     reducedMotion: reducedMotion, style: .attentionPulse)
        // Intensity already belongs to the parent; do not multiply it twice.
        mistLayers.forEach { $0.isHidden = true }
        addSubview(overlay)
        attentionOverlay = overlay
    }

    func clearAttention() {
        attentionOverlay?.stop()
        attentionOverlay?.removeFromSuperview()
        attentionOverlay = nil
        mistLayers.forEach { $0.isHidden = false }
    }

    func fadeOut() {
        guard let root = layer else { return }
        let current = root.presentation()?.opacity ?? root.opacity
        CATransaction.begin(); CATransaction.setDisableActions(true)
        root.opacity = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = current; fade.toValue = 0
        fade.duration = MistBreath.fadeDuration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        root.add(fade, forKey: "dismiss")
        CATransaction.commit()
    }

    func setIntensity(_ intensity: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.opacity = Float(GlowConfiguration(intensity: intensity).intensity)
        CATransaction.commit()
    }

    func stop() {
        clearAttention()
        layer?.removeAllAnimations()
        for mist in mistLayers {
            mist.removeAllAnimations()
            mist.contents = nil
            mist.filters = nil
            mist.removeFromSuperlayer()
        }
        mistLayers.removeAll()
    }

    private func add(_ animation: CAKeyframeAnimation, to mist: CALayer, key: String) {
        animation.keyTimes = MistBreath.times
        animation.duration = MistBreath.duration
        animation.timingFunctions = (0..<5).map { _ in CAMediaTimingFunction(controlPoints: 0.35, 0, 0.2, 1) }
        animation.isRemovedOnCompletion = true
        mist.add(animation, forKey: key)
    }
}
