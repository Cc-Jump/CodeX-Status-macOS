import SwiftUI

struct QuotaSection: View {
    @ObservedObject var store: QuotaStore

    var body: some View {
        let quota = store.icon
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    usage(quota)
                    Spacer(minLength: 0)
                    credits(quota)
                    refreshButton
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        usage(quota)
                        Spacer()
                        refreshButton
                    }
                    credits(quota)
                }
            }
        }
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
    }

    private func usage(_ quota: IdleQuotaValue) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().stroke(.white.opacity(0.23), lineWidth: 2.5)
                if let fraction = quota.fraction {
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(meterColor(quota.tone), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .frame(width: 19, height: 19)
            .frame(width: 24)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(L10n.text("Remaining quota")) · \(quota.remainingText)")
                    .font(.system(size: 14, weight: .medium)).monospacedDigit()
                    .accessibilityLabel(L10n.text("Remaining quota"))
                    .accessibilityValue(quota.remaining == nil ? L10n.text("Not provided") : quota.remainingText)
                Text(resetLine)
                    .font(.system(size: 11.5, weight: .regular)).monospacedDigit()
                    .foregroundStyle(ColorTokens.fog)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(store.error ?? L10n.text("Local time"))
            }
        }
    }

    private var resetLine: String {
        if store.isLoading && store.icon.remaining == nil { return L10n.text("Loading quota…") }
        if store.icon.remaining == nil, let failure = store.failure {
            return failure == .missingCLI
                ? L10n.text("Codex not found") : L10n.text("Quota unavailable; retrying")
        }
        return L10n.format("Next reset %@", store.nextResetText)
    }

    private func credits(_ quota: IdleQuotaValue) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(quota.resetCredits == nil ? "—" : quota.resetText)
                .font(.system(size: 13, weight: .medium)).monospacedDigit()
            Text(L10n.text("Reset cards"))
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(ColorTokens.fog)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("Reset cards"))
        .accessibilityValue(quota.resetText)
    }

    private func meterColor(_ tone: IdleQuotaTone) -> Color {
        switch tone {
        case .critical: ColorTokens.coral
        case .warning: .yellow
        case .normal, .unknown: .white
        }
    }

    private var refreshButton: some View {
        Button { store.refresh() } label: {
            ZStack {
                if store.isLoading { ProgressView().controlSize(.mini) }
                else { Image(systemName: "arrow.clockwise").font(.system(size: 14, weight: .medium)) }
            }
            .frame(width: 27, height: 27)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(store.error == nil ? ColorTokens.fog : .yellow)
        .disabled(store.isLoading)
        .help(store.error ?? L10n.text("Refresh quota"))
        .accessibilityLabel(L10n.text("Refresh quota"))
        .accessibilityValue(store.isLoading ? L10n.text("Loading quota…") : (store.error ?? ""))
    }
}
