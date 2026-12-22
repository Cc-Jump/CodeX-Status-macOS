import XCTest
@testable import Chime4BreakfastApp

final class QuotaReadingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func parse(_ json: String) throws -> QuotaReading { try QuotaReading.parse(Data(json.utf8), now: now) }

    func testUsesRealSharedBucketAndMostRestrictedRemainingWindow() throws {
        let r = try parse(#"{"rateLimits":{"primary":{"usedPercent":2}},"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":28},"secondary":{"usedPercent":61}},"other":{"primary":{"usedPercent":99}}},"rateLimitResetCredits":{"availableCount":2}}"#)
        XCTAssertEqual(r.remaining, 39)
        XCTAssertEqual(r.resetCredits, 2)
        XCTAssertEqual(r.icon(at: now).numberText, "39")
        XCTAssertEqual(r.icon(at: now).dots, [.available, .available, .spent])
    }
    func testUnknownIsNotInventedAsZeroAndExpiredValuesDisappear() throws {
        let r = try parse(#"{"rateLimits":null,"rateLimitResetCredits":{"availableCount":true}}"#)
        XCTAssertNil(r.remaining)
        XCTAssertNil(r.resetCredits)
        let known = try parse(#"{"rateLimits":{"primary":{"usedPercent":5}},"rateLimitResetCredits":{"availableCount":0}}"#)
        XCTAssertEqual(known.icon(at: now).dots, [.spent, .spent, .spent])
        XCTAssertNil(known.icon(at: now.addingTimeInterval(180)).remaining)
        XCTAssertNil(known.icon(at: now.addingTimeInterval(180)).resetCredits)
    }
    func testCrossingResetInvalidatesInsteadOfRefillingQuota() throws {
        let r = try parse(#"{"rateLimits":{"primary":{"usedPercent":99,"resetsAt":1800000010}},"rateLimitResetCredits":{"availableCount":3}}"#)
        XCTAssertEqual(r.icon(at: now).remaining, 1)
        XCTAssertEqual(r.nextReset(at: now), now.addingTimeInterval(10))
        XCTAssertNil(r.nextReset(at: now.addingTimeInterval(10)))
        XCTAssertNil(r.icon(at: now.addingTimeInterval(10)).remaining)
        XCTAssertThrowsError(try parse(#"{"unrelated":42}"#))
    }
    func testInvalidCountsAndPercentBooleansAreRejected() throws {
        let r = try parse(#"{"rateLimits":{"primary":{"usedPercent":true}},"rateLimitResetCredits":{"availableCount":-1}}"#)
        XCTAssertNil(r.remaining)
        XCTAssertNil(r.resetCredits)
        XCTAssertNil(try parse(#"{"rateLimits":{},"rateLimitResetCredits":{"availableCount":1.5}}"#).resetCredits)
    }
    func testNextResetUsesEarliestCodexWindowNotCacheExpiryOrAnotherBucket() throws {
        let r = try parse(#"{"rateLimits":{"primary":{"resetsAt":1800000001}},"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":20,"resetsAt":1800003600},"secondary":{"usedPercent":30,"resetsAt":1800000900}},"other":{"primary":{"resetsAt":1800000002}}}}"#)
        XCTAssertEqual(r.nextResetAt, now.addingTimeInterval(900))
        XCTAssertEqual(r.validUntil, now.addingTimeInterval(180))
        XCTAssertNil(r.nextReset(at: now.addingTimeInterval(180)), "Do not show a stale reset time")
        XCTAssertNil(r.nextReset(at: now.addingTimeInterval(-6)), "Respect clock rollback freshness")
    }

    func testElapsedResetDoesNotInvalidateNewUsageOrHideFutureReset() throws {
        let reading = try parse(#"{"rateLimits":{"primary":{"usedPercent":61,"resetsAt":1799999999},"secondary":{"usedPercent":22,"resetsAt":1800000040}},"rateLimitResetCredits":{"availableCount":2}}"#)
        XCTAssertEqual(reading.icon(at: now).remaining, 39)
        XCTAssertEqual(reading.icon(at: now).resetCredits, 2)
        XCTAssertEqual(reading.nextReset(at: now), now.addingTimeInterval(40))
        XCTAssertEqual(reading.validUntil, now.addingTimeInterval(40))
        XCTAssertNil(reading.icon(at: now.addingTimeInterval(40)).remaining)
    }

    func testMissingInvalidAndPastResetDatesAreNotInvented() throws {
        XCTAssertNil(try parse(#"{"rateLimits":{"primary":{"usedPercent":5}}}"#).nextResetAt)
        for value in ["true", "0", "-1", "1800000000", "1799999999", "1e300", "\"1800000010\""] {
            let r = try parse("{\"rateLimits\":{\"primary\":{\"usedPercent\":5,\"resetsAt\":\(value)}}}")
            XCTAssertNil(r.nextResetAt, value)
        }
    }

}
