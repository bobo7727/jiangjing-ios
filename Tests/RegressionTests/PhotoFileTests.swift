import XCTest
@testable import CaptureCore

final class PhotoFileTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testRenderedPhotoIsWritten() throws {
        let url = folder.appendingPathComponent("media.jpg")
        let result = PhotoFile.write((image: "image", data: Data([1, 2, 3])), to: url)
        XCTAssertEqual(result, .success("image"))
        XCTAssertEqual(try Data(contentsOf: url), Data([1, 2, 3]))
    }

    func testNoFrameIsNotReady() {
        let url = folder.appendingPathComponent("media.jpg")
        let rendered: (image: String, data: Data)? = nil
        XCTAssertEqual(PhotoFile.write(rendered, to: url), .failure(.notReady))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testFailedFileWriteIsStorageNotReadiness() {
        let url = folder.appendingPathComponent("missing/media.jpg")
        let result = PhotoFile.write((image: "image", data: Data([1])), to: url)
        XCTAssertEqual(result, .failure(.storage))
    }
}
