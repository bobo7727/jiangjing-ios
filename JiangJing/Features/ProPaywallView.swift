import SwiftUI

/// Pro purchase controls shared by the paywall and the Support page.
/// While the purchase status is unknown it offers retry/restore only, never a purchase button.
@MainActor
struct ProPurchaseSection: View {
    @EnvironmentObject private var store: StoreManager
    var showsNotice = true
    /// Called when the user taps buy or restore, before it starts.
    var onAction: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch store.proStatus {
            case .unlocked:
                Text(L10n.proUnlocked).font(.headline).foregroundStyle(CraftColor.amber)
            case .unknown:
                Text(L10n.labelCheckFailed).foregroundStyle(.secondary)
                Button(L10n.storeRetry) { Task { await store.refreshEntitlements() } }
                    .buttonStyle(CraftButtonStyle())
                restoreButton
            case .locked:
                purchaseButton
                restoreButton
            }
            // `.proUnlocked` says the same as the unlocked state above.
            if showsNotice, let notice = store.notice, notice != .proUnlocked, !notice.text.isEmpty {
                Text(notice.text)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CraftColor.amber)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .task {
            if store.loadState == .idle || store.loadState == .unavailable { await store.loadProducts() }
        }
    }

    @ViewBuilder
    private var purchaseButton: some View {
        switch store.loadState {
        case .idle, .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text(L10n.supportLoading).foregroundStyle(.secondary)
            }
        case .unavailable:
            Text(L10n.storeNoticeUnavailable).foregroundStyle(.secondary)
            Button(L10n.storeRetry) { Task { await store.loadProducts() } }
                .buttonStyle(CraftButtonStyle(prominent: false))
        case .ready:
            if let pro = store.proProduct {
                Button {
                    onAction()
                    Task { await store.buyPro() }
                } label: {
                    Text(String(format: L10n.proUnlock, pro.displayPrice))
                }
                .buttonStyle(CraftButtonStyle())
                .disabled(store.busy)
            } else {
                Text(L10n.storeNoticeUnavailable).foregroundStyle(.secondary)
                Button(L10n.storeRetry) { Task { await store.loadProducts() } }
                    .buttonStyle(CraftButtonStyle(prominent: false))
            }
        }
    }

    private var restoreButton: some View {
        Button(L10n.proRestore) {
            onAction()
            Task { await store.restore() }
        }
        .buttonStyle(CraftButtonStyle(prominent: false))
        .disabled(store.busy)
    }
}

/// The Pro entry in the camera screen's top row, beside the existing buttons. It says what Pro adds and what it
/// costs, and shrinks instead of covering more of the view when space is short.
@MainActor
struct ProHeaderButton: View {
    @EnvironmentObject private var store: StoreManager
    /// After the user has seen the Pro page, only the short form stays.
    let compact: Bool
    let action: () -> Void

    var body: some View {
        if store.showsProOffer {
            Button(action: action) {
                label
                    .padding(.vertical, 4)
                    .foregroundStyle(.black)
                    .frame(minWidth: 44, minHeight: 50)
                    .background(CraftColor.amber, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Part of the row above the live view: larger sizes would cover too much of it. The Pro page scales fully.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .accessibilityLabel([L10n.supportProTitle, L10n.proEntryTitle, priceSentence].joined(separator: ". "))
            .accessibilityShowsLargeContentViewer {
                Text(shortText)
            }
            .task { await store.retryMissingPrice() }
        }
    }

    @ViewBuilder
    private var label: some View {
        if compact {
            ViewThatFits(in: .horizontal) {
                line(shortText)
                line("Pro")
            }
        } else {
            ViewThatFits(in: .horizontal) {
                full(title: .headline, detail: .subheadline)
                full(title: .subheadline, detail: .footnote)
                line(shortText)
                line("Pro")
            }
        }
    }

    private func full(title: Font, detail: Font) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.proEntryTitle).font(title.weight(.bold))
            Text(ProOffer.text(price: store.proProduct?.displayPrice,
                               priced: L10n.proEntryPrice, plain: L10n.proEntryNoPrice))
                .font(detail.weight(.semibold))
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(.headline.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 12)
    }

    private var priceSentence: String {
        ProOffer.text(price: store.proProduct?.displayPrice, priced: L10n.proPriceOnce, plain: L10n.proPriceNone)
    }

    private var shortText: String {
        ProOffer.text(price: store.proProduct?.displayPrice, priced: "Pro · %@", plain: L10n.supportProTitle)
    }
}

/// A high-contrast Pro card used where the label feature is offered. The whole card is one button.
@MainActor
struct ProOfferCard: View {
    @EnvironmentObject private var store: StoreManager
    let title: String
    let systemImage: String
    let detail: String
    /// With and without StoreKit's price; `priced` has one `%@`.
    let priced: String
    let plain: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Label(title, systemImage: systemImage)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                    Spacer(minLength: 0)
                    Text("PRO")
                        .font(.subheadline.weight(.heavy))
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(CraftColor.amber, in: Capsule())
                        .foregroundStyle(.black)
                }
                Text(detail).font(.subheadline.weight(.medium))
                Text(ProOffer.text(price: store.proProduct?.displayPrice, priced: priced, plain: plain))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(CraftColor.amber)
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .modifier(ProCardBackground())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task { await store.retryMissingPrice() }
    }
}

struct ProCardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(CraftColor.ink, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(CraftColor.amber, lineWidth: 2)
            }
    }
}

extension StoreManager {
    /// Entries stay visible without a price; showing one again is a chance to fetch it.
    func retryMissingPrice() async {
        if loadState == .unavailable { await loadProducts() }
    }
}

/// Opened only by a tap: on a Pro entry, or on "export" for a label while Pro is confirmed locked.
/// Never at launch, never in the capture chain.
@MainActor
struct ProPaywallView: View {
    @EnvironmentObject private var store: StoreManager
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ProOffer.seenKey) private var proEntrySeen = false
    var onUnlocked: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(L10n.proTitle).font(.system(.title, design: .rounded).weight(.bold))
                    Text(L10n.proBody).font(.title3)
                    Text(L10n.proHowTo)
                    Text(L10n.proStillFree).foregroundStyle(.secondary)
                    ProPurchaseSection()
                    Button(L10n.proNotNow) { dismiss() }
                        .buttonStyle(CraftButtonStyle(prominent: false))
                }
                .padding(24)
            }
            .toolbar { Button(L10n.actionClose) { dismiss() } }
        }
        .onAppear {
            store.notice = nil
            proEntrySeen = true
        }
        .onChange(of: store.proStatus) { status in
            if status == .unlocked { onUnlocked() }
        }
    }
}
