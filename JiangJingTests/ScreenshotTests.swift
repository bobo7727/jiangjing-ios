import SwiftUI
import UIKit
import XCTest
@testable import JiangJing

/// Puts the real screens on a Simulator so `scripts/capture_screenshots.py` can photograph them.
/// Skipped everywhere else: it runs only when that script has left a `pages.json` for this Simulator.
///
/// Test data: a drawn picture instead of the camera, purchase states from `MockStoreBackend`, and prices from
/// the repository's StoreKit configuration. The views themselves are the shipping ones.
@MainActor
final class ScreenshotTests: XCTestCase {
    private struct Request: Decodable {
        let language: String
        let largeText: Bool
        let pages: [String]
    }

    private struct StoreKitConfig: Decodable {
        struct Item: Decodable {
            let productID: String
            let displayPrice: String
        }
        let products: [Item]
    }

    private let bundle = "com.jiangjing.magnifier"
    private let seenKey = "pro.entry.seen"
    private var repo: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    func testShowPages() async throws {
        let udid = ProcessInfo.processInfo.environment["SIMULATOR_UDID"] ?? "none"
        let exchange = repo.appendingPathComponent("build/screenshots-work/\(udid)")
        guard let data = try? Data(contentsOf: exchange.appendingPathComponent("pages.json")) else {
            throw XCTSkip("Only used by scripts/capture_screenshots.py")
        }
        let request = try JSONDecoder().decode(Request.self, from: data)
        XCTAssertEqual(Bundle.main.preferredLocalizations.first, request.language)
        XCTAssertEqual(UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory, request.largeText)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let size = scene.windows.first?.bounds.size ?? scene.screen.bounds.size
        let picture = Self.benchPicture(size: size)
        let media = try makeMedia()
        let photo = try await makePhoto(picture, in: media)
        let free = try await makeStore(owned: false)
        let owned = try await makeStore(owned: true)
        XCTAssertTrue(free.showsProOffer)
        XCTAssertFalse(owned.showsProOffer)
        XCTAssertNotNil(free.proProduct, "the purchase page must show a price")
        LabelPreferences.save(LabelStyle(name: "Ana Studio", showDate: true, position: .bottomLeft))

        for page in request.pages {
            UserDefaults.standard.set(page != "1-camera-full", forKey: seenKey)
            let camera = CameraController(library: media, screenshotPicture: picture)
            var store = free
            var sheet: AnyView?
            switch page {
            case "1-camera-full", "2-camera-short":
                break
            case "3-camera-purchased":
                store = owned
            case "4-frozen-photo":
                camera.frozenPhoto = photo
            case "5-label-editor":
                camera.frozenPhoto = photo
                sheet = AnyView(LabelEditorView(photo: photo, media: media) { _ in })
            case "6-support":
                sheet = AnyView(SupportView())
            case "7-purchase":
                sheet = AnyView(ProPaywallView {})
            default:
                XCTFail("Unknown page \(page)")
                continue
            }

            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.overrideUserInterfaceStyle = .dark
            let root = host(MagnifierScreen(screenshotModel: camera), store)
            window.rootViewController = root
            window.makeKeyAndVisible()
            if let sheet { root.present(host(sheet, store), animated: false) }
            try await pause(2)
            try await photograph(page, in: exchange)
            if let view = root.presentedViewController?.view {
                try await photographRest(of: page, in: view, exchange: exchange)
            } else {
                XCTAssertNil(sheet, "\(page) was not presented")
            }
            root.presentedViewController?.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
        UserDefaults.standard.removeObject(forKey: seenKey)
        LabelPreferences.save(LabelStyle())
    }

    // MARK: - Photographing

    /// Same appearance as `JiangJingApp`.
    private func host<Page: View>(_ page: Page, _ store: StoreManager) -> UIViewController {
        UIHostingController(rootView: page
            .preferredColorScheme(.dark)
            .tint(CraftColor.amber)
            .environmentObject(store))
    }

    /// Asks the script on the Mac for a picture of the whole Simulator screen, then waits until it is taken.
    private func photograph(_ name: String, in exchange: URL) async throws {
        let request = exchange.appendingPathComponent("\(name).request")
        try Data().write(to: request)
        for _ in 0..<200 {
            if !FileManager.default.fileExists(atPath: request.path) { return }
            try await pause(0.2)
        }
        XCTFail("No screenshot was taken for \(name)")
    }

    /// Scrolls a sheet that is taller than the screen, so nothing below the fold stays unseen.
    private func photographRest(of page: String, in view: UIView, exchange: URL) async throws {
        guard let scroll = Self.scrollViews(in: view)
            .filter({ $0.bounds.width > view.bounds.width * 0.6 })
            .max(by: { Self.hiddenHeight($0) < Self.hiddenHeight($1) }),
            Self.hiddenHeight(scroll) > 8 else { return }
        let bottom = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
        let step = (scroll.bounds.height - scroll.adjustedContentInset.top - scroll.adjustedContentInset.bottom) * 0.8
        for part in 2...5 {
            let next = min(bottom, scroll.contentOffset.y + step)
            guard next > scroll.contentOffset.y + 1 else { return }
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: next), animated: false)
            try await pause(0.7)
            try await photograph("\(page)-part\(part)", in: exchange)
        }
    }

    private static func hiddenHeight(_ scroll: UIScrollView) -> CGFloat {
        scroll.contentSize.height + scroll.adjustedContentInset.top + scroll.adjustedContentInset.bottom
            - scroll.bounds.height
    }

    private static func scrollViews(in view: UIView) -> [UIScrollView] {
        (view as? UIScrollView).map { [$0] } ?? view.subviews.flatMap { scrollViews(in: $0) }
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    // MARK: - Test data

    private func makeStore(owned: Bool) async throws -> StoreManager {
        let file = repo.appendingPathComponent("StoreKitConfig/JiangJing.storekit")
        let config = try JSONDecoder().decode(StoreKitConfig.self, from: Data(contentsOf: file))
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        let backend = MockStoreBackend()
        backend.set(products: try config.products.map { item in
            let price = try XCTUnwrap(formatter.string(from: NSDecimalNumber(string: item.displayPrice)))
            return ProductInfo(id: item.productID, displayName: "", description: "", displayPrice: price)
        })
        backend.set(entitlements: .completed(owned
            ? [Entitlement(productID: StoreCatalog.proID, bundleID: bundle, isVerified: true, isRevoked: false)]
            : []))
        let store = StoreManager(backend: backend, bundleID: bundle)
        await store.refreshEntitlements()
        await store.loadProducts()
        return store
    }

    private func makeMedia() throws -> MediaLibraryModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("screenshots-\(UUID().uuidString)")
        addTeardownBlock { _ = try? FileManager.default.removeItem(at: directory) }
        return MediaLibraryModel(journal: MediaJournal(directory: directory), isActive: { true }) { _, _ in }
    }

    private func makePhoto(_ picture: UIImage, in media: MediaLibraryModel) async throws -> FrozenPhoto {
        let record = try media.reserve(.photo)
        let url = media.url(for: record)
        try XCTUnwrap(picture.jpegData(compressionQuality: 0.9)).write(to: url)
        media.finish(record.id, complete: true)
        await media.save(record.id)
        return FrozenPhoto(id: record.id, image: picture, fileURL: url)
    }

    /// Stitched fabric with a ring and small print: light and busy, the hard case for text drawn over it.
    private static func benchPicture(size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            UIColor(red: 0.86, green: 0.80, blue: 0.70, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            cg.setLineWidth(1)
            UIColor(red: 0.74, green: 0.67, blue: 0.56, alpha: 1).setStroke()
            for offset in stride(from: CGFloat(0), to: max(size.width, size.height), by: 7) {
                cg.strokeLineSegments(between: [CGPoint(x: offset, y: 0), CGPoint(x: offset, y: size.height),
                                                CGPoint(x: 0, y: offset), CGPoint(x: size.width, y: offset)])
            }
            cg.setLineCap(.round)
            cg.setLineWidth(7)
            UIColor(red: 0.62, green: 0.16, blue: 0.18, alpha: 1).setStroke()
            for y in stride(from: CGFloat(20), to: size.height, by: 34) {
                cg.strokeLineSegments(between: [CGPoint(x: size.width * 0.16, y: y),
                                                CGPoint(x: size.width * 0.16 + 6, y: y + 20)])
            }
            let ring = CGRect(x: size.width * 0.34, y: size.height * 0.26, width: size.width * 0.5, height: size.width * 0.5)
            cg.setLineWidth(20)
            UIColor(red: 0.78, green: 0.58, blue: 0.20, alpha: 1).setStroke()
            cg.strokeEllipse(in: ring)
            cg.setLineWidth(4)
            UIColor(red: 0.98, green: 0.88, blue: 0.60, alpha: 1).setStroke()
            cg.strokeEllipse(in: ring.insetBy(dx: 5, dy: 5))
            ("925  AG  No. 0417" as NSString).draw(
                at: CGPoint(x: ring.minX, y: ring.maxY + 24),
                withAttributes: [.font: UIFont.systemFont(ofSize: 22, weight: .medium), .foregroundColor: UIColor.darkGray])
        }
    }
}
