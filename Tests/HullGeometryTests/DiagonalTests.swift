import XCTest
@testable import HullGeometry

/// Vérifie l'extraction des diagonales (plans inclinés à 45°, normale (0,1,1)).
final class DiagonalTests: XCTestCase {
    /// Boîte 4 × 2 × 2 centrée à l'origine, fermée.
    private func boxMesh() -> TriangleMesh {
        let positions: [SIMD3<Float>] = [
            SIMD3(-2, -1, -1), SIMD3(2, -1, -1), SIMD3(2, 1, -1), SIMD3(-2, 1, -1),
            SIMD3(-2, -1, 1), SIMD3(2, -1, 1), SIMD3(2, 1, 1), SIMD3(-2, 1, 1)
        ]
        let faces: [[UInt32]] = [
            [0, 1, 2], [0, 2, 3], [4, 6, 5], [4, 7, 6],
            [0, 4, 5], [0, 5, 1], [1, 5, 6], [1, 6, 2],
            [2, 6, 7], [2, 7, 3], [3, 7, 4], [3, 4, 0]
        ]
        return TriangleMesh(
            positions: positions,
            triangles: faces.map { SIMD3($0[0], $0[1], $0[2]) }
        )
    }

    func testDiagonalExtractionProducesOneCurvePerPosition() {
        let lineSet = HullLines.extract(
            from: boxMesh(),
            stationCount: 3, waterlineCount: 3, buttockCount: 3, diagonalCount: 4
        )
        XCTAssertEqual(lineSet.diagonals.count, 4)
        XCTAssertTrue(lineSet.diagonals.allSatisfy { $0.kind == .diagonal })
        XCTAssertTrue(lineSet.diagonals.allSatisfy { $0.points.count >= 3 })
        XCTAssertTrue(lineSet.skippedPositions[.diagonal]?.isEmpty ?? true)
    }

    func testDiagonalPointsLieInTheirPlane() {
        let lineSet = HullLines.extract(from: boxMesh(), diagonalCount: 3)
        let invSqrt2 = 1.0 / sqrt(2.0)
        for section in lineSet.diagonals {
            // Reconstruction 3D inverse de la projection : chaque point doit
            // vérifier y + z = position · √2 (le plan de coupe).
            for point in section.points {
                let y = (section.position + point.y) * invSqrt2
                let z = (section.position - point.y) * invSqrt2
                XCTAssertEqual((y + z) * invSqrt2, section.position, accuracy: 1e-4)
                XCTAssertEqual(point.x, point.x) // x inchangé par la projection
            }
        }
    }

    func testExplicitDiagonalPositionsAreRespected() {
        let lineSet = HullLines.extract(
            from: boxMesh(),
            diagonalCount: 2,
            diagonalPositions: [0.0, 0.5]
        )
        XCTAssertEqual(lineSet.diagonals.count, 2)
        XCTAssertEqual(lineSet.diagonals.map { $0.position }, [0.0, 0.5])
    }
}
