import AppKit
import ApplicationServices
import CryptoKit
import Foundation

typealias AccessibilitySnapshotHandler = (WindowSnapshot) -> Void
typealias AccessibilityStatusHandler = (_ permissionGranted: Bool, _ runningApps: Set<TargetApp>) -> Void

func chimeDebugLog(_ message: @autoclosure () -> String) {
#if DEBUG
    guard ProcessInfo.processInfo.environment["CHIME_DEBUG_LOG"] == "1" else { return }

    NSLog("%@", message())
#endif
}

@MainActor
protocol AccessibilityProbing: AnyObject {
    var usesLocalCompletions: Bool { get }
    func start(
        watching apps: [TargetApp],
        snapshotHandler: @escaping AccessibilitySnapshotHandler,
        statusHandler: @escaping AccessibilityStatusHandler
    )
    func stop()
}

extension AccessibilityProbing {
    var usesLocalCompletions: Bool { false }
}

/// Bounded, per-window Accessibility scanning runs off the main thread.
enum AXScan {
    static let maxBudget = 40_000
    static let maxDepth = 70
    static let generationIndicatorAttributes = ["AXValue", "AXTitle", "AXDescription", "AXHelp", "AXIdentifier"]

    private final class AccessibilityConfigurationCache: @unchecked Sendable {
        let lock = NSLock()
        var configuredPIDs = Set<pid_t>()
    }

    private static let accessibilityConfigurationCache = AccessibilityConfigurationCache()

    /// Bounds every AX message this process sends. Electron apps can beachball
    /// while rendering a large response; without this, a single attribute read
    /// can hang for the 6-second system default and a full walk can stall the
    /// scanner for minutes - which reads as "the app randomly stopped working".
    static let configureGlobalTimeout: Void = {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.0)
    }()

    static func indicatesGenerating(_ strings: [String]) -> Bool {
        for raw in strings {
            if isGeneratingString(raw) {
                return true
            }
        }
        return false
    }

    static func isGeneratingString(_ raw: String) -> Bool {
        let s = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "…", with: "...")

        if [
            "停止", "停止生成", "停止响应", "停止回复", "停止输出",
            "思考中", "正在思考", "正在推理", "推理中", "正在响应", "正在生成", "生成中",
            "stop",
            "thinking",
            "thinking...",
            "reasoning",
            "reasoning...",
            "responding",
            "responding...",
            "generating",
            "generating..."
        ].contains(s) {
            return true
        }

        let status = s.replacingOccurrences(of: "...", with: "")
        if ["正在思考", "思考中", "正在推理", "正在生成", "生成中"].contains(status) { return true }
        return s.hasPrefix("stop response")
            || s.hasPrefix("stop generating")
            || s.hasPrefix("stop streaming")
    }

    static func configureElectronAccessibility(_ appElement: AXUIElement, pid: pid_t) {
        accessibilityConfigurationCache.lock.lock()
        let shouldConfigure = accessibilityConfigurationCache.configuredPIDs.insert(pid).inserted
        accessibilityConfigurationCache.lock.unlock()

        guard shouldConfigure else { return }
        AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }
}

@MainActor
final class AccessibilityProbe: AccessibilityProbing {
    private var timer: Timer?
    private var observers: [TargetApp: AXObserver] = [:]
    private var watchedApps: [TargetApp] = []
    private var observerPIDs: [TargetApp: pid_t] = [:]
    private var activationObserver: NSObjectProtocol?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var snapshotHandler: AccessibilitySnapshotHandler?
    private var statusHandler: AccessibilityStatusHandler?
    private var coalesceTask: Task<Void, Never>?
    private var lastEventScanAt: Date?
    private var lastIdleScanAt: [TargetApp: Date] = [:]
    private var windowLastScans: [TargetApp: [String: Date]] = [:]
    // Invalidate in-flight results on restart.
    private var extractingApps: [TargetApp: Date] = [:]
    private var scanSessions: [TargetApp: Int] = [:]
    private var activityToken: NSObjectProtocol?
    private var processEpochs = ProcessEpochs()
    private let finishDetector = FinishEdgeDetector()
    private let completionJournal: CodexCompletionJournal
    private let isTrusted: () -> Bool
    private let desktopRunning: () -> Bool
    private let desktopAway: () -> Bool

