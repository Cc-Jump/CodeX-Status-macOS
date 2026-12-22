import XCTest
@testable import Chime4BreakfastApp

final class FinishEdgeDetectorTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)
    private func read(_ d: FinishEdgeDetector, _ t: Double, _ generating: Bool,
                      scope: String? = "chat-a", tokens: Set<String>? = [], message: String? = "完成。",
                      window: String = "one", away: Bool = false, attention: String? = nil) -> WindowSnapshot? {
        d.process(app: .codex, windowID: window, generating: generating, message: message,
                  conversationID: scope, completionTokens: tokens, attentionToken: attention,
                  isFrontmost: !away, now: start.addingTimeInterval(t), fingerprint: { _, value in value })
    }
    func testOnlyNewTerminalInSameConversationCanComplete() {
        let d = FinishEdgeDetector()
        _ = read(d, 0, true, tokens: ["old"])
        _ = read(d, 1, false, tokens: ["old", "new"])
        XCTAssertNotNil(read(d, 1.1, false, tokens: ["old", "new"]))
        XCTAssertNil(read(d, 2, false, tokens: ["old", "new"]))
    }
    func testRealShortTaskControlShapeCompletesWithoutWorkedForDivider() {
        // Sanitized control labels from the failed real task's AX scan. The
        // completed reply has a rating action, but no Worked for disclosure.
        let completedControls = ["开启语音聊天", "听写", "添加文件等内容", "评价回复", "复制", "编辑消息", "复制消息"]
        let tokens = Set(completedControls.filter { CompletionEvidence.isTerminalLabel($0, app: .codex) })
        XCTAssertEqual(tokens, ["评价回复"])
        let d = FinishEdgeDetector()
        _ = read(d, 0, true)
        XCTAssertNil(read(d, 1, false, tokens: tokens, away: true))
        XCTAssertEqual(read(d, 1.1, false, tokens: tokens, away: true)?.userWasAway, true)
        XCTAssertNil(read(d, 2, false, tokens: tokens))
    }
    func testActivityDividerAndCopyDuringToolGapAreNotCompletedResponse() {
        let activityControls = ["用时 5秒", "Worked for 5s", "复制", "复制消息"]
        let tokens = Set(activityControls.filter { CompletionEvidence.isTerminalLabel($0, app: .codex) })
        XCTAssertTrue(tokens.isEmpty)
        let d = FinishEdgeDetector()
        _ = read(d, 0, true)
        for t in [1.0, 1.1, 5.0, 12.0] {
            XCTAssertNil(read(d, t, false, tokens: tokens))
        }
        _ = read(d, 13, false, tokens: ["new-rating-control"])
        XCTAssertNotNil(read(d, 13.1, false, tokens: ["new-rating-control"]))
    }
    func testBriefOrLongIndicatorGapAndProgressCannotComplete() {
        let d = FinishEdgeDetector()
        _ = read(d, 0, true, tokens: ["old"])
        for t in [10.0, 10.1, 15.0, 25.0] {
            XCTAssertNil(read(d, t, false, tokens: ["old"], message: "正在检查下一步。"))
        }
        XCTAssertNil(read(d, 25.1, true, tokens: ["old"]))
        _ = read(d, 26, false, tokens: ["old", "done"])
        XCTAssertNotNil(read(d, 26.1, false, tokens: ["old", "done"]))
    }
    func testEmptyTextCannotFabricateEvidenceButVerifiedShortTaskFinishes() {
        let d = FinishEdgeDetector()
        _ = read(d, 0, true, message: nil)
        XCTAssertNil(read(d, 0.05, false, message: nil))
        XCTAssertNil(read(d, 0.1, false, message: nil))
        _ = read(d, 0.2, false, tokens: ["done"], message: nil)
        XCTAssertNotNil(read(d, 0.3, false, tokens: ["done"], message: nil))
    }
    func testSwitchingConversationDiscardsOldGenerationAndConfirmation() {
        let d = FinishEdgeDetector()
        _ = read(d, 0, true)
        _ = read(d, 1, false, tokens: ["new"])
        XCTAssertNil(read(d, 1.1, false, scope: "chat-b", tokens: ["historical"]))
        XCTAssertNil(read(d, 2, false, scope: "chat-b", tokens: ["historical"]))
        XCTAssertFalse(d.needsMessage(for: .codex))
        XCTAssertNil(read(d, 3, false, scope: "chat-a", tokens: ["new"]))
        XCTAssertNotNil(read(d, 3.1, false, scope: "chat-a", tokens: ["new"]))
    }
    func testUnknownContextOrIncompleteReadCannotConfirm() {
        let d = FinishEdgeDetector()
        _ = read(d, 0, true)
        XCTAssertNil(read(d, 1, false, scope: nil, tokens: ["new"]))
        XCTAssertNil(read(d, 2, false, tokens: nil))
        _ = read(d, 3, false, tokens: ["new"])
        XCTAssertNotNil(read(d, 3.1, false, tokens: ["new"]))
    }
    func testIncompleteFirstGenerationCannotTreatHistoricalFooterAsNew() {
        let d = FinishEdgeDetector()
        _ = read(d, 0, true, tokens: nil)
        XCTAssertTrue(d.needsBaseline(for: .codex, windowID: "one"))
        XCTAssertNil(read(d, 1, false, tokens: ["historical"]))
        XCTAssertNil(read(d, 1.1, false, tokens: ["historical"]))
        _ = read(d, 2, true, tokens: ["historical"])
        XCTAssertFalse(d.needsBaseline(for: .codex, windowID: "one"))
        _ = read(d, 3, false, tokens: ["new"])
        XCTAssertNotNil(read(d, 3.1, false, tokens: ["new"]))
    }
    func testOldMarkerAndFlickerCannotRefireButDistinctQuickTurnCan() {
        let d = FinishEdgeDetector()
        _ = read(d, 0, true)
        _ = read(d, 0.1, false, tokens: ["first"])
        XCTAssertNotNil(read(d, 0.2, false, tokens: ["first"]))
        _ = read(d, 0.3, true, tokens: ["first"])
        XCTAssertNil(read(d, 0.4, false, tokens: ["first"]))
        _ = read(d, 0.5, false, tokens: ["first", "second"])
        XCTAssertNotNil(read(d, 0.6, false, tokens: ["first", "second"]))
    }
    func testStreamingChangedFinalTextRequiresAnotherRead() {
        let d = FinishEdgeDetector()
        _ = read(d, 0, true)
        _ = read(d, 1, false, tokens: ["new"], message: "短")
        XCTAssertNil(read(d, 1.1, false, tokens: ["new"], message: "短回复。"))
        XCTAssertNotNil(read(d, 1.2, false, tokens: ["new"], message: "短回复。"))
    }
    func testAwayStateAndTwoWindowsAreIndependent() {
        let d = FinishEdgeDetector()
        _ = read(d, 0, true)
        _ = read(d, 0, true, window: "two")
        d.noteActivation(bundleIdentifier: "com.apple.finder")
        _ = read(d, 1, false, tokens: ["done"])
        XCTAssertEqual(read(d, 1.1, false, tokens: ["done"])?.userWasAway, true)
        XCTAssertTrue(d.needsMessage(for: .codex, windowID: "two"))
        _ = read(d, 2, false, tokens: ["done"], window: "two")
        XCTAssertNotNil(read(d, 2.1, false, tokens: ["done"], window: "two"))
    }
    func testExplicitApprovalCanAppearAlongsideStopAndStaysDeduplicated() {
        let d = FinishEdgeDetector()
        _ = read(d, 0, true)
        let prompt = read(d, 1, true, away: true, attention: "allow")
        XCTAssertEqual(prompt?.eventTypeHint, .attention)
        XCTAssertTrue(prompt?.userWasAway == true)
        XCTAssertNil(read(d, 2, true, attention: "allow"))
        XCTAssertNil(read(d, 3, false, attention: "allow"))
        XCTAssertNil(read(d, 4, true))
        XCTAssertEqual(read(d, 5, true, attention: "allow")?.eventTypeHint, .attention)
    }

    func testPositiveAttentionIsSeparateFromCompletionAndDeduplicates() {
        let d = FinishEdgeDetector()
        _ = read(d, 0, true)
        let wait = read(d, 1, false, attention: "approval-a")
        XCTAssertEqual(wait?.eventTypeHint, .attention)
        if let wait { XCTAssertEqual(AppObserver().process(wait)?.eventType, .attention) }
        XCTAssertNil(read(d, 1.1, false, attention: "approval-a"))
        _ = read(d, 2, true)
        _ = read(d, 3, false, tokens: ["done"])
        XCTAssertNotNil(read(d, 3.1, false, tokens: ["done"]))
    }
    func testResetAndClosedWindowsDiscardInflightState() {
        let d = FinishEdgeDetector()
        _ = read(d, 0, true)
        d.reset(app: .codex)
        XCTAssertNil(read(d, 1, false, tokens: ["new"]))
        _ = read(d, 2, true)
        d.retainWindows([], for: .codex)
        XCTAssertNil(read(d, 3, false, tokens: ["new"]))
    }

    func testVisiblePromptWithoutSidebarOrStartIsPerWindowAndDoesNotCompleteAnything() {
        let d = FinishEdgeDetector()
        let alert = read(d, 0, false, scope: nil, away: true, attention: "answer")
        XCTAssertEqual(alert?.eventTypeHint, .attention)
        XCTAssertTrue(alert?.userWasAway == true)
        XCTAssertNil(read(d, 1, false, scope: nil, tokens: nil))
        XCTAssertNil(read(d, 2, false, scope: nil, attention: "answer"))
        XCTAssertEqual(read(d, 3, false, scope: nil, window: "two", attention: "answer")?.eventTypeHint, .attention)
        XCTAssertNil(read(d, 4, false, scope: nil))
        XCTAssertEqual(read(d, 5, false, scope: nil, attention: "answer")?.eventTypeHint, .attention)
        d.retainWindows([], for: .codex)
        XCTAssertEqual(read(d, 6, false, scope: nil, attention: "answer")?.eventTypeHint, .attention)
        XCTAssertFalse(d.needsMessage(for: .codex))
    }
}
