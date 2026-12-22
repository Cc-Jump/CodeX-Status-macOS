import XCTest
@testable import Chime4BreakfastApp

final class CompletionMessagePolicyTests: XCTestCase {
    func testMissingTextDoesNotFabricateCompletionButShortReplySurvives() {
        XCTAssertNil(CompletionMessagePolicy.message(candidate: nil, wasActive: true, generating: false, complete: true))
        XCTAssertEqual(CompletionMessagePolicy.message(candidate: "好", wasActive: true, generating: false, complete: true), "好")
    }
    func testUnknownFailedOrIdleScansCannotFabricateCompletion() {
        XCTAssertNil(CompletionMessagePolicy.message(candidate: "old", wasActive: true, generating: nil, complete: false))
        XCTAssertNil(CompletionMessagePolicy.message(candidate: "old", wasActive: true, generating: false, complete: false))
        XCTAssertNil(CompletionMessagePolicy.message(candidate: "old", wasActive: false, generating: false, complete: true))
        XCTAssertNil(CompletionMessagePolicy.message(candidate: "streaming", wasActive: true, generating: true, complete: true))
    }
}
