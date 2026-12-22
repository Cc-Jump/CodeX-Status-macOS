import AppKit
import SwiftUI

@MainActor
protocol ScreenGlowPresenting: AnyObject {
    func flashCompletion(color: Color, intensity: Double)
    func showAttention(color: Color, intensity: Double)
    func preview(color: Color, intensity: Double)
    func updatePreview(intensity: Double)
    func dismissAttention()
    func dismiss()
}

extension ScreenGlowPresenting {
    func updatePreview(intensity: Double) {}
    func dismissAttention() { dismiss() }
}

@MainActor
final class ScreenGlowController: ScreenGlowPresenting {
    enum SuspensionReason: Hashable { case locked, sleep, displaySleep, inactiveSession }
    private enum Kind { case completion, attention, preview }
    private struct Pending {
        let color: Color
        let intensity: Double
        let date: Date
    }

    private var windows: [NSPanel] = []
    private var policy = CompletionGlowPolicy()
    private var pending: Pending?
    private var kind: Kind?
    private var blocks = Set<SuspensionReason>()
    private var filter: GlowActivityFilter?
    private let timer = GlowTimerOwner()
    private let observations = GlowObservationOwner()
    private var transientTask: Task<Void, Never>?
    private var resumeTask: Task<Void, Never>?
    private let clock: () -> TimeInterval
    private let wallClock: () -> Date
    private let sample: () -> GlowActivitySample
    private let automaticTicks: Bool
    private let presentPanel: (NSPanel) -> Void

    var overlayWindowCount: Int { windows.count }
    var attentionOverlayCount: Int {
        windows.filter { ($0.contentView as? MistBreathView)?.isShowingAttention == true }.count
    }
    var completionPhase: CompletionGlowPolicy.Phase { policy.phase }
    var isPollingActivity: Bool { filter != nil }

