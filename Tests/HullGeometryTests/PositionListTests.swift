import XCTest
@testable import HullGeometry

final class PositionListTests: XCTestCase {
    func testParsesSemicolonAndSpaces() {
        XCTAssertEqual(PositionList.parse("0,5 ; 2 ; 4,2"), [0.5, 2, 4.2])
        XCTAssertEqual(PositionList.parse("0.5 2 4.2"), [0.5, 2, 4.2])
    }

    func testTreatsCommaAsDecimalMark() {
        XCTAssertEqual(PositionList.parse("1,25"), [1.25])
        XCTAssertEqual(PositionList.parse("3,5;7,25"), [3.5, 7.25])
    }

    func testEmptyTextGivesNil() {
        XCTAssertNil(PositionList.parse(""))
        XCTAssertNil(PositionList.parse("   \n  "))
    }

    func testInvalidTokenGivesEmptyArray() {
        XCTAssertEqual(PositionList.parse("1 ; abc ; 3"), [])
        XCTAssertEqual(PositionList.parse("nan"), [])
        XCTAssertEqual(PositionList.parse("inf"), [])
    }

    func testConvertsMetersToModelUnitsAndSorts() {
        let scale = HullScale(metersPerUnit: 2)
        XCTAssertEqual(PositionList.toModelUnits([4, 2], scale: scale), [1, 2])
    }

    func testUncalibratedScaleKeepsValues() {
        XCTAssertEqual(PositionList.toModelUnits([3, 1], scale: .identity), [1, 3])
    }
}
