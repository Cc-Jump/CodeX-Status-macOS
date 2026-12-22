import SwiftUI

struct GlowSection: View {
    @EnvironmentObject private var state: AppState
    @State private var draft: Double?
    private var isOn: Bool { state.preferences.screenGlowEnabled }
    private var intensity: Double { draft ?? state.preferences.glowIntensity }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sun.max.fill")
                .font(.system(size: 15))
                .frame(width: 24)
                .foregroundStyle(isOn ? .white : ColorTokens.fog)
                .accessibilityHidden(true)
            Text(L10n.text("Glow"))
                .font(.system(size: 13))
            Slider(value: Binding(
                get: { intensity },
                set: { value in
                    if draft == nil { state.setGlowIntensity(value) }
                    else { draft = value }
                }
            ), in: 0.2...1, onEditingChanged: { editing in
                if editing { draft = state.preferences.glowIntensity }
                else { commit() }
            })
            .environment(\.controlActiveState, .key)
            .tint(.white)
            .controlSize(.small)
            .accessibilityLabel(L10n.text("Intensity"))
            .accessibilityValue(percentage)
            .disabled(!isOn)
            Text(isOn ? percentage : L10n.text("Off"))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(ColorTokens.fog)
                .frame(width: 37, alignment: .trailing)
                .accessibilityHidden(true)
            Button { state.setScreenGlowEnabled(!isOn) } label: {
                Image(systemName: "power")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isOn ? ColorTokens.electricBlue : ColorTokens.fog)
                    .frame(width: 27, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.text("Glow when you're away"))
            .accessibilityValue(isOn ? L10n.text("On") : L10n.text("Off"))
            .help(L10n.text("Glow when you're away"))
        }
        .frame(minHeight: 47)
        .help(L10n.text("Blue for completion, orange for attention"))
        .onDisappear { commit() }
    }

    private var percentage: String { "\(Int((intensity * 100).rounded()))%" }

    private func commit() {
        if let draft { state.setGlowIntensity(draft) }
        draft = nil
    }
}
