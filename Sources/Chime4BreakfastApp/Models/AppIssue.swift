import Foundation

/// A recoverable operation failure that must be visible in the menu bar UI.
enum AppIssue: Equatable {
    case loginItem(String)
    case notificationPermission
    case playback

    var message: String {
        switch self {
        case .loginItem:
            L10n.text("Unable to change login item. Check Login Items in System Settings.")
        case .notificationPermission:
            L10n.text("Notification banners are enabled, but macOS permission was not granted.")
        case .playback:
            L10n.text("Could not play the sound. Check your audio output and try again.")
        }
    }

    var iconName: String {
        switch self {
        case .loginItem:
            "person.crop.circle.badge.exclamationmark"
        case .notificationPermission:
            "bell.badge.exclamationmark"
        case .playback:
            "speaker.slash"
        }
    }
}
