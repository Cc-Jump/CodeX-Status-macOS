import AppKit
import SwiftUI
import XCTest
@testable import Chime4BreakfastApp

@MainActor
final class QuotaPopoverTests: XCTestCase {
    func testSettingsHeightFitsTheScreen() {
        XCTAssertEqual(StatusBarController.settingsSize(availableHeight: 1000), MenuBarPopoverView.preferredSize)
        XCTAssertEqual(StatusBarController.settingsSize(availableHeight: 340), NSSize(width: MenuBarPopoverView.preferredSize.width, height: 300))
    }

    func testQuotaSharesTheFullSettingsViewport() throws {
        let name = "ChimeQuotaSettingsTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let state = AppState(preferencesStore: PreferencesStore(defaults: defaults), activityStore: ActivityStore(defaults: defaults))
        let reset = Int(Date().timeIntervalSince1970) + 3600
        let fixture = Data("{\"rateLimits\":{\"primary\":{\"usedPercent\":61,\"resetsAt\":\(reset)}},\"rateLimitResetCredits\":{\"availableCount\":2}}".utf8)
        let store = QuotaStore(read: { fixture })
        store.refresh()
        let hosting = NSHostingView(rootView:
            MenuBarPopoverView(quotaStore: store)
                .environmentObject(state).environment(\.locale, L10n.locale)
        )
        hosting.frame = NSRect(origin: .zero, size: MenuBarPopoverView.preferredSize)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.layoutIfNeeded()
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(hosting.bounds.size, MenuBarPopoverView.preferredSize)
        XCTAssertEqual(store.remainingText, "39%")
        XCTAssertEqual(store.resetText, "2 张")
        XCTAssertEqual(store.nextResetText, QuotaStore.formatResetDate(Date(timeIntervalSince1970: Double(reset))))
        let rep = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        attachPNG(try XCTUnwrap(rep.representation(using: .png, properties: [:])), name: "chime-quota-settings.png")
    }

    func testQuotaSectionRendersValuesAndReferenceRing() throws {
        let reset = Int(Date().timeIntervalSince1970) + 3600
        let fixture = Data("{\"rateLimits\":{\"primary\":{\"usedPercent\":61,\"resetsAt\":\(reset)}},\"rateLimitResetCredits\":{\"availableCount\":2}}".utf8)
        let store = QuotaStore(read: { fixture })
        store.refresh()
        for _ in 0..<100 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            if store.reading != nil { break }
        }
        XCTAssertEqual(store.remainingText, "39%")
        XCTAssertEqual(store.resetText, "2 张")
        XCTAssertEqual(store.nextResetText, QuotaStore.formatResetDate(Date(timeIntervalSince1970: Double(reset))))
        XCTAssertEqual(IdleQuotaValue(remaining: 0.3, resetCredits: nil).numberText, "<1")
        let hosting = NSHostingView(rootView: QuotaSection(store: store).padding(14).frame(width: 368).preferredColorScheme(.dark))
        hosting.frame = NSRect(x: 0, y: 0, width: 368, height: 220)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let rep = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        attachPNG(try XCTUnwrap(rep.representation(using: .png, properties: [:])), name: "chime-quota-section.png")
        window.orderOut(nil)
        let image = NSImage(size: NSSize(width: 280, height: 72), flipped: false) { _ in
            NSColor.black.setFill(); NSRect(x: 0, y: 0, width: 280, height: 72).fill()
            for (i, value) in [IdleQuotaValue(remaining: 68, resetCredits: 3), IdleQuotaValue(remaining: 15, resetCredits: 2), IdleQuotaValue(remaining: 7, resetCredits: 0), IdleQuotaValue(remaining: nil, resetCredits: nil)].enumerated() {
                IdleQuotaIcon.draw(value, in: NSRect(x: 8 + i * 68, y: 8, width: 60, height: 55), dark: true)
            }
            return true
        }
        let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        attachPNG(try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), name: "chime-quota-icons.png")
    }
    func testResetTimeFormattingUsesLocalDateAcrossMidnight() throws {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-31T20:30:00Z"))
        let local = QuotaStore.formatResetDate(date, timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
        XCTAssertTrue(local.contains("11月1日"), local)
        XCTAssertTrue(local.contains("04:30"), local)
        let utc = QuotaStore.formatResetDate(date, timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        XCTAssertTrue(utc.contains("10月31日"), utc)
        XCTAssertTrue(utc.contains("20:30"), utc)
    }

    func testUnavailableResetDoesNotShowAPlaceholderDate() {
        let store = QuotaStore(read: { Data() })
        XCTAssertEqual(store.nextResetText, "未提供")
    }

}
