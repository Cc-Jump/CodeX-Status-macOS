import XCTest
@testable import Chime4BreakfastApp

final class DesktopCompletionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_900_000_000)

    func testNewFinalControlsMustBelongToTheObservedRequestAndStabilize() {
        var d = DesktopCompletionTracker()
        let waiting = DesktopControls.Turn(request: 1, response: nil)
        let done = DesktopControls.Turn(request: 1, response: 2)
        let other = DesktopControls.Turn(request: 3, response: 4)
        XCTAssertNil(d.observe("win", turn: done, generating: false, away: true, now: now))
        XCTAssertNil(d.observe("win", turn: waiting, generating: true, away: false, now: now))
        XCTAssertNil(d.observe("win", turn: waiting, generating: false, away: true, now: now + 1))
        XCTAssertNil(d.observe("win", turn: done, generating: false, away: true, now: now + 2))
        XCTAssertNil(d.observe("win", turn: done, generating: false, away: false, now: now + 2.05))
        XCTAssertTrue(d.observe("win", turn: done, generating: false, away: false, now: now + 3)?.away == true)
        XCTAssertNil(d.observe("win", turn: done, generating: false, away: true, now: now + 4))
        XCTAssertNil(d.observe("win", turn: waiting, generating: true, away: false, now: now + 5))
        XCTAssertNil(d.observe("win", turn: other, generating: false, away: false, now: now + 6))
        XCTAssertNil(d.observe("win", turn: other, generating: false, away: false, now: now + 7))
        XCTAssertFalse(d.isActive)
    }

    func testStopGapsAbortsAndClosedWindowsCannotFinishOldReplies() {
        var d = DesktopCompletionTracker()
        let waiting = DesktopControls.Turn(request: 1, response: nil)
        let old = DesktopControls.Turn(request: 1, response: 2)
        XCTAssertNil(d.observe("a", turn: old, generating: true, away: false, now: now))
        XCTAssertNil(d.observe("a", turn: old, generating: false, away: false, now: now + 1))
        XCTAssertFalse(d.isActive)
        XCTAssertNil(d.observe("a", turn: waiting, generating: true, away: false, now: now))
        XCTAssertNil(d.observe("a", turn: waiting, generating: false, away: true, now: now + 1))
        XCTAssertNil(d.observe("a", turn: waiting, generating: false, away: true, now: now + 20))
        XCTAssertFalse(d.isActive)
        XCTAssertNil(d.observe("a", turn: waiting, generating: true, away: false, now: now))
        XCTAssertNil(d.observe("b", turn: waiting, generating: true, away: false, now: now))
        d.noteAway()
        d.retainWindows(["b"])
        for id in ["a", "b"] { XCTAssertNil(d.observe(id, turn: old, generating: false, away: false, now: now + 2)) }
        XCTAssertNil(d.observe("a", turn: old, generating: false, away: false, now: now + 3))
        XCTAssertTrue(d.observe("b", turn: old, generating: false, away: false, now: now + 3)?.away == true)
    }

    func testAnswerAppendedDuringLongTurnPairsWithOriginalStartAndNeverRingsTwice() throws {
        for answerStillGenerating in [true, false] {
            var d = DesktopCompletionTracker()
            var p = CompletionPairing()
            let request = DesktopControls.Turn(request: 100, response: nil)
            let answer = DesktopControls.Turn(request: 200, response: nil, previousUnanswered: 100)
            let result = DesktopControls.Turn(request: 200, response: 300, previousUnanswered: 100)
            // In the desktop app the first complete AX scan can already contain a question.
            XCTAssertNil(d.observe("w", turn: request, generating: true, away: true, now: now + 1, attention: true))
            XCTAssertNil(d.observe("w", turn: request, generating: false, away: false, now: now + 14, attention: true))
            if answerStillGenerating {
                XCTAssertNil(d.observe("w", turn: answer, generating: true, away: false, now: now + 19))
            }
            XCTAssertTrue(p.admit(.journal, started: now, ended: now + 34))
            XCTAssertNil(d.observe("w", turn: result, generating: false, away: false, now: now + 35))
            let end = try XCTUnwrap(d.observe("w", turn: result, generating: false, away: false, now: now + 36))
            XCTAssertTrue(end.away)
            XCTAssertEqual(end.started, now + 1)
            XCTAssertFalse(p.admit(.window, started: end.started, ended: end.ended))
            XCTAssertFalse(d.isActive)
        }
    }

    func testPromptAloneAndSwitchingToHistoryDoNotProduceCompletion() {
        var d = DesktopCompletionTracker()
        let question = DesktopControls.Turn(request: 10, response: nil)
        let history = DesktopControls.Turn(request: 11, response: 22, previousUnanswered: 9)
        XCTAssertNil(d.observe("w", turn: question, generating: false, away: true, now: now, attention: true))
        XCTAssertFalse(d.isActive)
        XCTAssertNil(d.observe("w", turn: question, generating: true, away: true, now: now + 1, attention: true))
        XCTAssertNil(d.observe("w", turn: history, generating: false, away: false, now: now + 5))
        XCTAssertNil(d.observe("w", turn: history, generating: false, away: false, now: now + 6))
        XCTAssertFalse(d.isActive)
    }

    func testJournalAndWindowSignalsPairOneToOneInEitherOrder() {
        for first in [CompletionPairing.Source.window, .journal] {
            let second: CompletionPairing.Source = first == .window ? .journal : .window
            var p = CompletionPairing()
            XCTAssertTrue(p.admit(first, started: now, ended: now + 7))
            XCTAssertTrue(p.admit(first, started: now, ended: now + 7))
            XCTAssertFalse(p.admit(second, started: now + 0.6, ended: now + 7.6))
            XCTAssertFalse(p.admit(second, started: now, ended: now + 7))
            XCTAssertTrue(p.admit(second, started: now, ended: now + 7))
        }
    }

    func testUnrelatedOverlappingTurnsAndLateSignalsRemainIndependent() {
        var p = CompletionPairing()
        XCTAssertTrue(p.admit(.journal, started: now, ended: now + 30))
        XCTAssertTrue(p.admit(.window, started: now + 22, ended: now + 30))
        XCTAssertFalse(p.admit(.window, started: now + 0.5, ended: now + 31))
        XCTAssertTrue(p.admit(.journal, started: now + 23, ended: now + 42))
        XCTAssertTrue(p.admit(.journal, started: nil, ended: now + 42))
        XCTAssertFalse(p.admit(.window, started: now + 39, ended: now + 42))
    }
}
