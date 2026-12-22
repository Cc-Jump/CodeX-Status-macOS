import SwiftUI

struct AppToggleSection: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var enabled: Bool { appState.preferences.isWatching(.codex) }
    private var actionTitle: String {
        enabled ? L10n.text("Stop monitoring") : L10n.text("Start monitoring")
    }

    private func subtitle(at date: Date) -> String {
        let preferences = appState.preferences
        guard enabled else { return L10n.text("Monitoring off") }
        if needsPermission {
            return appState.watchesLocalTasks ? L10n.text("Approval alerts need access") : L10n.text("Set up Accessibility")
        }
        guard preferences.completionAlertsEnabled || preferences.attentionAlertsEnabled else {
            return L10n.text("Alerts off")
        }
        if preferences.quietHoursContains(date) {
            if preferences.quietHoursStartHour == preferences.quietHoursEndHour {
                return L10n.text("Quiet all day")
            }
            return L10n.format("Quiet until %@", String(format: "%02d:00", preferences.quietHoursEndHour))
        }
        return appState.statusTitle
    }

    private var needsPermission: Bool { enabled && appState.status == .permissionRequired }

    var body: some View {
        HStack(spacing: 12) {
            Button { appState.toggleWatching(.codex, enabled: !enabled) } label: {
                HStack(spacing: 10) {
                    Image(systemName: enabled ? "bell.fill" : "bell.slash.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(.white.opacity(0.12), in: Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L10n.text("Codex alerts"))
                            .font(.system(size: 13.5, weight: .medium))
                        TimelineView(.everyMinute) { context in
                            Text(subtitle(at: context.date))
                                .font(.system(size: 11.5))
                                .foregroundStyle(needsPermission ? .yellow : ColorTokens.fog)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "power")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(enabled ? ColorTokens.electricBlue : ColorTokens.fog)
                        .frame(width: 24, height: 30)
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel(actionTitle)
            .accessibilityValue(subtitle(at: Date()))
            .help(actionTitle)

            Divider().frame(height: 20)

            Button {
                if needsPermission { appState.openAccessibilitySettings() }
                else { appState.runSetupTest(for: .codex) }
            } label: {
                Label(needsPermission ? L10n.text("Allow access") : L10n.text("Test alert"),
                      systemImage: needsPermission ? "hand.raised" : "waveform")
                    .font(.system(size: 12, weight: .medium))
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
            }
            .help(needsPermission ? L10n.text("Allow Accessibility access to detect approval and answer requests.")
                  : L10n.text("Run a complete test alert"))
        }
        .buttonStyle(.plain)
        .foregroundStyle(ColorTokens.textPrimary)
        .padding(.leading, 11)
        .padding(.trailing, 15)
        .frame(minHeight: 46)
        .background {
            let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
            if #available(macOS 26, *), !reduceTransparency {
                shape.fill(.clear)
                    .glassEffect(.regular, in: shape)
                    .overlay {
                        shape.strokeBorder(.linearGradient(
                            colors: [.white.opacity(0.27), .white.opacity(0.08), .white.opacity(0.15)],
                            startPoint: .top, endPoint: .bottom
                        ), lineWidth: 0.75)
                    }
            } else {
                shape.fill(.white.opacity(0.12))
                    .overlay(shape.strokeBorder(.white.opacity(0.16)))
            }
        }
        .padding(.vertical, 11)
    }
}
