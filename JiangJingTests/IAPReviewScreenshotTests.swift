import StoreKitTest
import SwiftUI
import UIKit
import XCTest
@testable import JiangJing

/// App Review screenshots for the two in-app purchases: the real pages, with prices from the repo's
/// StoreKit configuration. Test-only; no product code is changed.
@MainActor
final class IAPReviewScreenshotTests: XCTestCase {
    func testRenderPurchasePages() async throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let session = try SKTestSession(contentsOf: repo.appendingPathComponent("StoreKitConfig/JiangJing.storekit"))
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.storefront = "USA"
        session.locale = Locale(identifier: "en_US")

        let store = StoreManager()
        for _ in 0..<15 {
            await store.loadProducts()
            if store.tipProduct != nil && store.proProduct != nil { break }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        await store.refreshEntitlements()

        XCTAssertEqual(store.tipProduct?.displayPrice, "$0.99")
        XCTAssertEqual(store.proProduct?.displayPrice, "$2.99")
        XCTAssertEqual(store.proStatus, .locked)
        XCTAssertEqual(L10n.proRestore, "Restore Purchases")
        guard store.tipProduct != nil, store.proProduct != nil, store.proStatus == .locked else { return }

        let output = repo.appendingPathComponent("build/iap-screenshots")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try await capture(SupportView(), store, to: output.appendingPathComponent("iap-tip-support.png"))
        try await capture(ProPaywallView(onUnlocked: {}), store, to: output.appendingPathComponent("iap-pro-paywall.png"))
    }

    private func capture<Page: View>(_ page: Page, _ store: StoreManager, to url: URL) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(
            rootView: page.environmentObject(store).preferredColorScheme(.dark).tint(CraftColor.amber))
        window.makeKeyAndVisible()
        try await Task.sleep(nanoseconds: 3_000_000_000)

        let format = UIGraphicsImageRendererFormat()
        format.scale = scene.screen.scale
        format.opaque = true
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: url)
        window.isHidden = true
    }
}
