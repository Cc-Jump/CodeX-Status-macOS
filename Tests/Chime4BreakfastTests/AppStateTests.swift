import Combine
import XCTest
import SwiftUI
@testable import Chime4BreakfastApp

@MainActor
final class AppStateTests: XCTestCase {
    func test_background_monitor_receives_only_codex_and_respects_disabled_choice() {
        let probe = TestAccessibilityProbe()
        let state = AppState(
            preferencesStore: isolatedPreferencesStore(),
            accessibilityProbe: probe,
            accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true)
        )
        state.startMonitoringIfNeeded()
        XCTAssertEqual(probe.watchedApps, [.codex])
        state.toggleWatching(.codex, enabled: false)
        XCTAssertTrue(probe.watchedApps.isEmpty)
        XCTAssertEqual(state.status, .idle)
    }

    func test_attention_state_uses_alert_symbol() {
        let state = AppState(preferencesStore: isolatedPreferencesStore(), activityStore: ActivityStore(defaults: isolatedDefaults()))
        state.status = .attention

        XCTAssertEqual(state.menuBarSymbolName, "bell.badge.fill")
    }

    func test_replacing_an_attention_timer_keeps_the_latest_approval_visible() async throws {
        let probe = TestAccessibilityProbe()
        let glow = TestScreenGlowPresenter()
        let state = AppState(
            preferencesStore: isolatedPreferencesStore(),
            activityStore: ActivityStore(defaults: isolatedDefaults()),
            soundEngine: TestSoundPlayer(),
            accessibilityProbe: probe,
            accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true),
            screenGlowController: glow
        )
        state.startMonitoringIfNeeded()
        for id in ["first", "second"] {
            probe.emit(WindowSnapshot(app: .codex, message: "需要批准", fingerprint: id,
                                      userWasAway: true, eventTypeHint: .attention))
        }

        // Give the cancelled timer a chance to resume on the main actor.
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(state.status, .attention)
        XCTAssertEqual(glow.events, [.attention, .attention])

        state.acknowledgeAttention()
        XCTAssertEqual(state.status, .watching)
        XCTAssertEqual(glow.events, [.attention, .attention, .dismissAttention])
    }

    func test_paused_monitor_ignores_late_callbacks_and_preference_toggles_until_resumed() {
        let probe = TestAccessibilityProbe()
        probe.statusToSend = (true, [.codex])
        let glow = TestScreenGlowPresenter()
        let sound = TestSoundPlayer()
        let state = AppState(
            preferencesStore: isolatedPreferencesStore(),
            activityStore: ActivityStore(defaults: isolatedDefaults()),
            soundEngine: sound,
            accessibilityProbe: probe,
            accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true),
            screenGlowController: glow
        )
        state.startMonitoringIfNeeded()
        state.pauseWatching()
        probe.emit(WindowSnapshot(app: .codex, message: "需要批准", fingerprint: "late",
                                  userWasAway: true, eventTypeHint: .attention))
        probe.emitStatus()
        state.toggleWatching(.codex, enabled: false)
        state.toggleWatching(.codex, enabled: true)
        XCTAssertEqual(state.status, .paused)
        XCTAssertTrue(probe.watchedApps.isEmpty)
        XCTAssertTrue(state.runningApps.isEmpty)
        XCTAssertTrue(state.recentActivity.isEmpty)
        XCTAssertTrue(sound.playedSoundIDs.isEmpty)
        XCTAssertEqual(glow.events, [.dismiss])

        state.resumeWatching()
        XCTAssertEqual(state.status, .watching)
        XCTAssertEqual(probe.watchedApps, [.codex])
    }

    func test_start_monitoring_reports_permission_required_when_not_trusted() {
        let probe = TestAccessibilityProbe()
        let authorizer = TestAccessibilityAuthorizer(isTrusted: false)
        let state = AppState(
            accessibilityProbe: probe,
            accessibilityAuthorizer: authorizer
        )

        state.startMonitoringIfNeeded()
        state.restartMonitoring()

        XCTAssertEqual(state.status, .permissionRequired)
    }

    func test_startup_requests_notification_authorization_when_saved_preference_is_enabled() {
        let notifications = TestNotificationPresenter()

        _ = AppState(
            preferencesStore: isolatedPreferencesStore { preferences in
                preferences.notificationsEnabled = true
            },
            notificationPresenter: notifications
        )

        XCTAssertEqual(notifications.authorizationRequestCount, 1)
    }

    func test_notification_permission_denial_is_exposed_to_the_popover() {
        let notifications = TestNotificationPresenter(authorizationGranted: false)

        let state = AppState(
            preferencesStore: isolatedPreferencesStore { preferences in
                preferences.notificationsEnabled = true
            },
            notificationPresenter: notifications
        )

        XCTAssertEqual(state.issue, .notificationPermission)
    }

    func test_status_detail_reports_waiting_when_no_supported_apps_are_running() {
        let probe = TestAccessibilityProbe()
        probe.statusToSend = (true, [])
        let state = AppState(
            accessibilityProbe: probe,
            accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true)
        )

        state.startMonitoringIfNeeded()

        XCTAssertEqual(state.statusDetail, "等待打开 Codex。")
    }

    func test_repeated_identical_monitor_updates_do_not_invalidate_the_menu() {
        let probe = TestAccessibilityProbe()
        probe.statusToSend = (true, [.codex])
        let state = AppState(
            preferencesStore: isolatedPreferencesStore(),
            accessibilityProbe: probe,
            accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true)
        )
        state.startMonitoringIfNeeded()
        var changes = 0
        let subscription = state.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }

        probe.emitStatus()
        XCTAssertEqual(changes, 0)
        probe.statusToSend = (true, [])
        probe.emitStatus()
        XCTAssertTrue(state.runningApps.isEmpty)
        XCTAssertEqual(changes, 1)
        probe.statusToSend = (false, [])
        probe.emitStatus()
        probe.emitStatus()
        XCTAssertEqual(state.status, .permissionRequired)
        XCTAssertEqual(changes, 2)
    }

    func test_status_detail_reports_detected_apps() {
        let probe = TestAccessibilityProbe()
        probe.statusToSend = (true, [.codex])
        let state = AppState(
            accessibilityProbe: probe,
            accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true)
        )

        state.startMonitoringIfNeeded()

        XCTAssertEqual(state.statusDetail, "正在监测 Codex 的回复完成情况。")
    }

    func test_attention_snapshot_uses_attention_glow_when_user_was_away() {
        let probe = TestAccessibilityProbe()
        let glow = TestScreenGlowPresenter()
        let state = AppState(
            preferencesStore: isolatedPreferencesStore(),
            soundEngine: TestSoundPlayer(),
            accessibilityProbe: probe,
            accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true),
            screenGlowController: glow
        )

        state.startMonitoringIfNeeded()
        probe.emit(WindowSnapshot(
            app: .codex,
            message: "Which option should I use for the release?",
            fingerprint: "codex-question",
            userWasAway: true
        ))

        XCTAssertEqual(glow.events, [.attention])
        XCTAssertEqual(glow.attentionColors, [Color(hex: GlowPreviewColor.sunsetOrange.tintHex)!])
    }

    func test_explicit_approval_hint_uses_orange_without_a_question_in_the_message() {
        let probe = TestAccessibilityProbe()
        let glow = TestScreenGlowPresenter()
        let sound = TestSoundPlayer()
        let store = isolatedPreferencesStore()
        let state = AppState(
            preferencesStore: store, soundEngine: sound, accessibilityProbe: probe,
            accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true),
            screenGlowController: glow
        )
        state.startMonitoringIfNeeded()
        probe.emit(WindowSnapshot(app: .codex, message: "需要批准本次操作", fingerprint: "approval-orange",
                                  userWasAway: true, eventTypeHint: .attention))
        XCTAssertEqual(glow.events, [.attention])
        XCTAssertEqual(glow.attentionColors, [Color(hex: GlowPreviewColor.sunsetOrange.tintHex)!])
        XCTAssertEqual(sound.playedSoundIDs, [store.preferences.soundID(for: .codex, eventType: .attention)])
    }

    func test_completion_snapshot_uses_completion_flash_when_user_was_away() {
        let probe = TestAccessibilityProbe()
        let glow = TestScreenGlowPresenter()
        let state = AppState(
            preferencesStore: isolatedPreferencesStore(),
            soundEngine: TestSoundPlayer(),
            accessibilityProbe: probe,
            accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true),
            screenGlowController: glow
        )

        state.startMonitoringIfNeeded()
        probe.emit(WindowSnapshot(
            app: .codex,
            message: "The implementation is complete and all checks pass.",
            fingerprint: "codex-complete",
            userWasAway: true
        ))

        XCTAssertEqual(glow.events, [.completion])
    }

    func test_preview_colors_survive_independently_of_monitoring_targets() {
        XCTAssertEqual(TargetApp.allCases, [.codex])
        XCTAssertEqual(GlowPreviewColor.allCases.count, 2)
        XCTAssertEqual(GlowPreviewColor.starSeaBlue.title, "星海蓝")
        XCTAssertEqual(GlowPreviewColor.sunsetOrange.title, "暮霞橙")
        XCTAssertEqual(GlowPreviewColor.starSeaBlue.tintHex, "#3025FF")
        XCTAssertEqual(GlowPreviewColor.sunsetOrange.tintHex, "#F06139")
    }

    func test_preview_glow_accepts_orange_without_another_monitored_app() {
        let glow = TestScreenGlowPresenter()
        let state = AppState(
            preferencesStore: isolatedPreferencesStore(),
            screenGlowController: glow
        )

        state.previewGlow(for: .sunsetOrange)

        XCTAssertEqual(glow.events, [.preview])
    }

    func test_setting_glow_intensity_updates_an_active_preview() {
        let glow = TestScreenGlowPresenter()
        let state = AppState(
            preferencesStore: isolatedPreferencesStore(),
            soundEngine: TestSoundPlayer(),
            accessibilityProbe: TestAccessibilityProbe(),
            accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true),
            screenGlowController: glow
        )

        state.setGlowIntensity(0.2)

        XCTAssertEqual(state.preferences.glowIntensity, 0.2, accuracy: 0.0001)
        XCTAssertEqual(glow.updatedIntensities, [0.2])
    }

    func test_snapshot_does_not_glow_when_user_was_not_away() {
        let probe = TestAccessibilityProbe()
        let glow = TestScreenGlowPresenter()
        let state = AppState(
            preferencesStore: isolatedPreferencesStore(),
            soundEngine: TestSoundPlayer(),
            accessibilityProbe: probe,
            accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true),
            screenGlowController: glow
        )

        state.startMonitoringIfNeeded()
        probe.emit(WindowSnapshot(
            app: .codex,
            message: "The implementation is complete and all checks pass.",
            fingerprint: "codex-visible",
            userWasAway: false
        ))

        XCTAssertEqual(glow.events, [])
    }

    func test_disabled_alerts_mute_both_sound_and_glow() {
        let probe = TestAccessibilityProbe()
        let glow = TestScreenGlowPresenter()
        let sound = TestSoundPlayer()
        let state = AppState(
            preferencesStore: isolatedPreferencesStore { preferences in
                preferences.completionAlertsEnabled = false
            },
            soundEngine: sound,
            accessibilityProbe: probe,
            accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true),
            screenGlowController: glow
        )

        state.startMonitoringIfNeeded()
        probe.emit(WindowSnapshot(
            app: .codex,
            message: "The implementation is complete and all checks pass.",
            fingerprint: "codex-muted",
            userWasAway: true
        ))

        XCTAssertEqual(glow.events, [])
        XCTAssertEqual(sound.playedSoundIDs, [])
        XCTAssertEqual(state.recentActivity.first?.delivery, "未提醒（已完成提醒已关闭）")
    }

    func test_away_completion_plays_sound_and_glows_with_delivery_note() {
        let probe = TestAccessibilityProbe()
        let glow = TestScreenGlowPresenter()
        let sound = TestSoundPlayer()
        let state = AppState(
            preferencesStore: isolatedPreferencesStore(),
            soundEngine: sound,
            accessibilityProbe: probe,
            accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true),
            screenGlowController: glow
        )

        state.startMonitoringIfNeeded()
        probe.emit(WindowSnapshot(
            app: .codex,
            message: "The implementation is complete and all checks pass.",
            fingerprint: "codex-away",
            userWasAway: true
        ))

        XCTAssertEqual(glow.events, [.completion])
        XCTAssertEqual(sound.playedSoundIDs.count, 1)
        XCTAssertEqual(state.recentActivity.first?.delivery, "声音 + 闪光")
    }

    func test_per_app_sound_mode_plays_the_source_app_sound() {
        let probe = TestAccessibilityProbe()
        let sound = TestSoundPlayer()
        let state = AppState(
            preferencesStore: isolatedPreferencesStore { preferences in
                preferences.soundRoutingMode = .app
                preferences.setSoundID("moon-arc", for: .codex)
            },
            soundEngine: sound,
            accessibilityProbe: probe,
            accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true)
        )

        state.startMonitoringIfNeeded()
        probe.emit(WindowSnapshot(
            app: .codex,
            message: "The implementation is complete and all checks pass.",
            fingerprint: "codex-provider-sound",
            userWasAway: false
        ))

        probe.emit(WindowSnapshot(app: .codex, message: "需要批准本次操作", fingerprint: "codex-provider-attention",
                                  userWasAway: false, eventTypeHint: .attention))
        XCTAssertEqual(sound.playedSoundIDs, ["moon-arc", "crystal-attention"])
    }

    func test_setup_test_plays_the_selected_app_completion_sound_and_glow() {
        let sound = TestSoundPlayer()
        let glow = TestScreenGlowPresenter()
        let state = AppState(
            preferencesStore: isolatedPreferencesStore { preferences in
                preferences.soundRoutingMode = .app
                preferences.setSoundID("moon-arc", for: .codex)
            },
            soundEngine: sound,
            screenGlowController: glow
        )

        state.runSetupTest(for: .codex)

        XCTAssertEqual(sound.playedSoundIDs, ["moon-arc"])
        XCTAssertEqual(glow.events, [.completion])
        XCTAssertEqual(state.recentActivity.first?.sourceApp, .codex)
        XCTAssertEqual(state.recentActivity.first?.delivery, "提醒测试 · 声音 + 闪光")
    }

    func test_setup_test_includes_a_source_aware_banner_when_enabled() {
        let notifications = TestNotificationPresenter()
        let state = AppState(
            preferencesStore: isolatedPreferencesStore { preferences in
                preferences.notificationsEnabled = true
            },
            soundEngine: TestSoundPlayer(),
            screenGlowController: TestScreenGlowPresenter(),
            notificationPresenter: notifications
        )

        state.runSetupTest(for: .codex)

        XCTAssertEqual(notifications.presented.map(\.sourceApp), [.codex])
    }

    func test_login_item_failure_is_exposed_to_the_popover() {
        let loginItem = TestLoginItemController(error: LoginItemTestError.registrationFailed)
        let state = AppState(
            preferencesStore: isolatedPreferencesStore(),
            loginItemController: loginItem
        )

        state.setLaunchAtLogin(true)

        XCTAssertEqual(state.issue, .loginItem("The login item could not be updated."))
    }


    func testTurningMonitoringOffClearsActiveLightAndPermissionWarning() {
        let probe = TestAccessibilityProbe()
        let glow = TestScreenGlowPresenter()
        let state = AppState(preferencesStore: isolatedPreferencesStore(), soundEngine: TestSoundPlayer(),
                             accessibilityProbe: probe, accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: false),
                             screenGlowController: glow)
        state.startMonitoringIfNeeded()
        probe.emit(WindowSnapshot(app: .codex, message: "ok", fingerprint: "done",
                                  userWasAway: true, eventTypeHint: .completion))
        XCTAssertEqual(state.status, .permissionRequired)
        state.toggleWatching(.codex, enabled: false)
        XCTAssertEqual(state.status, .idle)
        XCTAssertEqual(glow.events, [.completion, .dismiss])
        XCTAssertTrue(probe.watchedApps.isEmpty)
    }

    func testUnifiedCuePickerAndPlaybackHonorLegacyRoutingWithoutResettingOtherChoice() {
        for mode in SoundRoutingMode.allCases {
            let store = isolatedPreferencesStore { value in
                value.soundRoutingMode = mode
                value.codexSoundID = "starlit-drop"
                value.completionSoundID = "breath-air"
                value.attentionSoundID = "gravity-attention"
            }
            let sound = TestSoundPlayer()
            let state = AppState(preferencesStore: store, soundEngine: sound, screenGlowController: TestScreenGlowPresenter())
            state.previewSound(for: .completion)
            state.setSound("moon-arc", for: .completion)
            state.previewSound(for: .completion)
            state.previewSound(for: .attention)
            XCTAssertEqual(sound.playedSoundIDs, [mode == .app ? "starlit-drop" : "breath-air", "moon-arc", "gravity-attention"])
            XCTAssertEqual(store.preferences.soundID(for: .codex, eventType: .completion), "moon-arc")
            XCTAssertEqual(store.preferences.soundRoutingMode, mode)
            XCTAssertEqual(mode == .app ? store.preferences.completionSoundID : store.preferences.codexSoundID,
                           mode == .app ? "breath-air" : "starlit-drop")
            state.setSound("crystal-attention", for: .completion)
            XCTAssertEqual(store.preferences.soundID(for: .codex, eventType: .completion), "moon-arc")
        }
    }

    func testNotificationsAndRecentItemsNeverContainTranscriptSnippets() {
        let notifications = TestNotificationPresenter()
        let probe = TestAccessibilityProbe()
        let state = AppState(preferencesStore: isolatedPreferencesStore { $0.notificationsEnabled = true },
                             soundEngine: TestSoundPlayer(), accessibilityProbe: probe,
                             accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true),
                             screenGlowController: TestScreenGlowPresenter(), notificationPresenter: notifications)
        state.startMonitoringIfNeeded()
        for kind in [NotificationEventType.completion, .attention] {
            probe.emit(WindowSnapshot(app: .codex, message: "PRIVATE_FIXTURE", fingerprint: kind.rawValue,
                                      userWasAway: true, eventTypeHint: kind))
        }
        XCTAssertEqual(state.recentActivity.count, 2)
        XCTAssertEqual(notifications.presented.count, 2)
        XCTAssertFalse(state.recentActivity.contains { $0.excerpt.contains("PRIVATE_FIXTURE") })
        XCTAssertFalse(notifications.presented.contains { $0.body.contains("PRIVATE_FIXTURE") })
    }

    func testDisabledAttentionDoesNotSetAPhantomAttentionState() {
        let probe = TestAccessibilityProbe()
        probe.statusToSend = (true, [.codex])
        let state = AppState(preferencesStore: isolatedPreferencesStore { $0.attentionAlertsEnabled = false },
                             soundEngine: TestSoundPlayer(), accessibilityProbe: probe,
                             accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true),
                             screenGlowController: TestScreenGlowPresenter())
        state.startMonitoringIfNeeded()
        probe.emit(WindowSnapshot(app: .codex, message: "approve", fingerprint: "approval",
                                  userWasAway: true, eventTypeHint: .attention))
        XCTAssertEqual(state.status, .watching)
    }

    func testDismissingBannerSettingClearsItsPermissionWarning() {
        let state = AppState(preferencesStore: isolatedPreferencesStore(),
                             notificationPresenter: TestNotificationPresenter(authorizationGranted: false))
        state.setNotificationsEnabled(true)
        XCTAssertEqual(state.issue, .notificationPermission)
        state.setNotificationsEnabled(false)
        XCTAssertNil(state.issue)
    }

    func testBannerOnlyDuringQuietHoursIsNotReportedAsGlow() {
        let probe = TestAccessibilityProbe()
        let notifications = TestNotificationPresenter()
        let sound = TestSoundPlayer()
        let glow = TestScreenGlowPresenter()
        let state = AppState(preferencesStore: isolatedPreferencesStore { value in
            value.notificationsEnabled = true
            value.quietHoursEnabled = true
            value.quietHoursMode = .soundOnly
            value.quietHoursEndHour = value.quietHoursStartHour
            value.screenGlowEnabled = false
        }, soundEngine: sound, accessibilityProbe: probe, accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true),
        screenGlowController: glow, notificationPresenter: notifications)
        state.startMonitoringIfNeeded()
        probe.emit(WindowSnapshot(app: .codex, message: "done", fingerprint: "done",
                                  userWasAway: true, eventTypeHint: .completion))
        XCTAssertEqual(notifications.presented.count, 1)
        XCTAssertTrue(sound.playedSoundIDs.isEmpty)
        XCTAssertTrue(glow.events.isEmpty)
        XCTAssertEqual(state.recentActivity.first?.delivery, "仅横幅（免打扰）")
    }

    // Real file stream + reader + probe + delivery. Only the physical devices
    // and desktop state are faked. Never access the tester's task history.
    func testLocalJournalCompletesOnceAndNeverReplaysCanceledOrDisabledTurns() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = folder.appendingPathComponent("sample.jsonl")
        let meta = #"{"type":"session_meta","payload":{"id":"\#(UUID().uuidString)","source":"vscode","originator":"Codex Desktop"}}"#
        try Data((meta + "\n").utf8).write(to: session)
        let file = try FileHandle(forWritingTo: session)
        defer { try? file.close() }
        try file.seekToEnd()
        let clock = ISO8601DateFormatter()
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func record(_ type: String, _ turn: UUID) throws {
            let line = #"{"timestamp":"\#(clock.string(from: Date()))","type":"event_msg","payload":{"type":"\#(type)","turn_id":"\#(turn.uuidString)","last_agent_message":"PRIVATE"}}"#
            try file.write(contentsOf: Data((line + "\n").utf8))
        }
        try record("task_complete", UUID())
        let probe = AccessibilityProbe(completionJournal: .init(root: folder), isTrusted: { false },
                                       desktopRunning: { true }, desktopAway: { true })
        defer { probe.stop() }
        let sound = TestSoundPlayer()
        let light = TestScreenGlowPresenter()
        let state = AppState(preferencesStore: isolatedPreferencesStore(), activityStore: ActivityStore(defaults: isolatedDefaults()),
                             soundEngine: sound, accessibilityProbe: probe,
                             accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: false),
                             screenGlowController: light, loginItemController: TestLoginItemController())
        state.startMonitoringIfNeeded()
        XCTAssertTrue(state.watchesLocalTasks)
        XCTAssertEqual(state.status, .permissionRequired)
        try await Task.sleep(for: .milliseconds(20))
        let canceled = UUID(), first = UUID(), second = UUID()
        try record("task_started", canceled)
        try record("turn_aborted", canceled)
        try record("task_complete", canceled)
        try record("task_started", first)
        try record("task_complete", first)
        try record("task_complete", first)
        try record("task_complete", second)
        for _ in 0..<100 where sound.playedSoundIDs.count < 2 {
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTAssertEqual(sound.playedSoundIDs, Array(repeating: state.soundID(for: .completion), count: 2))
        XCTAssertEqual(light.events, [.completion, .completion])
        XCTAssertEqual(state.recentActivity.count, 2)
        XCTAssertFalse(state.recentActivity.contains { $0.excerpt.contains("PRIVATE") })
        state.toggleWatching(.codex, enabled: false)
        XCTAssertFalse(probe.usesLocalCompletions)
        try record("task_complete", UUID())
        state.toggleWatching(.codex, enabled: true)
        try await Task.sleep(for: .milliseconds(30))
        try record("task_complete", UUID())
        for _ in 0..<100 where sound.playedSoundIDs.count < 3 {
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTAssertEqual(sound.playedSoundIDs.count, 3)
        XCTAssertEqual(light.events, [.completion, .completion, .dismiss, .completion])
    }

    func testQueuedAccessibilityEventsCannotReviveAStoppedProbe() async throws {
        let absent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let probe = AccessibilityProbe(completionJournal: .init(root: absent), isTrusted: { false })
        defer { probe.stop() }
        var callbacks = 0
        probe.start(watching: [.codex], snapshotHandler: { _ in XCTFail() }, statusHandler: { _, _ in callbacks += 1 })
        XCTAssertFalse(probe.usesLocalCompletions)
        probe.stop()
        probe.scheduleCoalescedTick(force: true)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(callbacks, 1)
    }

    func testFirstRunFindsSessionDirectoryCreatedAfterLaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let probe = AccessibilityProbe(completionJournal: .init(root: folder), isTrusted: { false },
                                       desktopRunning: { true }, desktopAway: { false })
        defer { probe.stop() }
        var received = [WindowSnapshot]()
        probe.start(watching: [.codex], snapshotHandler: { received.append($0) }, statusHandler: { _, _ in })
        XCTAssertFalse(probe.usesLocalCompletions)
        try await Task.sleep(for: .milliseconds(40))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let meta = #"{"type":"session_meta","payload":{"id":"\#(UUID().uuidString)","source":"vscode","originator":"Codex Desktop"}}"#
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let task = #"{"timestamp":"\#(stamp.string(from: Date()))","type":"event_msg","payload":{"type":"task_complete","turn_id":"\#(UUID().uuidString)"}}"#
        try Data((meta + "\n" + task + "\n").utf8).write(to: folder.appendingPathComponent("active.jsonl"))
        probe.scheduleCoalescedTick(force: true)
        for _ in 0..<80 where received.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(probe.usesLocalCompletions)
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?.userWasAway, false)
    }

    func testPlaybackFailureKeepsVisualAlertAndDoesNotReportSuccess() throws {
        let probe = TestAccessibilityProbe()
        let sound = TestSoundPlayer()
        sound.shouldStart = false
        let glow = TestScreenGlowPresenter()
        let state = AppState(preferencesStore: isolatedPreferencesStore(), soundEngine: sound,
                             accessibilityProbe: probe, accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true),
                             screenGlowController: glow)
        state.startMonitoringIfNeeded()
        probe.emit(WindowSnapshot(app: .codex, message: "done", fingerprint: "failed-sound", userWasAway: true,
                                  eventTypeHint: .completion))
        XCTAssertEqual(glow.events, [.completion])
        XCTAssertEqual(state.recentActivity.first?.delivery, "提示音播放失败 + 闪光")
        XCTAssertNotNil(state.issue)
        state.runSetupTest(for: .codex)
        XCTAssertEqual(state.recentActivity.first?.delivery, "提醒测试 · 提示音播放失败 + 闪光")
        sound.shouldStart = true
        state.previewSound(for: .completion)
        XCTAssertNil(state.issue)
    }

    func testDeniedNotificationsAreNotCountedAsDelivered() {
        let probe = TestAccessibilityProbe()
        let notifications = TestNotificationPresenter(authorizationGranted: false)
        let state = AppState(preferencesStore: isolatedPreferencesStore { $0.notificationsEnabled = true },
                             soundEngine: TestSoundPlayer(), accessibilityProbe: probe,
                             accessibilityAuthorizer: TestAccessibilityAuthorizer(isTrusted: true),
                             screenGlowController: TestScreenGlowPresenter(), notificationPresenter: notifications)
        state.startMonitoringIfNeeded()
        probe.emit(WindowSnapshot(app: .codex, message: "done", fingerprint: "denied", userWasAway: true,
                                  eventTypeHint: .completion))
        XCTAssertEqual(state.recentActivity.first?.delivery, "声音 + 闪光")
        state.runSetupTest(for: .codex)
        XCTAssertEqual(state.recentActivity.first?.delivery, "提醒测试 · 声音 + 闪光")
        XCTAssertTrue(notifications.presented.isEmpty)
        XCTAssertTrue(state.preferences.notificationsEnabled)
    }

    private func isolatedDefaults() -> UserDefaults {
        let name = "Chime4BreakfastTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func isolatedPreferencesStore(mutate: (inout UserPreferences) -> Void = { _ in }) -> PreferencesStore {
        let store = PreferencesStore(defaults: isolatedDefaults())
        var preferences = UserPreferences.defaultValue
        mutate(&preferences)
        store.preferences = preferences
        return store
    }
}

