import AppKit
import Combine
import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    enum Status: Equatable {
        case idle
        case watching
        case paused
        case attention
        case permissionRequired
        case error
    }

    @Published var status: Status = .idle
    @Published private(set) var preferences: UserPreferences {
        didSet {
            if preferences != oldValue { preferencesStore.preferences = preferences }
        }
    }
    @Published private(set) var watchesLocalTasks = false
    @Published private(set) var recentActivity: [ActivityItem] = []
    @Published private(set) var runningApps: Set<TargetApp> = []
    @Published private(set) var launchAtLoginEnabled: Bool = false
    @Published private(set) var issue: AppIssue?

    private let preferencesStore: PreferencesStore
    private let activityStore: ActivityStore
    private let soundEngine: any SoundPlaying
    private let appObserver: AppObserver
    private let accessibilityProbe: any AccessibilityProbing
    private let accessibilityAuthorizer: any AccessibilityAuthorizing
    private let screenGlowController: any ScreenGlowPresenting
    private let loginItemController: any LoginItemControlling
    private let notificationPresenter: any NotificationPresenting
    private var appColorCache: [TargetApp: Color] = [:]
    private var cancellables: Set<AnyCancellable> = []
    private var notificationPermissionDenied = false
    private var canSendBanners: Bool { preferences.notificationsEnabled && !notificationPermissionDenied }
    private var attentionResetTask: Task<Void, Never>?

    init(
        preferencesStore: PreferencesStore = PreferencesStore(),
        activityStore: ActivityStore = ActivityStore(),
        soundEngine: any SoundPlaying = SoundEngine(),
        appObserver: AppObserver = AppObserver(),
        accessibilityProbe: any AccessibilityProbing = AccessibilityProbe(),
        accessibilityAuthorizer: any AccessibilityAuthorizing = AccessibilityAuthorizer(),
        screenGlowController: any ScreenGlowPresenting = ScreenGlowController(),
        loginItemController: any LoginItemControlling = LoginItemController(),
        notificationPresenter: any NotificationPresenting = NotificationPresenter()
    ) {
        self.preferencesStore = preferencesStore
        self.activityStore = activityStore
        self.soundEngine = soundEngine
        self.appObserver = appObserver
        self.accessibilityProbe = accessibilityProbe
        self.accessibilityAuthorizer = accessibilityAuthorizer
        self.screenGlowController = screenGlowController
        self.loginItemController = loginItemController
        self.notificationPresenter = notificationPresenter
        self.preferences = preferencesStore.preferences
        self.recentActivity = activityStore.items
        self.launchAtLoginEnabled = loginItemController.isEnabled()
        if preferences.notificationsEnabled {
            requestNotificationPermission()
        }

        activityStore.$items
            .sink { [weak self] in self?.recentActivity = $0 }
            .store(in: &cancellables)
    }

    var menuBarSymbolName: String {
        switch status {
        case .idle:
            "bell"
        case .watching:
            "waveform"
        case .paused:
            "pause.circle.fill"
        case .attention:
            "bell.badge.fill"
        case .permissionRequired:
            "hand.raised.fill"
        case .error:
            "exclamationmark.triangle.fill"
        }
    }

    var statusTitle: String {
        switch status {
        case .idle:
            L10n.text("Idle")
        case .watching:
            runningApps.isEmpty ? L10n.text("Waiting for Codex") : L10n.text("Watching")
        case .paused:
            L10n.text("Paused")
        case .attention:
            L10n.text("Attention needed")
        case .permissionRequired:
            L10n.text("Accessibility required")
        case .error:
            L10n.text("Watcher error")
        }
    }

    var statusDetail: String {
        switch status {
        case .idle:
            return L10n.text("Enable Codex monitoring to start receiving alerts.")
        case .watching:
            let activeAppNames = runningApps.map(\.displayName).sorted()
            guard !activeAppNames.isEmpty else {
                return L10n.text("Waiting for Codex to be open.")
            }

            return L10n.format("Watching %@ for finished responses.", formattedAppList(activeAppNames))
        case .paused:
            return L10n.text("Monitoring is paused until you resume it.")
        case .attention:
            return L10n.text("The latest assistant response likely needs your input.")
        case .permissionRequired:
            return L10n.text("Grant Accessibility access so CodeX Status can inspect Codex.")
        case .error:
            return L10n.text("The watcher hit an unexpected error. Restart the app and try again.")
        }
    }

    func startMonitoringIfNeeded() {
        restartMonitoring()
    }

    func restartMonitoring() {
        guard status != .paused else { return }
        let trusted = accessibilityAuthorizer.isTrusted()
        let watchedApps = TargetApp.allCases.filter { preferences.isWatching($0) }
        guard !watchedApps.isEmpty else {
            cancelAttentionReset()
            accessibilityProbe.stop()
            watchesLocalTasks = false
            runningApps = []
            status = .idle
            return
        }

        if !trusted {
            status = .permissionRequired
        }

        accessibilityProbe.start(
            watching: watchedApps,
            snapshotHandler: { [weak self] snapshot in
                self?.handle(snapshot: snapshot)
            },
            statusHandler: { [weak self] permissionGranted, runningApps in
                self?.handleStatus(permissionGranted: permissionGranted, runningApps: runningApps)
            }
        )
    }

    func toggleWatching(_ targetApp: TargetApp, enabled: Bool) {
        if !enabled && status != .paused { screenGlowController.dismiss() }
        preferences.setWatching(targetApp, enabled: enabled)
        restartMonitoring()
    }

    // The UI has one pair of cues. Read and edit the active legacy slot so
    // a user can roll back without losing either saved completion choice.
    func soundID(for type: NotificationEventType) -> String {
        preferences.soundID(for: .codex, eventType: type)
    }

    func setSound(_ soundID: String, for type: NotificationEventType) {
        guard SoundOption.options(for: type).contains(where: { $0.id == soundID }) else { return }
        if type == .completion && preferences.soundRoutingMode == .app {
            preferences.setSoundID(soundID, for: .codex)
        } else {
            preferences.setSoundID(soundID, for: type)
        }
    }

    func setAlertsEnabled(_ enabled: Bool, for eventType: NotificationEventType) {
        preferences.setAlertsEnabled(enabled, for: eventType)
        if !enabled && eventType == .attention { acknowledgeAttention() }
    }

    func setQuietHoursEnabled(_ enabled: Bool) {
        preferences.quietHoursEnabled = enabled
    }

    func setQuietHoursStart(hour: Int) {
        guard (0..<24).contains(hour) else { return }
        preferences.quietHoursStartHour = hour
    }

    func setQuietHoursEnd(hour: Int) {
        guard (0..<24).contains(hour) else { return }
        preferences.quietHoursEndHour = hour
    }

    func setQuietHoursMode(_ mode: QuietHoursMode) {
        preferences.quietHoursMode = mode
    }

    func setScreenGlowEnabled(_ enabled: Bool) {
        preferences.screenGlowEnabled = enabled
        if !enabled { screenGlowController.dismiss() }
    }

    func setNotificationsEnabled(_ enabled: Bool) {
        preferences.notificationsEnabled = enabled
        if enabled {
            requestNotificationPermission()
        } else if issue == .notificationPermission {
            issue = nil
        }
    }

    var showsFallbackPhrases: Bool {
        (!watchesLocalTasks && preferences.watchCodex && status != .permissionRequired) || !preferences.customAttentionPhrases.isEmpty
    }

    func addAttentionPhrase(_ phrase: String) {
        let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !preferences.customAttentionPhrases.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { return }
        preferences.customAttentionPhrases.append(trimmed)
    }

    func removeAttentionPhrase(_ phrase: String) {
        preferences.customAttentionPhrases.removeAll { $0 == phrase }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try loginItemController.setEnabled(enabled)
            if case .loginItem = issue { issue = nil }
        } catch {
            issue = .loginItem(error.localizedDescription)
        }
        launchAtLoginEnabled = loginItemController.isEnabled()
    }

    func dismissIssue() {
        issue = nil
    }

    func clearRecentActivity() {
        activityStore.clear()
    }

    func previewSound(for eventType: NotificationEventType) {
        playCue(for: eventType)
    }

    @discardableResult
    private func playCue(for eventType: NotificationEventType) -> Bool {
        let started = soundEngine.play(soundID: soundID(for: eventType))
        if !started && issue == nil { issue = .playback }
        if started && issue == .playback { issue = nil }
        return started
    }

    func setGlowIntensity(_ intensity: Double) {
        let next = GlowConfiguration(intensity: intensity).intensity
        guard next != preferences.glowIntensity else { return }
        preferences.glowIntensity = next
        screenGlowController.updatePreview(intensity: next)
    }

    func previewGlow() {
        previewGlow(for: .starSeaBlue)
    }

    func previewGlow(for color: GlowPreviewColor) {
        let tint = color == .starSeaBlue ? appGlowColor(for: .codex) : Color(hex: color.tintHex) ?? .orange
        screenGlowController.preview(color: tint, intensity: preferences.glowIntensity)
    }


    func runSetupTest(for app: TargetApp) {
        let eventType: NotificationEventType = .completion
        var channels = [playCue(for: eventType) ? L10n.text("Sound") : L10n.text("Playback failed")]

        if preferences.screenGlowEnabled {
            screenGlowController.flashCompletion(color: appGlowColor(for: app), intensity: preferences.glowIntensity)
            channels.append(L10n.text("glow"))
        }

        if canSendBanners {
            notificationPresenter.present(
                title: L10n.format("%@ · Setup test", app.displayName),
                body: L10n.text("This is a test completion alert from CodeX Status."),
                sourceApp: app
            )
            channels.append(L10n.text("banner"))
        }

        activityStore.append(ActivityItem(
            id: UUID(),
            sourceApp: app,
            eventType: eventType,
            timestamp: Date(),
            excerpt: L10n.format("Setup test: %@ completion cue.", app.displayName),
            fingerprint: "setup-test-\(app.rawValue)-\(UUID().uuidString)",
            delivery: L10n.format("Setup test · %@", channels.joined(separator: " + "))
        ))
    }

    func pauseWatching() {
        status = .paused
        cancelAttentionReset()
        accessibilityProbe.stop()
        watchesLocalTasks = false
        screenGlowController.dismiss()
        runningApps = []
    }

    func resumeWatching() {
        status = .idle
        restartMonitoring()
    }

    func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }

        NSWorkspace.shared.open(url)
    }

    func acknowledgeAttention() {
        guard status == .attention else { return }
        cancelAttentionReset()
        screenGlowController.dismissAttention()
        status = .watching
    }

    /// Retain Codex's existing icon-derived tint and fallback.
    /// Computed once per app and cached.
    private func appGlowColor(for app: TargetApp) -> Color {
        if let cached = appColorCache[app] { return cached }
        let fallbackHex = GlowPreviewColor.starSeaBlue.tintHex
        let color = Self.iconColor(forBundleID: app.bundleIdentifier) ?? Color(hex: fallbackHex) ?? .orange
        appColorCache[app] = color
        return color
    }

    private static func iconColor(forBundleID bundleID: String) -> Color? {
        guard let icon = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.icon else {
            return nil
        }

        let size = 24
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()

        // Pick the most vivid (saturation × brightness) opaque pixel - that's the
        // brand accent rather than the background.
        var best = -1.0
        var rgb = (0.0, 0.0, 0.0)
        for x in 0..<size {
            for y in 0..<size {
                guard let pixel = rep.colorAt(x: x, y: y), pixel.alphaComponent > 0.6 else { continue }
                let r = pixel.redComponent, g = pixel.greenComponent, b = pixel.blueComponent
                let vivid = Double((max(r, g, b) - min(r, g, b)) * max(r, g, b))
                if vivid > best {
                    best = vivid
                    rgb = (Double(r), Double(g), Double(b))
                }
            }
        }

        guard best >= 0 else { return nil }
        return Color(.sRGB, red: rgb.0, green: rgb.1, blue: rgb.2, opacity: 1)
    }

    private func handle(snapshot: WindowSnapshot) {
        guard status != .paused, preferences.isWatching(snapshot.app) else { return }
        guard let observedEvent = appObserver.process(snapshot, extraPhrases: preferences.customAttentionPhrases) else { return }

        let quietHoursActive = preferences.quietHoursContains(Date())
        let eventEnabled = preferences.alertsEnabled(for: observedEvent.eventType)
        let away = snapshot.userWasAway
        let quietHours: DeliveryPolicy.QuietHours
        if quietHoursActive {
            quietHours = preferences.quietHoursMode == .soundOnly ? .soundOnly : .allSignals
        } else {
            quietHours = .off
        }
        let output = DeliveryPolicy.decide(
            eventEnabled: eventEnabled,
            isAway: away,
            glowEnabled: preferences.screenGlowEnabled,
            bannersEnabled: canSendBanners,
            quietHours: quietHours
        )
        let started = output.playsSound && playCue(for: observedEvent.eventType)
        let delivery = deliveryDescription(
            eventType: observedEvent.eventType,
            playbackFailed: output.playsSound && !started,
            eventEnabled: eventEnabled,
            isAway: away,
            quietHours: quietHours,
            output: output
        )

        DetectionLog.write("delivery type=\(observedEvent.eventType.rawValue) sound=\(started) glow=\(output.showsGlow) away=\(away)")

        let item = ActivityItem(
            id: UUID(),
            sourceApp: observedEvent.sourceApp,
            eventType: observedEvent.eventType,
            timestamp: Date(),
            excerpt: observedEvent.eventType.notificationBody,
            fingerprint: observedEvent.fingerprint,
            delivery: delivery
        )

        activityStore.append(item)
        chimeDebugLog(
            "EVENT \(observedEvent.eventType.rawValue) src=\(observedEvent.sourceApp.rawValue) away=\(away) → \(delivery)"
        )

        if output.showsBanner {
            notificationPresenter.present(
                title: "\(observedEvent.sourceApp.displayName) · \(observedEvent.eventType.title)",
                body: item.excerpt,
                sourceApp: observedEvent.sourceApp
            )
        }

        if output.showsGlow {
            switch observedEvent.eventType {
            case .completion:
                screenGlowController.flashCompletion(color: appGlowColor(for: observedEvent.sourceApp), intensity: preferences.glowIntensity)
            case .attention:
                // Approval and answer requests share an event color, independent
                // of the source app's icon and the selected preview color.
                let orange = Color(hex: GlowPreviewColor.sunsetOrange.tintHex) ?? .orange
                screenGlowController.showAttention(color: orange, intensity: preferences.glowIntensity)
            }
        }

        // Local completion metadata can arrive without Accessibility permission.
        // It must never clear that warning or mark a muted alert as pending.
        guard status != .permissionRequired, eventEnabled, output != .muted else { return }
        switch observedEvent.eventType {
        case .completion:
            if status != .attention && status != .watching { status = .watching }
        case .attention:
            status = .attention
            scheduleAttentionReset()
        }
    }

    private func deliveryDescription(
        eventType: NotificationEventType,
        playbackFailed: Bool,
        eventEnabled: Bool,
        isAway: Bool,
        quietHours: DeliveryPolicy.QuietHours,
        output: DeliveryPolicy
    ) -> String {
        guard eventEnabled else {
            return L10n.format("Muted (%@ alerts are off)", eventType.title.lowercased())
        }

        if playbackFailed {
            var channels = [L10n.text("Playback failed")]
            if output.showsGlow { channels.append(L10n.text("glow")) }
            if output.showsBanner { channels.append(L10n.text("banner")) }
            return channels.joined(separator: " + ")
        }
        switch quietHours {
        case .allSignals:
            return L10n.text("Muted (quiet hours)")
        case .soundOnly:
            if output.showsBanner {
                return output.showsGlow ? L10n.text("Glow + banner (quiet hours)") : L10n.text("Banner only (quiet hours)")
            }
            return output.showsGlow ? L10n.text("Glow only (quiet hours)") : L10n.text("Muted (quiet hours)")
        case .off:
            if output.showsBanner {
                return output.showsGlow ? L10n.text("Sound + glow + banner") : L10n.text("Sound + banner")
            }
            if output.showsGlow {
                return L10n.text("Sound + glow")
            }
            return isAway ? L10n.text("Sound only (glow is off)") : L10n.text("Sound only (you were in the app)")
        }
    }

    private func handleStatus(permissionGranted: Bool, runningApps: Set<TargetApp>) {
        guard status != .paused, preferences.isWatching(.codex) else { return }
        let local = accessibilityProbe.usesLocalCompletions
        if watchesLocalTasks != local { watchesLocalTasks = local }
        if self.runningApps != runningApps {
            self.runningApps = runningApps
        }

        if permissionGranted && status == .attention { return }
        let nextStatus: Status = permissionGranted ? .watching : .permissionRequired
        guard nextStatus != status else { return }
        if !permissionGranted { cancelAttentionReset() }
        status = nextStatus
    }

    func refreshBannerAccessIfNeeded() {
        if preferences.notificationsEnabled && notificationPermissionDenied {
            requestNotificationPermission()
        }
    }

    private func requestNotificationPermission() {
        notificationPresenter.requestAuthorizationIfNeeded { [weak self] granted in
            guard let self, self.preferences.notificationsEnabled else { return }
            self.notificationPermissionDenied = !granted
            if !granted {
                self.issue = .notificationPermission
            } else if self.issue == .notificationPermission {
                self.issue = nil
            }
        }
    }

    private func cancelAttentionReset() {
        attentionResetTask?.cancel()
        attentionResetTask = nil
    }

    private func scheduleAttentionReset() {
        cancelAttentionReset()
        attentionResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(90))
            // Cancellation wakes the previous timer while a newer approval may already be active.
            guard !Task.isCancelled, let self else { return }
            self.attentionResetTask = nil
            self.acknowledgeAttention()
        }
    }

    private func formattedAppList(_ names: [String]) -> String {
        switch names.count {
        case 0:
            return ""
        case 1:
            return names[0]
        case 2:
            return L10n.format("%@ and %@", names[0], names[1])
        default:
            let leadingNames = names.dropLast().joined(separator: ", ")
            return L10n.format("%@, and %@", leadingNames, names[names.count - 1])
        }
    }
}
