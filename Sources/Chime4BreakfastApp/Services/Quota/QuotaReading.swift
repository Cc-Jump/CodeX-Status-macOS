// Based on the quota-only models in Codex Status Bar (MIT).
// Copyright 2026 Yijiazhen Qi. See THIRD_PARTY_LICENSES/Codex-Status-Bar-MIT.txt.
import CoreFoundation
import Foundation

enum IdleQuotaTone: Equatable { case normal, warning, critical, unknown }
enum IdleQuotaDot: Equatable { case available, spent, unknown }

struct IdleQuotaThresholds: Equatable {
    let warning: Int = 20
    let critical: Int = 10
}

struct IdleQuotaValue: Equatable {
    let remaining: Double?
    let resetCredits: Int?
    let thresholds = IdleQuotaThresholds()
    var fraction: Double? { remaining.map { $0 / 100 } }
    var numberText: String {
        guard let remaining else { return "—" }
        return remaining > 0 && remaining < 1 ? "<1" : String(Int(remaining.rounded(.down)))
    }
    var tone: IdleQuotaTone {
        guard let remaining else { return .unknown }
        if remaining < Double(thresholds.critical) { return .critical }
        if remaining < Double(thresholds.warning) { return .warning }
        return .normal
    }
    var dots: [IdleQuotaDot] {
        (0..<3).map { index in resetCredits.map { index < $0 ? .available : .spent } ?? .unknown }
    }
}

/// Retains only quota values, the next reset and freshness boundaries, not the raw
/// account reply, profile, purchased credits, or any conversation information.
struct QuotaReading: Equatable, Sendable {
    let remaining: Double?
    let resetCredits: Int?
    let nextResetAt: Date?
    let fetchedAt: Date
    let validUntil: Date

    func isCurrent(at now: Date) -> Bool {
        now >= fetchedAt.addingTimeInterval(-5) && now < validUntil
    }

    func nextReset(at now: Date) -> Date? {
        guard isCurrent(at: now), let nextResetAt, nextResetAt > now else { return nil }
        return nextResetAt
    }

    func icon(at now: Date) -> IdleQuotaValue {
        let current = isCurrent(at: now)
        return IdleQuotaValue(remaining: current ? remaining : nil, resetCredits: current ? resetCredits : nil)
    }

    static func parse(_ data: Data, now: Date = Date()) throws -> QuotaReading {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CodexQuotaError.protocolError }
        let reply = (root["result"] as? [String: Any]) ?? root
        guard reply.keys.contains("rateLimits") || reply.keys.contains("rateLimitsByLimitId") else { throw CodexQuotaError.protocolError }
        let byID = reply["rateLimitsByLimitId"] as? [String: Any]
        let main = (byID?["codex"] as? [String: Any]) ?? (reply["rateLimits"] as? [String: Any])
        var remaining: [Double] = []
        var upcomingResets: [Date] = []
        var validUntil = now.addingTimeInterval(180)
        for slot in ["primary", "secondary"] {
            guard let window = main?[slot] as? [String: Any] else { continue }
            if let used = number(window["usedPercent"]) { remaining.append(min(100, max(0, 100 - used))) }
            // An elapsed reset timestamp does not invalidate usage fetched now.
            // Only a future reset can shorten the life of this snapshot.
            if let reset = number(window["resetsAt"]),
               reset > now.timeIntervalSince1970, reset < Date.distantFuture.timeIntervalSince1970 {
                let date = Date(timeIntervalSince1970: reset)
                validUntil = min(validUntil, date)
                upcomingResets.append(date)
            }
        }
        let reset = reply["rateLimitResetCredits"] as? [String: Any]
        let count = number(reset?["availableCount"]).flatMap { value -> Int? in
            value >= 0 && value < Double(Int.max) && value.rounded(.down) == value ? Int(value) : nil
        }
        return QuotaReading(remaining: remaining.min(), resetCredits: count, nextResetAt: upcomingResets.min(), fetchedAt: now, validUntil: validUntil)
    }

    private static func number(_ value: Any?) -> Double? {
        guard let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue.isFinite else { return nil }
        return value.doubleValue
    }
}