    init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         wallClock: @escaping () -> Date = Date.init,
         sample: @escaping () -> GlowActivitySample = { GlowActivityProbe.read() },
         observesLifecycle: Bool = true, automaticTicks: Bool = true,
         presentPanel: @escaping (NSPanel) -> Void = { $0.orderFrontRegardless() }) {
        self.presentPanel = presentPanel
        self.clock = clock; self.wallClock = wallClock; self.sample = sample; self.automaticTicks = automaticTicks
        if observesLifecycle {
            if DesktopSessionState.isLocked { blocks.insert(.locked) }
            observeLifecycle()
        }
    }

    func flashCompletion(color: Color, intensity: Double) {
        let previous = policy.phase
        pending = Pending(color: color, intensity: intensity, date: wallClock())
        // A newer completion may merge underneath an orange attention cue;
        // keep its finite cleanup task so the higher-priority cue is not cut off.
        if kind != .completion { transientTask?.cancel(); transientTask = nil }
        kind = .completion
        let action = policy.complete(at: clock(), blocked: !blocks.isEmpty)
        if action == .none {
            for window in windows { (window.contentView as? MistBreathView)?.setIntensity(intensity) }
            DetectionLog.write("mist merged phase=\(previous) windows=\(windows.count)")
        }
        apply(action)
    }

    func showAttention(color: Color, intensity: Double) {
        guard blocks.isEmpty else { return }
        switch policy.phase {
        case .initial, .sustained:
            // Show orange using the existing panels while keeping the unattended
            // completion lifetime and input filter intact.
            transientTask?.cancel()
            for window in windows {
                guard let view = window.contentView as? MistBreathView else { continue }
                view.setIntensity(intensity)
                view.showAttention(color: NSColor(color))
            }
            expireTransient(after: AttentionPulse.duration, restoringCompletion: true)
        case .idle, .fading:
            presentTransient(color: color, intensity: intensity, kind: .attention)
        case .suspended:
            break
        }
    }

    func preview(color: Color, intensity: Double) { presentTransient(color: color, intensity: intensity, kind: .preview) }
    func updatePreview(intensity: Double) {
        guard kind == .preview else { return }
        for window in windows { (window.contentView as? MistBreathView)?.setIntensity(intensity) }
    }
    func dismissAttention() {
        if kind == .attention {
            dismiss()
        } else if kind == .completion {
            transientTask?.cancel(); transientTask = nil
            for window in windows { (window.contentView as? MistBreathView)?.clearAttention() }
        }
    }

    func dismiss() {
        transientTask?.cancel(); transientTask = nil
        resumeTask?.cancel(); resumeTask = nil
        stopActivity()
        policy = CompletionGlowPolicy(); pending = nil; kind = nil
        releaseWindows()
    }

    /// Timer/test entry point. No sampling at all while idle or suspended.
    func poll() {
        guard policy.phase != .idle && policy.phase != .suspended else { return }
        let now = clock()
        if var filter, policy.phase == .initial || policy.phase == .sustained {
            let active = filter.observe(sample(), at: now)
            self.filter = filter
            if active { apply(policy.activity(at: now)) }
        }
        apply(policy.tick(at: now))
    }

    func setSuspension(_ reason: SuspensionReason, active: Bool) {
        DetectionLog.write("mist lifecycle reason=\(reason) active=\(active)")
        if active { blocks.insert(reason) } else { blocks.remove(reason) }
        if !blocks.isEmpty {
            resumeTask?.cancel(); resumeTask = nil
            if kind == .completion {
                apply(policy.suspend())
                if policy.phase == .idle { pending = nil; kind = nil }
            } else { dismiss() }
            stopActivity()
            DetectionLog.write("mist suspended reasons=\(blocks.count)")
        } else if policy.phase == .suspended && automaticTicks {
            resumeTask?.cancel()
            resumeTask = Task { @MainActor [weak self] in
                // Rebaseline after the unlocking gesture. Restore soft light,
                // never a sound or another protected bright first round.
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.blocks.isEmpty else { return }
                if DesktopSessionState.isLocked { self.setSuspension(.locked, active: true); return }
                self.resumePending()
            }
        }
    }

    func resumePending() {
        guard blocks.isEmpty else { return }
        let age = pending.map { wallClock().timeIntervalSince($0.date) }
        let fresh = age.map { $0 >= 0 && $0 <= 600 } ?? false
        apply(policy.resume(isFresh: fresh))
    }

    private func apply(_ action: CompletionGlowPolicy.Action) {
        switch action {
        case .none: break
        case .initial:
            releaseWindows()
            if let pending { createWindows(color: pending.color, intensity: pending.intensity, continues: true) }
            startActivity()
            DetectionLog.write("mist initial protected=3.2 windows=\(windows.count)")
        case .sustain:
            if windows.isEmpty, let pending {
                createWindows(color: pending.color, intensity: pending.intensity, continues: true)
                startActivity()
            }
            for window in windows { (window.contentView as? MistBreathView)?.beginSustained() }
            DetectionLog.write("mist sustained period=6 floor=\(MistBreath.minimumOpacity) windows=\(windows.count)")
        case .fade:
            for window in windows { (window.contentView as? MistBreathView)?.fadeOut() }
            DetectionLog.write("mist activity-fade duration=0.6")
        case .release:
            transientTask?.cancel(); transientTask = nil
            stopActivity(); releaseWindows()
            if policy.phase == .idle { pending = nil; kind = nil }
        }
    }

    private func startActivity() {
        filter = GlowActivityFilter(initial: sample(), at: clock())
        guard automaticTicks, timer.value == nil else { return }
        let value = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        value.tolerance = 0.08
        timer.value = value
        RunLoop.main.add(value, forMode: .common)
    }
    private func stopActivity() { timer.value?.invalidate(); timer.value = nil; filter = nil }

    private func presentTransient(color: Color, intensity: Double, kind: Kind) {
        dismiss()
        guard blocks.isEmpty else { return }
        self.kind = kind
        let pulse = kind == .attention || (kind == .preview && MistBreath.isWarmTint(NSColor(color)))
        createWindows(color: color, intensity: intensity, continues: false, attentionPulse: pulse)
        expireTransient(after: pulse ? AttentionPulse.duration : MistBreath.duration, restoringCompletion: false)
    }

    private func expireTransient(after duration: TimeInterval, restoringCompletion: Bool) {
        // Measure from presentation, even if the main actor is temporarily
        // busy. No fixed expiry applies to the underlying completion light.
        let deadline = ContinuousClock.now + .seconds(duration)
        transientTask = Task { @MainActor [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled else { return }
            if restoringCompletion { self?.dismissAttention() }
            else { self?.dismiss() }
        }
    }

    private func createWindows(color: Color, intensity: Double, continues: Bool, attentionPulse: Bool = false) {
        let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for screen in NSScreen.screens {
            let panel = MistOverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
            panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.isReleasedWhenClosed = false
            panel.contentView = MistBreathView(frame: CGRect(origin: .zero, size: screen.frame.size), color: NSColor(color), intensity: intensity, reducedMotion: reducedMotion, continues: continues,
                                               style: attentionPulse ? .attentionPulse : .breath)
            presentPanel(panel)
            windows.append(panel)
        }
        DetectionLog.write("mist presented windows=\(windows.count)")
    }

    private func releaseWindows() {
        for window in windows {
            (window.contentView as? MistBreathView)?.stop()
            window.orderOut(nil); window.contentView = nil; window.close()
        }
        windows.removeAll()
        DetectionLog.write("mist released windows=0")
    }

    private func observeLifecycle() {
        let workspace = NSWorkspace.shared.notificationCenter
        let map: [(Notification.Name, SuspensionReason, Bool)] = [
            (NSWorkspace.willSleepNotification, .sleep, true), (NSWorkspace.didWakeNotification, .sleep, false),
            (NSWorkspace.screensDidSleepNotification, .displaySleep, true), (NSWorkspace.screensDidWakeNotification, .displaySleep, false),
            (NSWorkspace.sessionDidResignActiveNotification, .inactiveSession, true), (NSWorkspace.sessionDidBecomeActiveNotification, .inactiveSession, false)
        ]
        for (name, reason, active) in map { observe(workspace, name: name, reason: reason, active: active) }
        observe(DistributedNotificationCenter.default(), name: .init("com.apple.screenIsLocked"), reason: .locked, active: true)
        observe(DistributedNotificationCenter.default(), name: .init("com.apple.screenIsUnlocked"), reason: .locked, active: false)
    }
    private func observe(_ center: NotificationCenter, name: Notification.Name, reason: SuspensionReason, active: Bool) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setSuspension(reason, active: active) }
        }
        observations.entries.append((center, token))
    }
}

/// Foundation removal/invalidation is thread-safe. These owners also clean up
/// injected controllers outside the app singleton lifetime.
private final class GlowTimerOwner: @unchecked Sendable {
    var value: Timer?
    deinit { value?.invalidate() }
}
private final class GlowObservationOwner: @unchecked Sendable {
    var entries: [(NotificationCenter, NSObjectProtocol)] = []
    deinit { for (center, token) in entries { center.removeObserver(token) } }
}
private final class MistOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
