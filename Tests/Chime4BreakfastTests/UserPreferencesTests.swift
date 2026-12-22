import XCTest
@testable import Chime4BreakfastApp

final class UserPreferencesTests: XCTestCase {
    func test_defaults_use_distinct_sound_profiles() {
        let preferences = UserPreferences.defaultValue

        XCTAssertNotEqual(preferences.completionSoundID, preferences.attentionSoundID)
        XCTAssertTrue(preferences.watchCodex)
    }

    func testMalformedSingleFieldKeepsValidChoicesAndBoundsQuietHours() throws {
        let data = Data(#"{"watchCodex":false,"completionSoundID":"moon-arc","soundRoutingMode":"retired","quietHoursStartHour":-1,"quietHoursEndHour":24,"quietHoursMode":"retired","notificationsEnabled":"old","glowIntensity":0.62}"#.utf8)
        let value = try JSONDecoder().decode(UserPreferences.self, from: data)
        XCTAssertFalse(value.watchCodex)
        XCTAssertEqual(value.completionSoundID, "moon-arc")
        XCTAssertEqual(value.glowIntensity, 0.62)
        XCTAssertEqual(value.soundRoutingMode, .event)
        XCTAssertEqual(value.quietHoursStartHour, UserPreferences.defaultValue.quietHoursStartHour)
        XCTAssertEqual(value.quietHoursEndHour, UserPreferences.defaultValue.quietHoursEndHour)
        XCTAssertEqual(value.quietHoursMode, .allSignals)
        XCTAssertFalse(value.notificationsEnabled)
    }

    func test_defaults_enable_glow() {
        let preferences = UserPreferences.defaultValue

        XCTAssertTrue(preferences.screenGlowEnabled)
        XCTAssertEqual(preferences.glowIntensity, 1.0)
    }

    func test_per_app_sound_routing_preserves_completion_and_uses_separate_attention() {
        var preferences = UserPreferences.defaultValue
        preferences.soundRoutingMode = .app
        preferences.setSoundID("starlit-drop", for: .codex)

        XCTAssertEqual(preferences.soundID(for: .codex, eventType: .completion), "starlit-drop")
        XCTAssertEqual(preferences.soundID(for: .codex, eventType: .attention), "crystal-attention")
    }

    func testEveryRoutingModeKeepsAttentionDistinctEvenWithClashingLegacyIDs() throws {
        XCTAssertEqual(SoundOption.completionCatalog.count, 4)
        XCTAssertEqual(SoundOption.options(for: .attention).map(\.id), ["crystal-attention", "gravity-attention"])
        for mode in SoundRoutingMode.allCases {
            for cue in SoundOption.catalog {
                var preferences = UserPreferences.defaultValue
                preferences.soundRoutingMode = mode
                preferences.completionSoundID = cue.id
                preferences.codexSoundID = cue.id
                preferences.attentionSoundID = cue.id
                let isAttention = ["crystal-attention", "gravity-attention"].contains(cue.id)
                let expectedAttention = isAttention ? cue.id : "crystal-attention"
                let expectedCompletion = isAttention ? "breath-air" : cue.id
                XCTAssertEqual(preferences.soundID(for: .codex, eventType: .attention), expectedAttention)
                XCTAssertEqual(preferences.soundID(for: .codex, eventType: .completion), expectedCompletion)
                XCTAssertNotEqual(expectedAttention, expectedCompletion)
                let migrated = try JSONDecoder().decode(UserPreferences.self, from: JSONEncoder().encode(preferences))
                XCTAssertEqual(migrated.soundRoutingMode, mode)
                XCTAssertEqual(migrated.attentionSoundID, expectedAttention)
                XCTAssertEqual(migrated.completionSoundID, expectedCompletion)
                XCTAssertEqual(migrated.codexSoundID, expectedCompletion)
            }
        }
    }

    func testBothApprovedAttentionChoicesCanBeSelectedAndSurviveReloadInBothModes() throws {
        for mode in SoundRoutingMode.allCases {
            for attention in ["crystal-attention", "gravity-attention"] {
                var preferences = UserPreferences.defaultValue
                preferences.soundRoutingMode = mode
                preferences.setSoundID("moon-arc", for: .completion)
                preferences.setSoundID("starlit-drop", for: .codex)
                preferences.setSoundID(attention, for: .attention)
                let restored = try JSONDecoder().decode(UserPreferences.self, from: JSONEncoder().encode(preferences))
                XCTAssertEqual(restored.soundID(for: .codex, eventType: .attention), attention)
                XCTAssertEqual(restored.soundID(for: .codex, eventType: .completion), mode == .app ? "starlit-drop" : "moon-arc")
            }
        }
    }

    func test_decoding_missing_keys_falls_back_to_defaults() throws {
        let legacyJSON = """
        {
            "watchCodex": false,
            "watchClaude": true,
            "completionAlertsEnabled": true,
            "attentionAlertsEnabled": true,
            "completionSoundID": "wave",
            "attentionSoundID": "horn",
            "quietHoursEnabled": false,
            "quietHoursStartHour": 22,
            "quietHoursEndHour": 8
        }
        """

        let decoded = try JSONDecoder().decode(UserPreferences.self, from: Data(legacyJSON.utf8))

        XCTAssertFalse(decoded.watchCodex)
        XCTAssertTrue(decoded.screenGlowEnabled)
        XCTAssertEqual(decoded.glowIntensity, UserPreferences.defaultValue.glowIntensity)
    }

    func test_decoding_preserves_low_glow_intensity() throws {
        let savedJSON = """
        {
            "watchCodex": true,
            "watchClaude": true,
            "completionAlertsEnabled": true,
            "attentionAlertsEnabled": true,
            "completionSoundID": "wave",
            "attentionSoundID": "horn",
            "quietHoursEnabled": false,
            "quietHoursStartHour": 22,
            "quietHoursEndHour": 8,
            "screenGlowEnabled": true,
            "glowIntensity": 0.2
        }
        """

        let decoded = try JSONDecoder().decode(UserPreferences.self, from: Data(savedJSON.utf8))

        XCTAssertEqual(decoded.glowIntensity, 0.2, accuracy: 0.0001)
    }

    func test_decoding_preserves_sound_only_quiet_hours_mode() throws {
        let savedJSON = """
        {
            "watchCodex": true,
            "watchClaude": true,
            "completionAlertsEnabled": true,
            "attentionAlertsEnabled": true,
            "completionSoundID": "wave",
            "attentionSoundID": "horn",
            "quietHoursEnabled": true,
            "quietHoursStartHour": 22,
            "quietHoursEndHour": 8,
            "quietHoursMode": "soundOnly",
            "screenGlowEnabled": true
        }
        """

        let decoded = try JSONDecoder().decode(UserPreferences.self, from: Data(savedJSON.utf8))

        XCTAssertEqual(decoded.quietHoursMode, .soundOnly)
    }

    func test_quiet_hours_wrap_past_midnight() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        var components = DateComponents()
        components.year = 2026
        components.month = 4
        components.day = 3
        components.hour = 23

        let lateNight = calendar.date(from: components)!
        components.hour = 10
        let midMorning = calendar.date(from: components)!

        let preferences = UserPreferences(
            watchCodex: true,
            completionAlertsEnabled: true,
            attentionAlertsEnabled: true,
            completionSoundID: "breath-air",
            attentionSoundID: "crystal-attention",
            quietHoursEnabled: true,
            quietHoursStartHour: 22,
            quietHoursEndHour: 8,
            screenGlowEnabled: true
        )

        XCTAssertTrue(preferences.quietHoursContains(lateNight, calendar: calendar))
        XCTAssertFalse(preferences.quietHoursContains(midMorning, calendar: calendar))
    }
}
