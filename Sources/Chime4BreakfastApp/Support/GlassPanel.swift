import SwiftUI

struct SectionBlock<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
            }
            .font(.system(size: 13.5, weight: .semibold))
            .padding(.top, 13)
            .padding(.bottom, 8)
            content
        }
        .padding(.bottom, 10)
    }
}

struct CompactRow<Trailing: View>: View {
    let title: String
    var subtitle: String?
    var compact = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ColorTokens.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(ColorTokens.fog)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 2)
            trailing
        }
        .padding(.vertical, compact ? 4.5 : 8)
    }
}

struct RowDivider: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.15))
            .frame(height: 1 / displayScale)
            .accessibilityHidden(true)
    }
}

struct MiniToggle: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(label, isOn: $isOn)
            .labelsHidden()
            .accessibilityLabel(label)
            .toggleStyle(.switch)
            .environment(\.controlActiveState, .key)
            .controlSize(.small)
            .tint(ColorTokens.electricBlue)
            // Accessory popovers can be visually inactive while clickable.
            // Keep the system switch and preserve a distinct on-state there.
            .background {
                if isOn {
                    Capsule().inset(by: 1.5).fill(ColorTokens.electricBlue.opacity(0.88))
                }
            }
    }
}

/// A compact native menu with the same value alignment as the preview buttons.
struct ValueMenu<Selection: Hashable, Options: View>: View {
    let title: String
    let value: String
    @Binding var selection: Selection
    @ViewBuilder var options: Options

    var body: some View {
        Menu {
            Picker(title, selection: $selection) { options }
                .pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Text(value).font(.system(size: 12.5, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .medium))
            }
            .frame(minHeight: 26)
            .contentShape(Rectangle())
        }
        .foregroundStyle(ColorTokens.fog)
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(title)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
