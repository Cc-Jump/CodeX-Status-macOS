import AppKit
import Combine
import SwiftUI

@MainActor
final class StatusBarController: NSObject {
    private static let autosaveName = "Chime4BreakfastStatusItemV2"

    private let appState: AppState
    private let didOpenPopover: () -> Void
    private let popover: NSPopover
    private let reopen = PopoverReopenHandler()
    private let statusItem: NSStatusItem
    private let quotaStore: QuotaStore?
    private var quotaView: QuotaStatusView?
    private var cancellables: Set<AnyCancellable> = []

    init(appState: AppState, didOpenPopover: @escaping () -> Void) {
        self.appState = appState
        self.didOpenPopover = didOpenPopover
        quotaStore = QuotaStore()
        popover = NSPopover()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        configureStatusItem()
        configurePopover()
        if let quotaStore {
            // Read the published snapshot after the write. Multiple state changes
            // in one refresh must not repeatedly rebuild the same menu item.
            quotaStore.objectWillChange.receive(on: RunLoop.main)
                .compactMap { [weak quotaStore] _ in quotaStore?.icon }
                .removeDuplicates()
                .sink { [weak self] value in self?.updateQuotaButton(value) }
                .store(in: &cancellables)
            quotaStore.start()
        } else {
            observeAppState()
        }
    }

    private func configurePopover() {
        popover.delegate = reopen
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.contentViewController = makeSettingsController()
        popover.contentSize = MenuBarPopoverView.preferredSize
    }

    /// Each window owns its own scroll position. Both observe the same running quota store.
    func makeSettingsController() -> NSViewController {
        let host = NSHostingController(rootView: MenuBarPopoverView(quotaStore: quotaStore)
            .environmentObject(appState).environment(\.locale, L10n.locale))
        host.sizingOptions = []
        return host
    }

    static func settingsSize(availableHeight: CGFloat?) -> NSSize {
        var size = MenuBarPopoverView.preferredSize
        if let availableHeight {
            // Reserve space for the panel title bar or the popover arrow.
            size.height = min(size.height, max(1, availableHeight - 40))
        }
        return size
    }

    private func configureStatusItem() {
        // Visibility is persisted by AppKit using this name. The previous
        // MenuBarExtra used macOS's anonymous Item-0 identity, which can be
        // restored hidden and leave the agent with no visible entry point.
        statusItem.autosaveName = Self.autosaveName
        statusItem.behavior = []
        statusItem.isVisible = true

        guard let button = statusItem.button else { return }
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(togglePopover(_:))
        button.sendAction(on: [.leftMouseUp])
        button.toolTip = "CodeX Status"
        if let quotaStore {
            statusItem.length = 28
            let view = QuotaStatusView(frame: button.bounds)
            view.autoresizingMask = [.width, .height]
            view.setAccessibilityElement(false)
            button.addSubview(view)
            quotaView = view
            updateQuotaButton(quotaStore.icon)
        }
    }

    private func observeAppState() {
        appState.$status
            .sink { [weak self] status in
                self?.updateButton(for: status)
            }
            .store(in: &cancellables)
    }

    private func updateButton(for status: AppState.Status) {
        guard let button = statusItem.button else { return }

        let symbolName: String
        switch status {
        case .idle:
            symbolName = "bell"
        case .watching:
            symbolName = "waveform"
        case .paused:
            symbolName = "pause.circle.fill"
        case .attention:
            symbolName = "bell.badge.fill"
        case .permissionRequired:
            symbolName = "hand.raised.fill"
        case .error:
            symbolName = "exclamationmark.triangle.fill"
        }

        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        button.title = ""
        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "CodeX Status")?
            .withSymbolConfiguration(configuration)
        button.image?.isTemplate = true
        button.setAccessibilityLabel("CodeX Status: \(appState.statusTitle)")
    }

    private func updateQuotaButton(_ value: IdleQuotaValue) {
        guard let button = statusItem.button else { return }
        quotaView?.value = value
        let summary = value.summary
        button.toolTip = summary
        button.setAccessibilityLabel("CodeX Status · " + summary)
    }

    func presentIfHidden(_ action: @escaping @MainActor () -> Void) {
        reopen.presentIfHidden(isShown: popover.isShown, action)
    }

    var isHostedOnScreen: Bool {
        guard let frame = statusItem.button?.window?.frame else {
            return false
        }

        let isInMenuBarBand = NSScreen.screens.contains {
            StatusItemHostValidator.isHosted(
                statusItemFrame: frame,
                screenFrame: $0.frame,
                visibleFrame: $0.visibleFrame
            )
        }
        return isInMenuBarBand
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown && !reopen.isClosing {
            popover.performClose(sender)
            return
        }
        presentIfHidden { [weak self] in
            guard let self, let button = self.statusItem.button else { return }
            self.popover.contentSize = Self.settingsSize(availableHeight: button.window?.screen?.visibleFrame.height)
            self.popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            self.popover.contentViewController?.view.window?.makeKey()
            self.didOpenPopover()
        }
    }
}

/// During its close animation an NSPopover can report isShown even after the
/// controls have gone. Coalesce rapid clicks and relaunches until AppKit is ready.
@MainActor
final class PopoverReopenHandler: NSObject, NSPopoverDelegate {
    private(set) var isClosing = false
    private var pending: (@MainActor () -> Void)?

    func presentIfHidden(isShown: Bool, _ action: @escaping @MainActor () -> Void) {
        if isClosing {
            pending = action
        } else if !isShown {
            action()
        }
    }

    func popoverWillClose(_ notification: Notification) {
        isClosing = true
    }

    func popoverDidClose(_ notification: Notification) {
        isClosing = false
        let action = pending
        pending = nil
        action?()
    }
}