    init(completionJournal: CodexCompletionJournal = CodexCompletionJournal(),
         isTrusted: @escaping () -> Bool = { AXIsProcessTrusted() },
         desktopRunning: @escaping () -> Bool = { !TargetApp.codex.runningApplications.isEmpty },
         desktopAway: @escaping () -> Bool = {
             NSWorkspace.shared.frontmostApplication?.bundleIdentifier != TargetApp.codex.bundleIdentifier
                 || DesktopSessionState.isLocked
         }) {
        self.completionJournal = completionJournal
        self.isTrusted = isTrusted
        self.desktopRunning = desktopRunning
        self.desktopAway = desktopAway
    }

    private var journalPrimary = false
    var usesLocalCompletions: Bool { journalPrimary }
    private var monitoringStartedAt = Date.distantFuture
    private var journalEpoch = 0
    private struct LocalTurn {
        let started: Date
        var away: Bool
    }
    private var localTurns: [String: LocalTurn] = [:]
    private var desktopCompletions = DesktopCompletionTracker()
    private var pairedCompletions = CompletionPairing()
    private var localClosedTurns = Set<String>()

    /// How long an in-flight scan may run before we assume the target app hung
    /// an AX call and re-arm the scanner (stale results are discarded by the
    /// per-app session). Scans are wall-clock bounded to ~2.5 s, so this is a
    /// belt-and-braces guard against total silence.
    private let extractionStallLimit: TimeInterval = 15

    func start(
        watching apps: [TargetApp],
        snapshotHandler: @escaping AccessibilitySnapshotHandler,
        statusHandler: @escaping AccessibilityStatusHandler
    ) {
        stop()

        guard !apps.isEmpty else { return }
        watchedApps = apps
        finishDetector.reset(watching: apps)
        processEpochs.invalidateAll(apps)
        observerPIDs = [:]
        self.snapshotHandler = snapshotHandler
        self.statusHandler = statusHandler
        registerActivationObserver()
        registerLifecycleObservers()
        monitoringStartedAt = Date()
        chimeDebugLog("probe.start watching=[\(apps.map { $0.rawValue }.joined(separator: ","))]")

        tick(scanningAllApps: true)
    }

