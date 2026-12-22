import XCTest
@testable import Chime4BreakfastApp

@MainActor
final class CustomCueMigrationTests: XCTestCase {
    private let ids: Set<String> = ["breath-air", "starlit-drop", "moon-arc", "distant-shore", "crystal-attention", "gravity-attention"]
    private let attentionIDs: Set<String> = ["crystal-attention", "gravity-attention"]

    func testOnlySixApprovedCustomCuesAreSelectableAndNoRemovedTargetCanBeDecoded() throws {
        XCTAssertEqual(Set(SoundOption.catalog.map(\.id)), ids)
        XCTAssertEqual(TargetApp.allCases.map(\.rawValue), ["codex"])
        XCTAssertNil(TargetApp(rawValue: "claude"))
        XCTAssertThrowsError(try JSONDecoder().decode(TargetApp.self, from: Data("\"claude\"".utf8)))
    }

    func testEveryRemovedSoundReferenceRepairsWithoutChangingQuietHoursOrOtherChoices() throws {
        for removed in ["tick", "beep", "horn", "wave", "coin", "glass", "ping", "chime", "pulse", "bloom", "spark", "knock", "drift", "flare", "spoken-codex", "spoken-claude", "twin-stars", "unknown-future-id"] {
            try withDefaults { defaults in
                var json = legacy()
                for key in ["completionSoundID", "attentionSoundID", "codexSoundID"] { json[key] = removed }
                defaults.set(try JSONSerialization.data(withJSONObject: json), forKey: "user-preferences")
                defaults.set(true, forKey: "approved-breath-air-cue-v1")
                let migrated = PreferencesStore(defaults: defaults).preferences
                XCTAssertEqual(migrated.completionSoundID, "breath-air", removed)
                XCTAssertEqual(migrated.attentionSoundID, "crystal-attention", removed)
                XCTAssertEqual(migrated.codexSoundID, "breath-air", removed)
                XCTAssertFalse(migrated.watchCodex)
                XCTAssertFalse(migrated.completionAlertsEnabled)
                XCTAssertTrue(migrated.quietHoursEnabled)
                XCTAssertEqual(migrated.quietHoursStartHour, 19)
                XCTAssertEqual(migrated.quietHoursEndHour, 7)
                XCTAssertEqual(migrated.quietHoursMode, .soundOnly)
                XCTAssertFalse(migrated.screenGlowEnabled)
                XCTAssertTrue(migrated.notificationsEnabled)
                XCTAssertEqual(migrated.glowIntensity, 0.64)
                XCTAssertEqual(migrated.customAttentionPhrases, ["custom blocker"])
                XCTAssertEqual(migrated.soundRoutingMode, .app)
            }
        }
    }

    func testValidCompletionChoicesSurviveWhileAttentionBecomesDedicated() throws {
        for id in ids {
            try withDefaults { defaults in
                var json = legacy()
                for key in ["completionSoundID", "attentionSoundID", "codexSoundID"] { json[key] = id }
                defaults.set(try JSONSerialization.data(withJSONObject: json), forKey: "user-preferences")
                for _ in 0..<3 {
                    let loaded = PreferencesStore(defaults: defaults).preferences
                    XCTAssertEqual(loaded.completionSoundID, attentionIDs.contains(id) ? "breath-air" : id)
                    XCTAssertEqual(loaded.attentionSoundID, attentionIDs.contains(id) ? id : "crystal-attention")
                    XCTAssertEqual(loaded.codexSoundID, attentionIDs.contains(id) ? "breath-air" : id)
                }
            }
        }
    }

    func testSavedSchemaDropsClaudeButKeepsSupportedPreferences() throws {
        try withDefaults { defaults in
            defaults.set(try JSONSerialization.data(withJSONObject: legacy()), forKey: "user-preferences")
            _ = PreferencesStore(defaults: defaults)
            let data = try XCTUnwrap(defaults.data(forKey: "user-preferences"))
            let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertNil(saved["watchClaude"])
            XCTAssertNil(saved["claudeSoundID"])
            XCTAssertEqual(saved["quietHoursStartHour"] as? Int, 19)
            XCTAssertEqual(saved["soundRoutingMode"] as? String, "app")
        }
    }

    private func legacy() -> [String: Any] {
        ["watchCodex": false, "watchClaude": true, "completionAlertsEnabled": false,
         "attentionAlertsEnabled": true, "completionSoundID": "breath-air", "attentionSoundID": "ping",
         "soundRoutingMode": "app", "codexSoundID": "wave", "claudeSoundID": "horn",
         "quietHoursEnabled": true, "quietHoursStartHour": 19, "quietHoursEndHour": 7,
         "quietHoursMode": "soundOnly", "screenGlowEnabled": false, "notificationsEnabled": true,
         "customAttentionPhrases": ["custom blocker"], "glowIntensity": 0.64]
    }

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "ChimeCustomCueMigration-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }
}
