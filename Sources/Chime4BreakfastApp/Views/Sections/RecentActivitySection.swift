import SwiftUI

/// A session-only list of delivery results. Never show message text here.
struct RecentActivityMenu: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        Menu(L10n.text("Recent")) {
            if state.recentActivity.isEmpty {
                Text(L10n.text("No recent alerts"))
            } else {
                ForEach(state.recentActivity) { item in
                    let time = item.timestamp.formatted(date: .omitted, time: .shortened)
                    Text([time, item.eventType.title, item.delivery].compactMap { $0 }.joined(separator: " · "))
                }
                Divider()
                Button(L10n.text("Clear recent activity")) { state.clearRecentActivity() }
            }
        }
    }
}