private enum LoginItemTestError: LocalizedError {
    case registrationFailed

    var errorDescription: String? { "The login item could not be updated." }
}

@MainActor
private final class TestAccessibilityProbe: AccessibilityProbing {
    var statusToSend: (Bool, Set<TargetApp>)?
    private(set) var watchedApps: [TargetApp] = []
    private var snapshotHandler: AccessibilitySnapshotHandler?
    private var statusHandler: AccessibilityStatusHandler?

    func start(
        watching apps: [TargetApp],
        snapshotHandler: @escaping AccessibilitySnapshotHandler,
        statusHandler: @escaping AccessibilityStatusHandler
    ) {
        watchedApps = apps
        self.snapshotHandler = snapshotHandler
        self.statusHandler = statusHandler
        emitStatus()
    }

    func emitStatus() {
        if let statusToSend {
            statusHandler?(statusToSend.0, statusToSend.1)
        }
    }

    func stop() { watchedApps = [] }


    func emit(_ snapshot: WindowSnapshot) {
        snapshotHandler?(snapshot)
    }
}

@MainActor
private final class TestLoginItemController: LoginItemControlling {
    private let error: Error?

    init(error: Error? = nil) {
        self.error = error
    }

    func isEnabled() -> Bool { false }

    func setEnabled(_ enabled: Bool) throws {
        if let error {
            throw error
        }
    }
}

