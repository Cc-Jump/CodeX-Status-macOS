import SwiftUI

struct RulesSection: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var newPhrase = ""
    @State private var showsPhrases = false

    private let hours = Array(0..<24)
    private var compact: Bool { appState.preferences.quietHoursEnabled }

    var body: some View {
        SectionBlock(title: L10n.text("Rules"), symbol: "slider.horizontal.3") {
            setting(L10n.text("Completion alerts"), value: appState.preferences.completionAlertsEnabled) {
                appState.setAlertsEnabled($0, for: .completion)
            }
            RowDivider()
            setting(L10n.text("Attention alerts"), value: appState.preferences.attentionAlertsEnabled) {
                appState.setAlertsEnabled($0, for: .attention)
            }
            RowDivider()
            setting(compact ? L10n.text("Banners when away") : L10n.text("Notification banners"), compact ? nil : L10n.text("When you're away"),
                    value: appState.preferences.notificationsEnabled, set: { appState.setNotificationsEnabled($0) })
            RowDivider()
            setting(L10n.text("Quiet hours"), compact ? nil : L10n.text("Schedule a quiet period"),
                    value: appState.preferences.quietHoursEnabled, set: { appState.setQuietHoursEnabled($0) })

            if appState.preferences.quietHoursEnabled {
                CompactRow(title: L10n.text("Time range"), compact: true) {
                    HStack(spacing: 5) {
                        hourPicker(label: L10n.text("Start hour"), selection: Binding(
                            get: { appState.preferences.quietHoursStartHour },
                            set: { appState.setQuietHoursStart(hour: $0) }
                        ))
                        Text("–")
                            .fixedSize()
                            .font(.system(size: 12))
                            .foregroundStyle(ColorTokens.fog)
                        hourPicker(label: L10n.text("End hour"), selection: Binding(
                            get: { appState.preferences.quietHoursEndHour },
                            set: { appState.setQuietHoursEnd(hour: $0) }
                        ))
                    }
                }
                if appState.preferences.quietHoursStartHour == appState.preferences.quietHoursEndHour {
                    Text(L10n.text("Quiet all day (same start and end)"))
                        .font(.caption).foregroundStyle(.yellow)
                }
                CompactRow(title: L10n.text("Quiet-hours mode"), compact: true) {
                    Picker(L10n.text("Quiet-hours mode"), selection: Binding(
                        get: { appState.preferences.quietHoursMode },
                        set: { appState.setQuietHoursMode($0) }
                    )) {
                        ForEach(QuietHoursMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                }
            }

            RowDivider()

            setting(L10n.text("Open at login"), value: appState.launchAtLoginEnabled, set: { appState.setLaunchAtLogin($0) })
            if appState.showsFallbackPhrases {
                RowDivider()
                disclosureRow
                if showsPhrases {
                    Text(L10n.text("Use only with Accessibility fallback."))
                        .font(.caption).foregroundStyle(ColorTokens.fog)
                    phraseEditor.padding(.vertical, 8)
                }
            }
        }
    }

    private func setting(_ title: String, _ subtitle: String? = nil, value: Bool, set: @escaping @MainActor (Bool) -> Void) -> some View {
        CompactRow(title: title, subtitle: subtitle, compact: compact) {
            MiniToggle(label: title, isOn: Binding(get: { value }, set: { updated in set(updated) }))
        }
    }

    private var disclosureRow: some View {
        Button {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) { showsPhrases.toggle() }
        } label: {
            HStack(spacing: 6) {
                Text(L10n.text("Custom attention phrases"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ColorTokens.textPrimary)

                if !appState.preferences.customAttentionPhrases.isEmpty {
                    Text("\(appState.preferences.customAttentionPhrases.count)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(ColorTokens.fog)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.07), in: Capsule())
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(ColorTokens.fog)
                    .rotationEffect(.degrees(showsPhrases ? 90 : 0))
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(showsPhrases ? L10n.text("Expanded") : L10n.text("Collapsed"))
    }

    private var phraseEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField(L10n.text("Add a phrase…"), text: $newPhrase)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .onSubmit(addPhrase)

                Button(L10n.text("Add"), action: addPhrase)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(newPhrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            ForEach(appState.preferences.customAttentionPhrases, id: \.self) { phrase in
                HStack(spacing: 8) {
                    Text(phrase)
                        .font(.system(size: 12))
                        .foregroundStyle(ColorTokens.textPrimary)
                    Spacer()
                    Button {
                        appState.removeAttentionPhrase(phrase)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.text("Remove phrase"))
                    .accessibilityLabel(L10n.format("Remove %@", phrase))
                    .foregroundStyle(ColorTokens.fog)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.04), in: Capsule())
            }
        }
    }

    private func addPhrase() {
        appState.addAttentionPhrase(newPhrase)
        newPhrase = ""
    }

    private func hourPicker(label: String, selection: Binding<Int>) -> some View {
        Picker(label, selection: selection) {
            ForEach(hours, id: \.self) { hour in
                Text(String(format: "%02d:00", hour)).tag(hour)
            }
        }
        .labelsHidden()
        .controlSize(.small)
        .frame(width: 75)
    }
}
