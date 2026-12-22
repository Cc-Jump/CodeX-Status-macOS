import AppKit
import CoreGraphics

struct GlowActivitySample {
    var actionCount: UInt64
    var latestActionAge: TimeInterval
    var pointer: CGPoint
}

/// Counts/elapsed time only: never installs a key tap or reads a key code,
/// character, clipboard, input field or application content.
@MainActor
enum GlowActivityProbe {
    static func read() -> GlowActivitySample {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown,
                                   .otherMouseDown, .scrollWheel, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        var count: UInt64 = 0
        var age = TimeInterval.greatestFiniteMagnitude
        for type in types {
            count &+= UInt64(CGEventSource.counterForEventType(.combinedSessionState, eventType: type))
            age = min(age, CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type))
        }
        return GlowActivitySample(actionCount: count, latestActionAge: age, pointer: NSEvent.mouseLocation)
    }
}

struct GlowActivityFilter {
    private let anchor: CGPoint
    private var previousCount: UInt64
    private var previousTime: TimeInterval
    init(initial: GlowActivitySample, at now: TimeInterval) {
        anchor = initial.pointer; previousCount = initial.actionCount; previousTime = now
    }
    mutating func observe(_ sample: GlowActivitySample, at now: TimeInterval) -> Bool {
        let interval = max(0, now - previousTime)
        defer { previousCount = sample.actionCount; previousTime = now }
        // Quartz does not count key autorepeat. Its recent-event age still
        // identifies held-key activity without revealing which key is held.
        let action = sample.actionCount != previousCount || sample.latestActionAge + 0.015 < interval
        // Anchor displacement, not summed path length: jitter cannot accumulate
        // forever into a false dismissal. Slow intentional movement still counts.
        let distance = hypot(sample.pointer.x - anchor.x, sample.pointer.y - anchor.y)
        return action || distance >= 12
    }
}
