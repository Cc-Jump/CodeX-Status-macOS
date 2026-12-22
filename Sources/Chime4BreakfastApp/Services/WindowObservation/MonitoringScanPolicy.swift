import Foundation

/// Defines the monitoring cadence independently from Accessibility traversal.
/// A full response scan is only useful after a known generation edge, so idle
/// monitoring remains event-led with a one-second recovery poll for apps that
/// do not emit descendant AX changes.
enum MonitoringScanPolicy {
    static func shouldScanWindow(isActive: Bool, lastScanAt: Date?, now: Date) -> Bool {
        isActive || lastScanAt == nil || now.timeIntervalSince(lastScanAt!) >= 1
    }

    static func pollInterval(hasActiveFinishEdge: Bool) -> TimeInterval {
        hasActiveFinishEdge ? 0.5 : 1
    }

    static func eventCooldown(hasActiveFinishEdge: Bool) -> TimeInterval {
        hasActiveFinishEdge ? 0.1 : 0.2
    }

    static func shouldExtractMessage(hasActiveFinishEdge: Bool, generating: Bool) -> Bool {
        hasActiveFinishEdge && !generating
    }

    static func shouldScan(
        hasActiveFinishEdge: Bool,
        isEventDriven: Bool,
        lastIdleScanAt: Date?,
        now: Date
    ) -> Bool {
        if hasActiveFinishEdge || isEventDriven || lastIdleScanAt == nil {
            return true
        }

        return now.timeIntervalSince(lastIdleScanAt!) >= pollInterval(hasActiveFinishEdge: false)
    }
}
