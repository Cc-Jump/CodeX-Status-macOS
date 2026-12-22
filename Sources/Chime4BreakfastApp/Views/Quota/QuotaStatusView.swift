import AppKit

/// AppKit draws the tiny status image without adding a SwiftUI hosting tree.
@MainActor
final class QuotaStatusView: NSView {
    var value = IdleQuotaValue(remaining: nil, resetCredits: nil) {
        didSet { if value != oldValue { needsDisplay = true } }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let rect = NSRect(x: bounds.midX - 12, y: bounds.midY - 11, width: 24, height: 22)
        IdleQuotaIcon.draw(value, in: rect, dark: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }
}
