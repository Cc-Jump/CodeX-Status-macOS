import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private enum DefaultsKey {
        static let hasConfirmedStatusItemAccess = "hasConfirmedStatusItemAccess"
    }

    private var appState: AppState?
    private var statusBarController: StatusBarController?
    private var recoveryPanel: NSPanel?
    private var recoveryTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Test fixtures supply their own stores, probes and fake UI. Never
        // attach a second live monitor while the user's real utility is running.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let appState = AppState()
        self.appState = appState
        statusBarController = StatusBarController(appState: appState) { [weak self] in
            self?.confirmStatusItemAccess()
        }
        appState.startMonitoringIfNeeded()
        validateStatusItemHost()
    }

    func applicationWillTerminate(_ notification: Notification) {
        recoveryTask?.cancel()
        appState?.pauseWatching()
    }

    // A hidden/full menu bar must not make an accessory app unreachable.
    // A second launch is an explicit request to surface the existing controls.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        recoveryTask?.cancel()
        statusBarController?.presentIfHidden { [weak self] in self?.showRecoveryPanel() }
        return false
    }

    private func validateStatusItemHost() {
        recoveryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            if StatusItemAccessPolicy.needsRecoveryPanel(
                hasConfirmedStatusItemAccess: hasConfirmedStatusItemAccess,
                statusItemIsHostedOnScreen: statusBarController?.isHostedOnScreen == true
            ) {
                showRecoveryPanel()
            }
        }
    }

    private var hasConfirmedStatusItemAccess: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.hasConfirmedStatusItemAccess)
    }

    private func confirmStatusItemAccess() {
        UserDefaults.standard.set(true, forKey: DefaultsKey.hasConfirmedStatusItemAccess)
        recoveryTask?.cancel()
        dismissRecoveryPanel()
    }

    private func showRecoveryPanel() {
        if let recoveryPanel {
            recoveryPanel.makeKeyAndOrderFront(nil)
            return
        }
        guard let statusBarController else { return }
        let size = StatusBarController.settingsSize(availableHeight: NSScreen.main?.visibleFrame.height)

        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = "CodeX Status"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.delegate = self
        panel.contentViewController = statusBarController.makeSettingsController()
        panel.setContentSize(size)
        panel.center()
        recoveryPanel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    private func dismissRecoveryPanel() {
        recoveryPanel?.orderOut(nil)
        recoveryPanel = nil
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? NSPanel, panel == recoveryPanel else { return }
        recoveryPanel = nil
    }
}
