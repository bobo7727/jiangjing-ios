import SwiftUI

extension StoreManager.Notice {
    var text: String {
        switch self {
        case .tipThanks: return L10n.storeNoticeTipThanks
        case .pending: return L10n.storeNoticePending
        case .failed: return L10n.storeNoticeFailed
        case .unverified: return L10n.storeNoticeUnverified
        case .unavailable: return L10n.storeNoticeUnavailable
        case .restoreNone: return L10n.storeNoticeRestoreNone
        case .restored: return L10n.storeNoticeRestored
        case .proUnlocked: return L10n.storeNoticeProUnlocked
        }
    }
}

/// Pro first, then the voluntary tip as the quieter choice. A tip never unlocks anything and never touches Pro state.
@MainActor
struct SupportView: View {
    @EnvironmentObject private var store: StoreManager
    @Environment(\.dismiss) private var dismiss
    /// The last thing tapped was the tip, so its outcome belongs beside the tip button and not in the Pro card.
    @State private var tipTapped = false

    private var noticeIsForTip: Bool { tipTapped || store.notice == .tipThanks }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    proSection
                    Divider()
                    Text(L10n.supportBody)
                    tipSection
                    if noticeIsForTip, let notice = store.notice, !notice.text.isEmpty {
                        Text(notice.text)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CraftColor.amber)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    Text(L10n.supportNotRestorable)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
            }
            .navigationTitle(L10n.supportTitle)
            .toolbar { Button(L10n.actionClose) { dismiss() } }
        }
        .onAppear { store.notice = nil }
        .task {
            if store.loadState == .idle || store.loadState == .unavailable { await store.loadProducts() }
        }
    }

    private func noticeStarts(forTip: Bool) {
        store.notice = nil
        tipTapped = forTip
    }

    private var proSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.supportProTitle).font(.system(.title3, design: .rounded).weight(.bold))
            if store.showsProOffer { Text(L10n.supportProBody) }
            ProPurchaseSection(showsNotice: !noticeIsForTip) { noticeStarts(forTip: false) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .modifier(ProCardBackground())
    }

    @ViewBuilder
    private var tipSection: some View {
        switch store.loadState {
        case .idle, .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text(L10n.supportLoading).foregroundStyle(.secondary)
            }
        case .unavailable:
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.storeNoticeUnavailable).foregroundStyle(.secondary)
                Button(L10n.storeRetry) { Task { await store.loadProducts() } }
                    .buttonStyle(CraftButtonStyle(prominent: false))
            }
        case .ready:
            if let tip = store.tipProduct {
                Button {
                    noticeStarts(forTip: true)
                    Task { await store.buyTip() }
                } label: {
                    Text(String(format: L10n.supportTipButton, tip.displayPrice))
                }
                .buttonStyle(CraftButtonStyle(prominent: false))
                .disabled(store.busy)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.storeNoticeUnavailable).foregroundStyle(.secondary)
                    Button(L10n.storeRetry) { Task { await store.loadProducts() } }
                        .buttonStyle(CraftButtonStyle(prominent: false))
                }
            }
        }
    }
}
