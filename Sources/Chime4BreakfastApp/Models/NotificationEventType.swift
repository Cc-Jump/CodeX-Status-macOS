import SwiftUI

enum NotificationEventType: String, Codable, CaseIterable, Identifiable {
    case completion
    case attention

    var id: String { rawValue }

    var title: String {
        switch self {
        case .completion:
            L10n.text("Completion")
        case .attention:
            L10n.text("Attention")
        }
    }

    /// Keep transcripts out of both Notification Center and the recent menu.
    var notificationBody: String {
        switch self {
        case .completion: L10n.text("Your Codex task is complete.")
        case .attention: L10n.text("Open Codex to answer or review a request.")
        }
    }

    var symbolName: String {
        switch self {
        case .completion:
            "waveform"
        case .attention:
            "bell.badge.fill"
        }
    }

    var accentColor: Color {
        switch self {
        case .completion:
            ColorTokens.electricBlue
        case .attention:
            ColorTokens.coral
        }
    }
}
