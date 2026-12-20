import XCTest
@testable import UnduhKu

final class DownloadLogicTests: XCTestCase {

    func testPlanSegmentsCoversWholeFile() {
        let segs = DownloadLogic.planSegments(total: 1000, connections: 4)
        XCTAssertEqual(segs.count, 4)
        XCTAssertEqual(segs.first?.start, 0)
        XCTAssertEqual(segs.last?.end, 999)
        XCTAssertEqual(segs.reduce(0) { $0 + $1.length }, 1000)
        for i in 1..<segs.count {
            XCTAssertEqual(segs[i].start, segs[i - 1].end + 1)
        }
    }

    func testPlanSegmentsEdgeCases() {
        XCTAssertTrue(DownloadLogic.planSegments(total: 0, connections: 4).isEmpty)
        XCTAssertEqual(DownloadLogic.planSegments(total: 5, connections: 8).count, 5)
        XCTAssertEqual(DownloadLogic.planSegments(total: 100, connections: 1).count, 1)
        let uneven = DownloadLogic.planSegments(total: 10, connections: 3)
        XCTAssertEqual(uneven.reduce(0) { $0 + $1.length }, 10)
        XCTAssertEqual(uneven.last?.end, 9)
    }

    func testFileNameFromContentDisposition() {
        XCTAssertEqual(
            DownloadLogic.fileName(fromContentDisposition: "attachment; filename=\"film saya.mp4\""),
            "film saya.mp4")
        XCTAssertEqual(
            DownloadLogic.fileName(fromContentDisposition: "attachment; filename*=UTF-8''laporan%20akhir.pdf"),
            "laporan akhir.pdf")
        XCTAssertNil(DownloadLogic.fileName(fromContentDisposition: nil))
        XCTAssertNil(DownloadLogic.fileName(fromContentDisposition: "inline"))
    }

    func testFileNameFromURL() {
        XCTAssertEqual(DownloadLogic.fileName(from: URL(string: "https://x.com/a/file%20saya.zip?token=1")!),
                       "file saya.zip")
        XCTAssertEqual(DownloadLogic.fileName(from: URL(string: "https://x.com/")!), "unduhan")
    }

    func testUniqueFileName() {
        XCTAssertEqual(DownloadLogic.uniqueFileName("a.zip", existing: []), "a.zip")
        XCTAssertEqual(DownloadLogic.uniqueFileName("a.zip", existing: ["a.zip"]), "a (1).zip")
        XCTAssertEqual(DownloadLogic.uniqueFileName("a.zip", existing: ["a.zip", "a (1).zip"]), "a (2).zip")
        XCTAssertEqual(DownloadLogic.uniqueFileName("README", existing: ["README"]), "README (1)")
    }

    func testFormatting() {
        XCTAssertFalse(DownloadLogic.formatBytes(1_500_000).isEmpty)
        XCTAssertTrue(DownloadLogic.formatSpeed(0).contains("/s"))
        XCTAssertEqual(DownloadLogic.formatETA(remainingBytes: 600, bytesPerSecond: 10), "01:00")
        XCTAssertEqual(DownloadLogic.formatETA(remainingBytes: 0, bytesPerSecond: 0), "--:--")
    }

    func testDownloadableDetection() {
        XCTAssertTrue(DownloadLogic.isDownloadableURL(URL(string: "https://x.com/a.zip")!))
        XCTAssertFalse(DownloadLogic.isDownloadableURL(URL(string: "https://x.com/halaman")!))
        XCTAssertTrue(DownloadLogic.isDownloadableMIME("application/zip"))
        XCTAssertFalse(DownloadLogic.isDownloadableMIME("text/html; charset=utf-8"))
    }
}
