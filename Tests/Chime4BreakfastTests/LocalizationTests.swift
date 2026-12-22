import XCTest
@testable import Chime4BreakfastApp

final class LocalizationTests: XCTestCase {
    func testChineseResourcesAreBundledAndInterpolated() {
        XCTAssertEqual(L10n.text("Test alert"), "测试提醒")
        XCTAssertEqual(L10n.format("Test %@", "Codex"), "测试 Codex")
        XCTAssertEqual(L10n.format("%@ and %@", "A", "B"), "A 和 B")
        XCTAssertEqual(L10n.text("unrecognized external message"), "unrecognized external message")
    }

    func testPresentationDoesNotChangePersistedIdentifiers() throws {
        XCTAssertEqual(NotificationEventType.completion.rawValue, "completion")
        XCTAssertEqual(NotificationEventType.completion.title, "已完成")
        XCTAssertEqual(SoundOption.option(for: "breath-air")?.title, "澄音")
        XCTAssertEqual(SoundOption.option(for: "breath-air")?.filename, "chime-breath-air-cue.wav")
        let original = UserPreferences.defaultValue
        let decoded = try JSONDecoder().decode(UserPreferences.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.completionSoundID, "breath-air")
    }
}
