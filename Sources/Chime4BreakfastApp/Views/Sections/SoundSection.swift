import SwiftUI

struct SoundSection: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 3) {
            cueRow(.completion, title: L10n.text("Completion cue"))
            cueRow(.attention, title: L10n.text("Attention cue"))
        }
        .padding(.vertical, 9)
    }

    private func cueRow(_ event: NotificationEventType, title: String) -> some View {
        let cue = SoundOption.option(for: state.soundID(for: event))?.title ?? L10n.text("Not provided")
        let previewTitle = L10n.format("Play %@: %@", title, cue)
        let enabled = state.preferences.alertsEnabled(for: event)
        return HStack(spacing: 10) {
            Image(systemName: event.symbolName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(event == .completion ? ColorTokens.electricBlue : .orange, in: Circle())
                .opacity(enabled ? 1 : 0.45)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 13))
            Spacer(minLength: 0)
            if enabled {
                ValueMenu(title: title, value: cue, selection: Binding(
                    get: { state.soundID(for: event) },
                    set: { state.setSound($0, for: event) }
                )) {
                    ForEach(SoundOption.options(for: event)) { option in Text(option.title).tag(option.id) }
                }
                Button { state.previewSound(for: event) } label: {
                    Image(systemName: "play.circle")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 27, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(ColorTokens.fog)
                .help(previewTitle)
                .accessibilityLabel(previewTitle)
            } else {
                Button(L10n.text("Enable alerts")) { state.setAlertsEnabled(true, for: event) }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
                    .accessibilityLabel(L10n.format("Enable %@", title))
            }
        }
        .frame(minHeight: 30)
    }
}
