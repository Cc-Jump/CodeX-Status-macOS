import SwiftUI

struct StatusBanner: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        if let issue = appState.issue {
            banner(
                icon: issue.iconName,
                tint: ColorTokens.coral,
                message: issue.message,
                actionTitle: L10n.text("Dismiss")
            ) {
                appState.dismissIssue()
            }
        } else {
            switch appState.status {
            case .error:
                banner(
                    icon: "exclamationmark.triangle.fill",
                    tint: ColorTokens.coral,
                    message: L10n.text("The watcher hit an error. Try pausing and resuming."),
                    actionTitle: nil,
                    action: nil
                )
            case .idle, .watching, .attention, .paused, .permissionRequired:
                EmptyView()
            }
        }
    }

    private func banner(
        icon: String,
        tint: Color,
        message: String,
        actionTitle: String?,
        action: (() -> Void)? = nil
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)

            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ColorTokens.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tint.opacity(0.25), lineWidth: 1)
        )
        .padding(.top, 10)
    }
}
