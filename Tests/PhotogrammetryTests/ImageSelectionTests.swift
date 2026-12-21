import XCTest
@testable import Photogrammetry

final class ImageSelectionTests: XCTestCase {
    private func urls(_ count: Int) -> [URL] {
        (0..<count).map { URL(fileURLWithPath: "/images/\(String(format: "%04d", $0)).jpg") }
    }

    func testKeepsRequestedCount() {
        let selection = ObjectCaptureService.evenlySpaced(urls(440), limit: 150)
        XCTAssertEqual(selection.count, 150)
        XCTAssertEqual(Set(selection).count, 150, "aucune image sélectionnée deux fois")
    }

    func testCoversWholeSequence() {
        let all = urls(440)
        let selection = ObjectCaptureService.evenlySpaced(all, limit: 150)
        XCTAssertEqual(selection.first, all.first)
        XCTAssertEqual(selection.last, all.last)
    }

    func testSpacingIsUniformAndOrdered() {
        let all = urls(440)
        let selection = ObjectCaptureService.evenlySpaced(all, limit: 40)
        let indexes = selection.compactMap { all.firstIndex(of: $0) }
        XCTAssertEqual(indexes.count, 40)
        XCTAssertEqual(indexes, indexes.sorted(), "ordre de la séquence conservé")
        let gaps = zip(indexes.dropFirst(), indexes).map { $0 - $1 }
        let spread = (gaps.max() ?? 0) - (gaps.min() ?? 0)
        XCTAssertLessThanOrEqual(spread, 1, "écarts réguliers")
    }

    func testLimitAboveCountKeepsEverything() {
        let all = urls(90)
        XCTAssertEqual(ObjectCaptureService.evenlySpaced(all, limit: 150), all)
    }

    func testLimitOfOneOrZero() {
        let all = urls(10)
        XCTAssertEqual(ObjectCaptureService.evenlySpaced(all, limit: 1).count, 1)
        XCTAssertEqual(ObjectCaptureService.evenlySpaced(all, limit: 0).count, 0)
    }
}
