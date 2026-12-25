import SwiftUI
import UIKit
import XCTest
@testable import JiangJing

/// Puts the real screens on a Simulator: `testShowPages` so `scripts/capture_screenshots.py` can photograph them
/// (skipped unless that script has left a `pages.json` for this Simulator), and
/// `testCameraControlsAreVisibleAndApart`, which runs everywhere, to measure where the camera controls are.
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

    private final class Measured: @unchecked Sendable { var frames: [String: CGRect] = [:] }

    private let bundle = "com.jiangjing.magnifier"
    private let seenKey = ProOffer.seenKey
    private let fullEntry = "1-camera-full"
    private var repo: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    func testCameraControlsAreVisibleAndApart() async throws {
        let scene = try foregroundScene()
        let screen = screenSize(of: scene)
        let picture = Self.benchPicture(size: screen)
        let media = try makeMedia()
        let photo = try await makePhoto(picture, in: media)
        UserDefaults.standard.set(false, forKey: seenKey)
        defer { UserDefaults.standard.removeObject(forKey: seenKey) }

        // The device itself, then the narrowest screens: iPhone SE and iPhone SE with Display Zoom.
        let sizes = [screen] + [CGSize(width: 375, height: 667), CGSize(width: 320, height: 568)]
            .filter { $0.width < screen.width || $0.height < screen.height }
            .filter { $0.width <= screen.width && $0.height <= screen.height }
        for size in sizes {
            for price in ["$2.99", "US$2.99", "¥1,234", "NT$1,234.00", "IDR 49.000,00", nil] {
                let store = await makeStore(owned: false, products: price.map { [Self.pro(price: $0)] } ?? [])
                let camera = CameraController(library: media, screenshotPicture: picture)
                try await checkLayout(camera, store, scene, size, offersPro: true, "price \(price ?? "missing")")
            }
            let store = await makeStore(owned: false, products: [Self.pro(price: "$2.99")])
            let frozen = CameraController(library: media, screenshotPicture: picture)
            frozen.frozenPhoto = photo
            try await checkLayout(frozen, store, scene, size, offersPro: false, "frozen photo")
            let large = CameraController(library: media, screenshotPicture: picture)
            try await checkLayout(large, store, scene, size, text: .xxLarge, offersPro: true, "larger text")
        }
        let store = await makeStore(owned: false, products: [Self.pro(price: "$2.99")])
        let camera = CameraController(library: media, screenshotPicture: picture)
        try await checkLayout(camera, store, scene, screen, text: .accessibility5, offersPro: true, "largest text")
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

        let scene = try foregroundScene()
        let picture = Self.benchPicture(size: screenSize(of: scene))
        let media = try makeMedia()
        let photo = try await makePhoto(picture, in: media)
        let products = try configuredProducts()
        let free = await makeStore(owned: false, products: products)
        let owned = await makeStore(owned: true, products: products)
        let yen = await makeStore(owned: false, products: [Self.pro(price: "¥1,234")])
        XCTAssertTrue(free.showsProOffer)
        XCTAssertFalse(owned.showsProOffer)
        XCTAssertNotNil(free.proProduct, "the purchase page must show a price")
        LabelPreferences.save(LabelStyle(name: "Ana Studio", showDate: true, position: .bottomLeft))

        for page in request.pages {
            UserDefaults.standard.set(![fullEntry, "8-camera-long-price"].contains(page), forKey: seenKey)
            let camera = CameraController(library: media, screenshotPicture: picture)
            var store = free
            var sheet: AnyView?
            switch page {
            case fullEntry, "2-camera-short":
                break
            case "8-camera-long-price":
                store = yen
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

            let measured = Measured()
            let root = hostCamera(camera, store, measured)
            let window = show(root, in: scene)
            if let sheet { root.present(host(sheet, store), animated: false) }
            try await pause(2)
            if sheet == nil {
                assertLayout(measured.frames, in: root, offersPro: store.showsProOffer && camera.frozenPhoto == nil, page)
            }
            try await photograph(page, in: exchange)
            if let view = root.presentedViewController?.view {
                try await photographRest(of: page, in: view, exchange: exchange)
            } else {
                XCTAssertNil(sheet, "\(page) was not presented")
            }
            root.presentedViewController?.dismiss(animated: false)
            hide(window)
        }
        UserDefaults.standard.removeObject(forKey: seenKey)
        LabelPreferences.save(LabelStyle())
    }

    // MARK: - Layout

    private func checkLayout(_ camera: CameraController, _ store: StoreManager, _ scene: UIWindowScene, _ size: CGSize,
                             text: DynamicTypeSize? = nil, offersPro: Bool, _ what: String) async throws {
        let measured = Measured()
        let root = hostCamera(camera, store, measured, text: text)
        let window = show(root, in: scene, size: size)
        defer { hide(window) }
        // Wait until the controls are laid out and have stopped moving.
        var last: [String: CGRect] = [:]
        for _ in 0..<25 {
            try await pause(0.2)
            if measured.frames["controls"] != nil, measured.frames == last { break }
            last = measured.frames
        }
        assertLayout(measured.frames, in: root, offersPro: offersPro, "\(what), \(Int(size.width))x\(Int(size.height))")
    }

    /// Nothing under the status bar, Dynamic Island or home indicator, and Pro on top of no other control.
    private func assertLayout(_ frames: [String: CGRect], in root: UIViewController, offersPro: Bool, _ what: String) {
        let safe = root.view.bounds.inset(by: root.view.safeAreaInsets)
        for name in ["header", "zoom", "sound", "controls"] + (offersPro ? ["pro"] : []) {
            guard let frame = frames[name] else {
                XCTFail("\(what): \(name) is not on screen")
                continue
            }
            XCTAssertGreaterThanOrEqual(frame.minY, safe.minY - 0.5, "\(what): \(name) is above the safe area")
            XCTAssertLessThanOrEqual(frame.maxY, safe.maxY + 0.5, "\(what): \(name) is below the safe area")
            XCTAssertGreaterThanOrEqual(frame.minX, safe.minX - 0.5, "\(what): \(name) is cut off")
            XCTAssertLessThanOrEqual(frame.maxX, safe.maxX + 0.5, "\(what): \(name) is cut off")
        }
        if let header = frames["header"], let zoom = frames["zoom"] {
            XCTAssertFalse(header.intersects(zoom), "\(what): the icons \(header) cover the zoom reading \(zoom)")
        }
        guard let pro = frames["pro"] else { return }
        XCTAssertTrue(offersPro, "\(what): Pro must not be offered here")
        XCTAssertGreaterThanOrEqual(min(pro.width, pro.height), 44, "\(what): Pro is too small to tap")
        for name in ["header", "zoom", "sound"] {
            if let other = frames[name] {
                XCTAssertFalse(pro.intersects(other), "\(what): Pro \(pro) covers \(name) \(other)")
            }
        }
    }

    // MARK: - Windows

    private func foregroundScene() throws -> UIWindowScene {
        try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    }

    private func screenSize(of scene: UIWindowScene) -> CGSize {
        scene.windows.first?.bounds.size ?? scene.screen.bounds.size
    }

    private func show(_ root: UIViewController, in scene: UIWindowScene, size: CGSize? = nil) -> UIWindow {
        let window = UIWindow(windowScene: scene)
        if let size { window.frame = CGRect(origin: .zero, size: size) }
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = root
        window.makeKeyAndVisible()
        return window
    }

    private func hide(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    private func hostCamera(_ camera: CameraController, _ store: StoreManager, _ measured: Measured,
                            text: DynamicTypeSize? = nil) -> UIViewController {
        let screen = MagnifierScreen(screenshotModel: camera)
            .onPreferenceChange(ControlFrames.self) { measured.frames = $0 }
        if let text { return host(screen.dynamicTypeSize(text), store) }
        return host(screen, store)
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

    private static func pro(price: String) -> ProductInfo {
        ProductInfo(id: StoreCatalog.proID, displayName: "", description: "", displayPrice: price)
    }

    private func configuredProducts() throws -> [ProductInfo] {
        let file = repo.appendingPathComponent("StoreKitConfig/JiangJing.storekit")
        let config = try JSONDecoder().decode(StoreKitConfig.self, from: Data(contentsOf: file))
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        return try config.products.map { item in
            let price = try XCTUnwrap(formatter.string(from: NSDecimalNumber(string: item.displayPrice)))
            return ProductInfo(id: item.productID, displayName: "", description: "", displayPrice: price)
        }
    }

    private func makeStore(owned: Bool, products: [ProductInfo]) async -> StoreManager {
        let backend = MockStoreBackend()
        backend.set(products: products)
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