@MainActor
private final class TestAccessibilityAuthorizer: AccessibilityAuthorizing {
    private let isTrustedValue: Bool

    init(isTrusted: Bool) {
        self.isTrustedValue = isTrusted
    }

    func isTrusted() -> Bool {
        isTrustedValue
    }
}

@MainActor
private final class TestSoundPlayer: SoundPlaying {
    private(set) var playedSoundIDs: [String] = []
    var shouldStart = true

    @discardableResult
    func play(soundID: String) -> Bool {
        playedSoundIDs.append(soundID)
        return shouldStart
    }
}

@MainActor
private final class TestScreenGlowPresenter: ScreenGlowPresenting {
    enum Event: Equatable {
        case completion
        case attention
        case preview
        case dismissAttention
        case dismiss
    }

    private(set) var events: [Event] = []
    private(set) var updatedIntensities: [Double] = []
    private(set) var attentionColors: [Color] = []

    func flashCompletion(color: Color, intensity: Double) {
        events.append(.completion)
    }

    func showAttention(color: Color, intensity: Double) {
        events.append(.attention)
        attentionColors.append(color)
    }

    func preview(color: Color, intensity: Double) {
        events.append(.preview)
    }

    func updatePreview(intensity: Double) {
        updatedIntensities.append(intensity)
    }

    func dismiss() {
        events.append(.dismiss)
    }

    func dismissAttention() {
        events.append(.dismissAttention)
    }
}

@MainActor
private final class TestNotificationPresenter: NotificationPresenting {
    private let authorizationGranted: Bool
    private(set) var authorizationRequestCount = 0
    private(set) var presented: [(title: String, body: String, sourceApp: TargetApp)] = []

    init(authorizationGranted: Bool = true) {
        self.authorizationGranted = authorizationGranted
    }

    func requestAuthorizationIfNeeded() {
        authorizationRequestCount += 1
    }

    func requestAuthorizationIfNeeded(onResult: @escaping @MainActor @Sendable (Bool) -> Void) {
        authorizationRequestCount += 1
        onResult(authorizationGranted)
    }

    func present(title: String, body: String, sourceApp: TargetApp) {
        presented.append((title, body, sourceApp))
    }
}
