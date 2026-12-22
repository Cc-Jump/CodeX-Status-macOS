import AppKit
import SwiftUI

struct MenuBarPopoverView: View {
    static let preferredSize = NSSize(width: 332, height: 310)
    private static let footerHeight: CGFloat = 46

    let quotaStore: QuotaStore?
    @EnvironmentObject private var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var atSettings = false
    private enum Anchor { case overview, rules }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        overview.id(Anchor.overview)
                        RowDivider()
                        RulesSection()
                            .frame(minHeight: Self.preferredSize.height - Self.footerHeight, alignment: .top)
                            .id(Anchor.rules)
                    }
                    .padding(.horizontal, 14)
                }
                .trackSettingsVisibility($atSettings)
                RowDivider().padding(.horizontal, 14)
                footer(proxy)
            }
            .onAppear {
                proxy.scrollTo(Anchor.overview, anchor: .top)
                atSettings = false
                appState.acknowledgeAttention()
                appState.refreshBannerAccessIfNeeded()
            }
        }
        .frame(width: Self.preferredSize.width)
        .frame(idealHeight: Self.preferredSize.height, maxHeight: .infinity)
        .background(Color(white: 0.20).opacity(reduceTransparency ? 1 : 0.18))
        .preferredColorScheme(.dark)
        .foregroundStyle(ColorTokens.textPrimary)
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let quotaStore {
                QuotaSection(store: quotaStore)
                RowDivider()
            }
            StatusBanner()
            AppToggleSection()
            RowDivider()
            GlowSection()
            RowDivider()
            SoundSection()
        }
        .frame(minHeight: Self.preferredSize.height - Self.footerHeight, alignment: .top)
    }

    private func footer(_ proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 10) {
            Button {
                let target: Anchor = atSettings ? .overview : .rules
                if #unavailable(macOS 15) { atSettings.toggle() }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    proxy.scrollTo(target, anchor: .top)
                }
            } label: {
                Label(atSettings ? L10n.text("Back to top") : L10n.text("Settings…"),
                      systemImage: atSettings ? "arrow.up.circle" : "gearshape")
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .font(.system(size: 13, weight: .medium))
            Text(Self.version)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .help("CodeX Status")
            Menu {
                if appState.status == .permissionRequired {
                    Button(L10n.text("Test alert")) { appState.runSetupTest(for: .codex) }
                }
                ForEach(GlowPreviewColor.allCases) { color in
                    Button(L10n.format("Preview %@", color.title)) {
                        appState.previewGlow(for: color)
                    }
                    .disabled(!appState.preferences.screenGlowEnabled)
                }
                Divider()
                RecentActivityMenu()
                Divider()
                Button(L10n.text("Quit CodeX Status")) { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 28)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L10n.text("More"))
            .accessibilityLabel(L10n.text("More"))
        }
        .foregroundStyle(ColorTokens.fog)
        .frame(height: Self.footerHeight)
        .padding(.horizontal, 15)
    }

    private static let version: String = {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        guard let build = info?["CFBundleVersion"] as? String else { return version }
        return "\(version) (\(build))"
    }()
}

private extension View {
    @ViewBuilder
    func trackSettingsVisibility(_ visible: Binding<Bool>) -> some View {
        if #available(macOS 15, *) {
            onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y > geometry.containerSize.height * 0.55
            } action: { _, isVisible in
                visible.wrappedValue = isVisible
            }
        } else {
            self
        }
    }
}