    /// Keep the process responsive while a response is generating or its Stop
    /// edge awaits confirmation. Idle monitoring uses the normal system budget.
    private func beginActivityIfNeeded() {
        guard activityToken == nil else { return }
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: L10n.text("Waiting for Codex")
        )
    }

    private func endActivityIfNeeded() {
        if let activityToken {
            ProcessInfo.processInfo.endActivity(activityToken)
            self.activityToken = nil
        }
    }

    private func updateActivityState() {
        let hasActiveDetection = !localTurns.isEmpty || desktopCompletions.isActive || watchedApps.contains { finishDetector.needsMessage(for: $0) }
        if MonitoringActivityPolicy.requiresAppNapExemption(hasActiveDetection: hasActiveDetection) {
            beginActivityIfNeeded()
        } else {
            endActivityIfNeeded()
        }
    }

    func stop() {
        journalEpoch += 1
        watchedApps.removeAll()
        snapshotHandler = nil
        statusHandler = nil
        completionJournal.stop()
        journalPrimary = false
        localTurns.removeAll()
        localClosedTurns.removeAll()
        desktopCompletions = DesktopCompletionTracker()
        pairedCompletions = CompletionPairing()
        invalidateInFlightScans()
        timer?.invalidate()
        timer = nil
        coalesceTask?.cancel()
        coalesceTask = nil
        lastEventScanAt = nil
        lastIdleScanAt.removeAll()
        endActivityIfNeeded()
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        for observer in lifecycleObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        lifecycleObservers.removeAll()
        let runLoop = CFRunLoopGetMain()
        for observer in observers.values {
            CFRunLoopRemoveSource(runLoop, AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observers.removeAll()
        observerPIDs.removeAll()
    }

    private func registerActivationObserver() {
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            Task { @MainActor in self?.handleActivation(activatedBundleID: bundleID) }
        }
    }

    private func registerLifecycleObservers() {
        let notificationCenter = NSWorkspace.shared.notificationCenter
        // Only true system sleep/wake resets detector state. Display wake
        // (screensDidWake) fires during ordinary use - e.g. an external monitor
        // waking - and resetting there silently drops in-flight finishes.
        let notifications: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.didWakeNotification
        ]

        lifecycleObservers = notifications.map { notificationName in
            notificationCenter.addObserver(
                forName: notificationName,
                object: nil,
                queue: .main
            ) { [weak self] note in
                let name = note.name
                Task { @MainActor in
                    self?.handleWorkspaceLifecycleEvent(name: name)
                }
            }
        }
    }

    private func handleWorkspaceLifecycleEvent(name: Notification.Name) {
        if name == NSWorkspace.willSleepNotification {
            for key in localTurns.keys { localTurns[key]?.away = true }
            desktopCompletions.noteAway()
        }
        invalidateInFlightScans()
        coalesceTask?.cancel()
        coalesceTask = nil
        lastIdleScanAt.removeAll()
        finishDetector.reset(watching: watchedApps)
        desktopCompletions = DesktopCompletionTracker()
        processEpochs.invalidateAll(watchedApps)
        endActivityIfNeeded()
        chimeDebugLog("probe.reset reason=\(name.rawValue)")
    }

    private func invalidateInFlightScans() {
        for app in TargetApp.allCases {
            scanSessions[app, default: 0] += 1
        }
        extractingApps.removeAll()
        windowLastScans.removeAll()
    }

    /// Event-driven away detection: the instant the user switches to another app
    /// while a watched app is generating, remember they stepped away - even if
    /// they switch back before it finishes.
    private func handleActivation(activatedBundleID: String?) {
        finishDetector.noteActivation(bundleIdentifier: activatedBundleID)
        if activatedBundleID != TargetApp.codex.bundleIdentifier {
            for key in localTurns.keys { localTurns[key]?.away = true }
            desktopCompletions.noteAway()
        }
        scheduleCoalescedTick()
    }

    // A fresh install may start before Codex creates its first session folder.
    // Keep the AX fallback until the journal actually becomes readable.
    private func connectJournalIfNeeded() {
        guard !journalPrimary, watchedApps.contains(.codex) else { return }
        let epoch = journalEpoch
        journalPrimary = completionJournal.start(since: monitoringStartedAt) { [weak self] events in
            Task { @MainActor [weak self] in
                guard let self, self.journalEpoch == epoch else { return }
                for event in events { self.handleLocalEvent(event) }
            }
        }
        if journalPrimary {
            invalidateInFlightScans()
            finishDetector.reset(watching: watchedApps)
            DetectionLog.write("local-completion source=desktop-journal enabled=true")
        }
    }

    private func handleLocalEvent(_ event: CodexJournalEvent) {
        guard journalPrimary, watchedApps.contains(.codex), desktopRunning(),
              !localClosedTurns.contains(event.turnKey) else { return }
        switch event.kind {
        case .started:
            guard event.isFresh(at: Date()) else { return }
            if localTurns.count >= 64, let first = localTurns.keys.first { localTurns[first] = nil }
            localTurns[event.turnKey] = LocalTurn(started: event.timestamp, away: desktopAway())
        case .aborted:
            closeLocalTurn(event.turnKey)
            localTurns[event.turnKey] = nil
        case .completed:
            closeLocalTurn(event.turnKey)
            let turn = localTurns.removeValue(forKey: event.turnKey)
            let away = turn?.away == true || desktopAway()
            if event.isFresh(at: Date()) && pairedCompletions.admit(.journal, started: turn?.started, ended: event.timestamp) {
                DetectionLog.write("local-completion received=true away=\(away)")
                snapshotHandler?(WindowSnapshot(app: .codex,
                    message: L10n.text("Response finished; no text was extracted."),
                    fingerprint: "codex-local:" + event.turnKey, userWasAway: away, eventTypeHint: .completion))
            } else { DetectionLog.write("local-completion stale-or-paired=true") }
        }
        updateActivityState()
    }

    private func closeLocalTurn(_ key: String) {
        localClosedTurns.insert(key)
        if localClosedTurns.count > 512, let other = localClosedTurns.first(where: { $0 != key }) { localClosedTurns.remove(other) }
    }

    /// Collapses Accessibility notifications into a low-rate idle wake-up, then
    /// returns to a fast cadence only after a real generation edge is observed.
    func scheduleCoalescedTick(force: Bool = false, scanningAllApps: Bool = true) {
        guard !watchedApps.isEmpty, coalesceTask == nil else { return }
        let hasActiveFinishEdge = watchedApps.contains { finishDetector.needsMessage(for: $0) }
        let now = Date()
        let cooldown = MonitoringScanPolicy.eventCooldown(hasActiveFinishEdge: hasActiveFinishEdge)
        let delay = force ? 0.3 : max(0.1, cooldown - now.timeIntervalSince(lastEventScanAt ?? .distantPast))
        lastEventScanAt = now

        coalesceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.coalesceTask = nil
            self.tick(scanningAllApps: scanningAllApps)
        }
    }

    private func tick(scanningAllApps: Bool = false) {
        guard !watchedApps.isEmpty else { return }
        defer { scheduleNextPoll() }

        connectJournalIfNeeded()
        let trusted = isTrusted()
        guard trusted else {
            desktopCompletions = DesktopCompletionTracker()
            if !localTurns.isEmpty, !desktopRunning() { localTurns.removeAll() }
            updateActivityState()
            chimeDebugLog("tick trusted=false (no Accessibility permission)")
            statusHandler?(false, [])
            return
        }

        let running = Set(watchedApps.filter { !$0.runningApplications.isEmpty })
        statusHandler?(true, running)
        DetectionLog.write("tick trusted=true codex=\(running.contains(.codex)) event=\(scanningAllApps)")

        for app in Set(watchedApps).subtracting(running) {
            if app == .codex {
                localTurns.removeAll()
                desktopCompletions = DesktopCompletionTracker()
                pairedCompletions = CompletionPairing()
            }
            finishDetector.reset(app: app)
            processEpochs.invalidate(app: app)
            lastIdleScanAt[app] = nil
            windowLastScans[app] = nil
            removeObserver(for: app)
        }
        updateActivityState()

        for app in watchedApps {
            guard running.contains(app), let runningApp = app.runningApplications.first else { continue }
            let process = processEpochs.observe(app: app, pid: runningApp.processIdentifier)
            if process.didChange {
                desktopCompletions = DesktopCompletionTracker()
                finishDetector.reset(app: app)
                scanSessions[app, default: 0] += 1
                extractingApps[app] = nil
                lastIdleScanAt[app] = nil
                windowLastScans[app] = nil
            }
            installObserverIfNeeded(for: app, runningApp: runningApp)
            let hasActiveFinishEdge = finishDetector.needsMessage(for: app)
            let now = Date()
            guard MonitoringScanPolicy.shouldScan(
                hasActiveFinishEdge: hasActiveFinishEdge,
                isEventDriven: scanningAllApps,
                lastIdleScanAt: lastIdleScanAt[app],
                now: now
            ) else {
                continue
            }
            if !hasActiveFinishEdge {
                lastIdleScanAt[app] = now
            }
            beginScanIfIdle(app: app, pid: runningApp.processIdentifier, epoch: process.epoch)
        }
    }

    /// Launches an independent, time-bounded scan for one app. Independence
    /// matters: a busy window must never delay another window's finish detection (and
    /// vice versa).
    private func beginScanIfIdle(app: TargetApp, pid: pid_t, epoch: Int) {
        if let startedAt = extractingApps[app] {
            guard Date().timeIntervalSince(startedAt) > extractionStallLimit else { return }
            chimeDebugLog("scan stalled app=\(app.rawValue) - abandoning")
            scanSessions[app, default: 0] += 1
        }

        extractingApps[app] = Date()
        let session = scanSessions[app, default: 0]
        let activeWindowIDs = finishDetector.activeWindowIDs(for: app).union(desktopCompletions.confirming)
        let lastScans = windowLastScans[app] ?? [:]
        let controlsOnly = journalPrimary && app == .codex
        Task.detached(priority: .utility) {
            let batch = AXScan.scanWindows(app: app, pid: pid, activeWindowIDs: activeWindowIDs, lastScans: lastScans, controlsOnly: controlsOnly)
            await MainActor.run { [weak self] in
                self?.finishWindowScan(app: app, pid: pid, epoch: epoch, session: session, batch: batch)
            }
        }
    }

    private func finishWindowScan(app: TargetApp, pid: pid_t, epoch: Int, session: Int, batch: AXWindowBatch) {
        guard scanSessions[app, default: 0] == session, processEpochs.accepts(app: app, pid: pid, epoch: epoch) else { return }
        extractingApps[app] = nil
        if let ids = batch.windowIDs {
            finishDetector.retainWindows(ids, for: app)
            desktopCompletions.retainWindows(ids)
            windowLastScans[app] = (windowLastScans[app] ?? [:]).filter { ids.contains($0.key) }
        }
        let foreground = isFrontmost(app)
        for window in batch.observations {
            windowLastScans[app, default: [:]][window.id] = Date()
            guard let generating = window.generating else { continue }
            if let result = desktopCompletions.observe(
                window.id, turn: window.desktopTurn, generating: generating, away: !foreground,
                now: Date(), attention: window.attentionToken != nil
            ), pairedCompletions.admit(.window, started: result.started, ended: result.ended) {
                DetectionLog.write("desktop-completion confirmed=true")
                snapshotHandler?(WindowSnapshot(app: app, message: L10n.text("Response finished; no text was extracted."),
                    fingerprint: fingerprint(for: app, message: window.id + String(result.ended.timeIntervalSince1970)),
                    userWasAway: result.away, eventTypeHint: .completion))
            }
            if let snapshot = finishDetector.process(
                app: app, windowID: window.id, generating: generating,
                message: window.message, changeKey: window.changeKey,
                conversationID: window.conversationID, completionTokens: window.completionTokens, attentionToken: window.attentionToken,
                isFrontmost: foreground, fingerprint: fingerprint
            ) {
                // The text-based legacy detector must not also deliver a
                // completion handled by metadata or modern desktop actions.
                if snapshot.eventTypeHint != .attention,
                   journalPrimary || window.desktopTurn?.response != nil { continue }
                DetectionLog.write("emit app=\(app.rawValue) window=\(window.id) away=\(snapshot.userWasAway)")
                snapshotHandler?(snapshot)
            }
        }
        if finishDetector.isAwaitingConfirmation(for: app) || !desktopCompletions.confirming.isEmpty {
            scheduleCoalescedTick(force: true, scanningAllApps: false)
        }
        updateActivityState()
        scheduleNextPoll()
    }

    private func scheduleNextPoll() {
        timer?.invalidate()
        guard !watchedApps.isEmpty else { return }

        let hasActiveFinishEdge = watchedApps.contains { finishDetector.needsMessage(for: $0) }
        let pollTimer = Timer(
            timeInterval: MonitoringScanPolicy.pollInterval(hasActiveFinishEdge: hasActiveFinishEdge),
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
        pollTimer.tolerance = 0.1
        RunLoop.main.add(pollTimer, forMode: .common)
        timer = pollTimer
    }

    private func isFrontmost(_ app: TargetApp) -> Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == app.bundleIdentifier
    }

    private func fingerprint(for app: TargetApp, message: String) -> String {
        let digest = SHA256.hash(data: Data("\(app.rawValue)|\(message)".utf8))
        return digest.compactMap { String(format: "%02x", $0) }.joined()
    }

    private func installObserverIfNeeded(for app: TargetApp, runningApp: NSRunningApplication) {
        let pid = runningApp.processIdentifier

        if observers[app] != nil {
            if observerPIDs[app] == pid { return }
            // The app was relaunched (new PID) - tear down the stale observer.
            removeObserver(for: app)
        }

        var observer: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, refcon in
            DetectionLog.write("ax-event name=\(notification)")
            guard let refcon else { return }
            let probe = Unmanaged<AccessibilityProbe>.fromOpaque(refcon).takeUnretainedValue()
            Task { @MainActor in
                probe.scheduleCoalescedTick()
            }
        }

        guard AXObserverCreate(runningApp.processIdentifier, callback, &observer) == .success, let observer else {
            return
        }

        let applicationElement = AXUIElementCreateApplication(runningApp.processIdentifier)
        let refcon = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        let notifications = [
            kAXFocusedWindowChangedNotification,
            kAXFocusedUIElementChangedNotification,
            kAXValueChangedNotification,
            kAXWindowCreatedNotification,
            kAXLayoutChangedNotification
        ]

        for notification in notifications {
            let result = AXObserverAddNotification(observer, applicationElement, notification as CFString, refcon)
            DetectionLog.write("observer app=\(app.rawValue) notification=\(notification) result=\(result.rawValue)")
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        observers[app] = observer
        observerPIDs[app] = pid
    }

    private func removeObserver(for app: TargetApp) {
        guard let observer = observers[app] else {
            observerPIDs[app] = nil
            return
        }

        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        observers[app] = nil
        observerPIDs[app] = nil
    }
}

private extension TargetApp {
    var runningApplications: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
    }
}
