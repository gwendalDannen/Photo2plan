import XCTest
import HullGeometry
@testable import Export

final class ExportedScaleTests: XCTestCase {
    private func rectangle() -> [HullSection] {
        [
            HullSection(
                kind: .station,
                position: 1.5,
                points: [SIMD2(0, 0), SIMD2(2, 0), SIMD2(2, 1), SIMD2(0, 1)],
                isClosed: true
            )
        ]
    }

    private func write(_ content: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("export-\(UUID().uuidString).txt")
        try content.write(to: url, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testDXFWithoutCalibrationKeepsModelUnits() throws {
        let url = try write("")
        try DXFExporter.write(sections: rectangle(), to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("2.0000"))
    }

    func testDXFAppliesMetersPerUnit() throws {
        let url = try write("")
        let scale = HullScale.deriving(boatLengthMeters: 12, modelLength: 6) // ×2
        try DXFExporter.write(sections: rectangle(), scale: scale, to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("4.0000"), "x = 2 × 2 m")
        XCTAssertTrue(text.contains("2.0000"), "y = 1 × 2 m")
        XCTAssertFalse(text.contains("1.0000"), "plus de coordonnée en unités modèle")
    }

    func testDXFKeepsOneLayerPerFamily() throws {
        let url = try write("")
        try DXFExporter.write(sections: rectangle(), to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("SECTIONS"))
        XCTAssertTrue(text.contains("LWPOLYLINE"))
        XCTAssertTrue(text.hasSuffix("EOF"))
    }

    func testOffsetsTableScalesPositionsAndPoints() {
        let scale = HullScale(metersPerUnit: 10)
        let csv = OffsetsTable.csv(from: rectangle(), scale: scale, samplesPerSection: 4)
        let lines = csv.split(separator: "\n")
        XCTAssertEqual(lines.first, "kind,position_m,point_index,u_m,v_m")
        // Position 1.5 × 10 = 15 m
        XCTAssertTrue(csv.contains(",15.000,"))
        // Le point (2, 1) devient (20, 10)
        XCTAssertTrue(csv.contains(",20.000,10.000"))
    }

    func testOffsetsTableWithoutCalibrationUsesModelUnits() {
        let csv = OffsetsTable.csv(from: rectangle(), samplesPerSection: 4)
        XCTAssertTrue(csv.contains(",1.500,"), "position en unités modèle")
        XCTAssertTrue(csv.contains(",2.000,1.000"), "points en unités modèle")
    }

    func testOffsetsTableFromLineSetUsesScale() {
        let set = HullLineSet(stations: rectangle(), waterlines: [], buttocks: [])
        let csv = OffsetsTable.csv(from: set, scale: HullScale(metersPerUnit: 2), samplesPerSection: 4)
        XCTAssertTrue(csv.contains(",3.000,"))
        XCTAssertTrue(csv.contains("station"))
    }

    func testOBJWrittenAtRealScale() throws {
        let mesh = TriangleMesh(
            positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)],
            triangles: [SIMD3(0, 1, 2)]
        )
        let url = try write("")
        try mesh.writeOBJ(to: url, metersPerUnit: 2.5)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("v 0.000000 0.000000 0.000000"))
        XCTAssertTrue(text.contains("v 2.500000 0.000000 0.000000"))
        XCTAssertTrue(text.contains("f 1 2 3"))
    }
}
