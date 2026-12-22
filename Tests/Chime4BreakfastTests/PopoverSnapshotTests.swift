import AppKit
import SwiftUI
import XCTest
@testable import Chime4BreakfastApp

extension XCTestCase {
    /// Keep synthetic renders inside the test result, never in a shared file.
    func attachPNG(_ data: Data, name: String) {
        let image = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}

/// Exercises the actual scrolling settings surface with isolated sample data.
@MainActor
final class PopoverSnapshotTests: XCTestCase {
    func test_render_popover_snapshot() throws {
        let defaultsName = "Chime4BreakfastSnapshot-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }

        let activityStore = ActivityStore(defaults: defaults)
        activityStore.append(ActivityItem(
            id: UUID(),
            sourceApp: .codex,
            eventType: .attention,
            timestamp: Date(),
            excerpt: "发布构建应该选择自动签名，还是手动配置？",
            fingerprint: "snap-1",
            delivery: "声音 + 闪光"
        ))
        activityStore.append(ActivityItem(
            id: UUID(),
            sourceApp: .codex,
            eventType: .completion,
            timestamp: Date(),
            excerpt: "已实现重试逻辑，全部 45 项测试通过。",
            fingerprint: "snap-2",
            delivery: "仅声音（你正在使用该应用）"
        ))

        let probe = SnapshotProbe()
        probe.statusToSend = (true, [.codex])

        let state = AppState(
            preferencesStore: PreferencesStore(defaults: defaults),
            activityStore: activityStore,
            soundEngine: SnapshotSoundPlayer(),
            accessibilityProbe: probe,
            accessibilityAuthorizer: SnapshotAuthorizer(),
            screenGlowController: SnapshotGlowPresenter()
        )
        state.startMonitoringIfNeeded()

        let fixture = Data(#"{"rateLimits":{"primary":{"usedPercent":32,"resetsAt":2100000000}},"rateLimitResetCredits":{"availableCount":2}}"#.utf8)
        let store = QuotaStore(read: { fixture })
        store.refresh()
        let hosting = NSHostingView(rootView: MenuBarPopoverView(quotaStore: store)
            .environmentObject(state).environment(\.locale, L10n.locale)
            .environment(\.controlActiveState, .key))
        hosting.frame = NSRect(origin: .zero, size: MenuBarPopoverView.preferredSize)

        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.layoutIfNeeded()
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))

        XCTAssertEqual(store.remainingText, "68%")
        try snapshot(hosting, name: "popover-snapshot")
        let scroll = try XCTUnwrap(scrollView(in: hosting))
        let document = try XCTUnwrap(scroll.documentView)
        let top = scroll.contentView.bounds
        XCTAssertGreaterThan(document.bounds.height, top.height)
        let end = document.isFlipped ? NSMaxY(document.bounds) - top.height : NSMinY(document.bounds)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: end))
        scroll.reflectScrolledClipView(scroll.contentView)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertGreaterThan(abs(scroll.contentView.bounds.minY - top.minY), 10)
        try snapshot(hosting, name: "popover-sections")
    }

    func testCachedQuotaRefreshPreservesCardHeight() throws {
        let reads = DispatchSemaphore(value: 0)
        reads.signal() // Let the first read populate the cache.
        let store = QuotaStore(read: {
            guard reads.wait(timeout: .now() + 5) == .success else { throw CocoaError(.userCancelled) }
            return Data(#"{"rateLimits":{"primary":{"usedPercent":32}}}"#.utf8)
        })
        defer { reads.signal() }
        let hosting = NSHostingView(rootView: QuotaSection(store: store).frame(width: 360))
        store.refresh()
        for _ in 0..<100 where store.reading == nil {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(store.remainingText, "68%")
        let previous = hosting.fittingSize.height
        store.refresh()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(store.isLoading)
        XCTAssertEqual(hosting.fittingSize.height, previous, accuracy: 0.5)
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = scrollView(in: child) { return scroll }
        }
        return nil
    }

    private func snapshot(_ view: NSView, name: String) throws {
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        attachPNG(png, name: "\(name).png")
    }
}

@MainActor
private final class SnapshotProbe: AccessibilityProbing {
    var statusToSend: (Bool, Set<TargetApp>)?
    func start(
        watching apps: [TargetApp],
        snapshotHandler: @escaping AccessibilitySnapshotHandler,
        statusHandler: @escaping AccessibilityStatusHandler
    ) {
        if let statusToSend {
            statusHandler(statusToSend.0, statusToSend.1)
        }
    }
    func stop() {}
}

@MainActor
private final class SnapshotAuthorizer: AccessibilityAuthorizing {
    func isTrusted() -> Bool { true }
    func requestPrompt() {}
}

@MainActor
private final class SnapshotSoundPlayer: SoundPlaying {
    @discardableResult
    func play(soundID: String) -> Bool { true }
}

@MainActor
private final class SnapshotGlowPresenter: ScreenGlowPresenting {
    func flashCompletion(color: Color, intensity: Double) {}
    func showAttention(color: Color, intensity: Double) {}
    func preview(color: Color, intensity: Double) {}
    func dismiss() {}
}
