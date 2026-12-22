// Adapted from Codex Status Bar (MIT), Copyright 2026 Yijiazhen Qi.
// See THIRD_PARTY_LICENSES/Codex-Status-Bar-MIT.txt.
import Cocoa

/// Native 24 × 22 pt drawing; the status button owns the entire hit area.
enum IdleQuotaIcon {
    static let size = NSSize(width: 24, height: 22)
    static let center = NSPoint(x: 12, y: 11)
    static let radius: CGFloat = 9
    static let lineWidth: CGFloat = 1.65
    static let dotDiameter: CGFloat = 2.15
    static let dotCenters = [NSPoint(x: 8.4, y: 2.25), NSPoint(x: 12, y: 1.9), NSPoint(x: 15.6, y: 2.25)]

    static func ink(dark: Bool) -> NSColor { dark ? .white : .black }
    static func unavailableInk(dark: Bool) -> NSColor {
        let gray: CGFloat = dark ? 0.65 : 0.42
        return NSColor(srgbRed: gray, green: gray, blue: gray, alpha: 1)
    }
    static func colors(_ tone: IdleQuotaTone, dark: Bool) -> [NSColor] {
        func rgb(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                    green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        switch tone {
        case .warning: return [rgb(0xF7D56B), rgb(0xF2A33A)]
        case .critical: return [rgb(0xFF807A), rgb(0xF04D44)]
        case .normal, .unknown: return [ink(dark: dark), ink(dark: dark)]
        }
    }

    static func arc(fraction: Double) -> CGPath {
        let path = CGMutablePath()
        path.addArc(center: center, radius: radius, startAngle: 230 * .pi / 180,
                    endAngle: (230 - 280 * min(1, max(0, fraction))) * .pi / 180, clockwise: true)
        return path
    }

    static func draw(_ value: IdleQuotaValue, in rect: NSRect, dark: Bool) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / size.width, y: rect.height / size.height)
        // No cached percentage, zero-like placeholder, or proportional arc may
        // masquerade as a current reading. Keep only the neutral icon shape.
        let unavailable = value.fraction == nil
        let foreground = unavailable ? unavailableInk(dark: dark) : ink(dark: dark)
        context.setLineCap(.round)
        context.setLineWidth(lineWidth)
        context.setStrokeColor(foreground.withAlphaComponent(unavailable ? 1 : 0.20).cgColor)
        context.addPath(arc(fraction: 1)); context.strokePath()
        if !unavailable, let fraction = value.fraction, fraction > 0 {
            context.saveGState()
            context.addPath(arc(fraction: fraction))
            context.replacePathWithStrokedPath(); context.clip()
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors(value.tone, dark: dark).map(\.cgColor) as CFArray,
                locations: [0, 1])!
            context.drawLinearGradient(gradient, start: CGPoint(x: 3, y: 19),
                                       end: CGPoint(x: 21, y: 3), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            context.restoreGState()
        }
        if !unavailable {
            let text = value.numberText as NSString
            let font = NSFont.monospacedDigitSystemFont(ofSize: value.numberText.count >= 3 ? 8 : 10, weight: .semibold)
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: foreground]
            let textSize = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: center.x - textSize.width / 2, y: center.y - textSize.height / 2 + 0.25),
                      withAttributes: attributes)
        }
        for (index, point) in dotCenters.enumerated() {
            let dot = NSBezierPath(ovalIn: NSRect(x: point.x - dotDiameter / 2, y: point.y - dotDiameter / 2,
                                                 width: dotDiameter, height: dotDiameter))
            switch unavailable ? .unknown : value.dots[index] {
            case .available: foreground.setFill(); dot.fill()
            case .spent: foreground.withAlphaComponent(0.20).setFill(); dot.fill()
            case .unknown:
                // Hollow slots distinguish unavailable data from a known zero.
                foreground.withAlphaComponent(0.55).setStroke(); dot.lineWidth = 0.5; dot.stroke()
            }
        }
    }
}
