import XCTest
@testable import Chime4BreakfastApp

final class SidebarSelectionScopeTests: XCTestCase {
    // Sanitized real AX ancestry: Home is directly in the sidebar, whereas
    // the selected thread is under AXList -> AXGroup -> AXGroup -> AXButton.
    private var sidebar: SidebarSelectionScope {
        SidebarSelectionScope().entering(role: "AXGroup", isSidebarRoot: true)
    }
    private var thread: SidebarSelectionScope {
        sidebar.entering(role: "AXList", isSidebarRoot: false)
            .entering(role: "AXGroup", isSidebarRoot: false)
            .entering(role: "AXGroup", isSidebarRoot: false)
            .entering(role: "AXButton", isSidebarRoot: false)
    }

    func testHomeAndThreadBothCurrentStillYieldOneConversation() {
        let home = sidebar.entering(role: "AXButton", isSidebarRoot: false)
        let candidates = [("global-home", home), ("selected-thread", thread)]
            .filter { $0.1.isSelectedConversation(ariaCurrent: "page") }.map(\.0)
        XCTAssertEqual(candidates, ["selected-thread"])
    }

    func testGlobalHomeAloneCannotBecomeAConversation() {
        XCTAssertFalse(sidebar.entering(role: "AXButton", isSidebarRoot: false).isSelectedConversation(ariaCurrent: "page"))
    }

    func testThreadCaptionIsIrrelevantAndTrueCurrentIsSupported() {
        XCTAssertTrue(thread.isSelectedConversation(ariaCurrent: "page"))
        XCTAssertTrue(thread.isSelectedConversation(ariaCurrent: "true"))
        for current in [nil, "false", "step", ""] {
            XCTAssertFalse(thread.isSelectedConversation(ariaCurrent: current))
        }
    }

    func testOtherListsAndUnselectedThreadCannotProvideScope() {
        let transcript = SidebarSelectionScope().entering(role: "AXList", isSidebarRoot: false)
            .entering(role: "AXButton", isSidebarRoot: false)
        XCTAssertFalse(transcript.isSelectedConversation(ariaCurrent: "page"))
        XCTAssertFalse(thread.isSelectedConversation(ariaCurrent: nil))
    }

    func testListAncestryDoesNotLeakToSidebarSibling() {
        _ = thread
        XCTAssertFalse(sidebar.inConversationList)
        XCTAssertFalse(sidebar.entering(role: "AXButton", isSidebarRoot: false).isSelectedConversation(ariaCurrent: "page"))
    }
}
