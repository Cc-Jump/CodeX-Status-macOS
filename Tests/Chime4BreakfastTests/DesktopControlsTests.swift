import XCTest
@testable import Chime4BreakfastApp

final class DesktopControlsTests: XCTestCase {
    // Both UI scanners visit controls from the composer backwards.
    func testQuestionRequiresRelatedActionsAndNeverMatchesSendAlone() {
        var c = DesktopControls()
        c.observe(["发送"], id: 1, parent: 80)
        c.observe(["跳过"], id: 2, parent: 80)
        c.observe(["忽略"], id: 3, parent: 81)
        XCTAssertNil(c.prompt)
        c.observe(["忽略"], id: 4, parent: 80)
        XCTAssertNotNil(c.prompt)
        var english = DesktopControls()
        for (i, title) in ["Send", "Skip", "Dismiss"].enumerated() {
            english.observe([title], id: UInt(i), parent: 12)
        }
        XCTAssertNotNil(english.prompt)
    }

    func testOnlyNewActionStripBelowMostRecentRequestMayComplete() {
        var c = DesktopControls()
        c.observe(["停止"], id: 1, parent: 90)
        c.observe(["复制消息"], id: 2, parent: 50)
        c.observe(["朗读"], role: "AXCheckBox", id: 3, parent: 50)
        c.observe(["反馈"], role: "AXPopUpButton", id: 4, parent: 50)
        c.observe(["复制"], id: 5, parent: 50)
        XCTAssertTrue(c.generating)
        XCTAssertEqual(c.turn?.request, 2)
        XCTAssertNil(c.turn?.response, "A historical action strip must not finish this request")
        var done = DesktopControls()
        done.observe(["更多操作"], id: 6, parent: 50)
        done.observe(["朗读"], role: "AXCheckBox", id: 7, parent: 50)
        done.observe(["反馈"], role: "AXPopUpButton", id: 8, parent: 50)
        done.observe(["复制"], id: 9, parent: 50)
        done.observe(["复制消息"], id: 2, parent: 50)
        XCTAssertFalse(done.generating)
        XCTAssertEqual(done.turn, .init(request: 2, response: 8))
    }

    func testAdjacentAnswerReferencesOnlyTheImmediatelyPrecedingUnansweredRequest() {
        var controls = DesktopControls()
        controls.observe(["朗读"], role: "AXCheckBox", id: 8, parent: 10)
        controls.observe(["反馈"], role: "AXPopUpButton", id: 7, parent: 10)
        controls.observe(["复制"], id: 6, parent: 10)
        controls.observe(["复制消息", "复制消息"], id: 5, parent: 10)
        controls.observe(["复制消息"], id: 4, parent: 10)
        controls.observe(["复制消息"], id: 3, parent: 10)
        XCTAssertEqual(controls.turn, .init(request: 5, response: 7, previousUnanswered: 4))
    }

    func testEarlierReplyOrDifferentGroupBreaksTheChain() {
        var controls = DesktopControls()
        controls.observe(["Copy message"], id: 5, parent: 10)
        controls.observe(["Feedback"], role: "AXPopUpButton", id: 4, parent: 10)
        controls.observe(["Copy message"], id: 3, parent: 10)
        controls.observe(["Copy message"], id: 2, parent: 10)
        XCTAssertNil(controls.turn?.previousUnanswered)
        var separate = DesktopControls()
        separate.observe(["Copy message"], id: 5, parent: 10)
        separate.observe(["Copy message"], id: 4, parent: 20)
        XCTAssertNil(separate.turn?.previousUnanswered)
    }

    func testGenericCopyAndMismatchedToolbarDoNotCount() {
        var c = DesktopControls()
        c.observe(["Copy"], id: 1, parent: 1)
        c.observe(["Feedback"], role: "AXPopUpButton", id: 2, parent: 2)
        c.observe(["Read aloud"], role: "AXCheckBox", id: 3, parent: 2)
        c.observe(["Copy message"], id: 4, parent: 2)
        XCTAssertNil(c.turn?.response)
        var d = DesktopControls()
        for (i, label) in ["Read aloud", "Feedback", "Copy", "Copy message"].enumerated() {
            d.observe([label], role: ["AXCheckBox", "AXPopUpButton", "AXButton", "AXButton"][i], id: UInt(i), parent: 2)
        }
        XCTAssertEqual(d.turn?.response, 1)
        XCTAssertNil(d.prompt)
    }
}
