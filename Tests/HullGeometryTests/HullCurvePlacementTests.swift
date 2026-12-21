import XCTest
@testable import HullGeometry

final class HullCurvePlacementTests: XCTestCase {
    /// Cube unité fermé, 12 triangles : assez pour découper des sections réelles.
    private func cube() -> TriangleMesh {
        let p: [SIMD3<Float>] = [
            SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0),
            SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 1, 1), SIMD3(0, 1, 1)
        ]
        let t: [SIMD3<UInt32>] = [
            SIMD3(0, 2, 1), SIMD3(0, 3, 2),
            SIMD3(4, 5, 6), SIMD3(4, 6, 7),
            SIMD3(0, 1, 5), SIMD3(0, 5, 4),
            SIMD3(1, 2, 6), SIMD3(1, 6, 5),
            SIMD3(2, 3, 7), SIMD3(2, 7, 6),
            SIMD3(3, 0, 4), SIMD3(3, 4, 7)
        ]
        return TriangleMesh(positions: p, triangles: t)
    }

    func testDefaultPositionsAreEvenlySpacedInsideBounds() {
        let positions = HullLines.defaultPositions(in: cube(), kind: .station, count: 5)
        XCTAssertEqual(positions.count, 5)
        XCTAssertEqual(positions, positions.sorted())
        XCTAssertGreaterThan(positions.first!, 0)
        XCTAssertLessThan(positions.last!, 1)
        let gaps = zip(positions.dropFirst(), positions).map { $0 - $1 }
        let spread = (gaps.max() ?? 0) - (gaps.min() ?? 0)
        XCTAssertLessThan(spread, 1e-6, "répartition régulière")
    }

    func testAxisPerFamily() {
        XCTAssertEqual(HullLines.axisIndex(for: .station), 0)
        XCTAssertEqual(HullLines.axisIndex(for: .waterline), 2)
        XCTAssertEqual(HullLines.axisIndex(for: .buttock), 1)
    }

    func testExplicitPositionsAreUsed() {
        let requested = [0.25, 0.5, 0.75]
        let set = HullLines.extract(
            from: cube(),
            stationCount: 11,
            stationPositions: requested
        )
        let produced = Set(set.stations.map { ($0.position * 1000).rounded() / 1000 })
        XCTAssertEqual(produced, Set(requested), "les positions demandées sont respectées")
    }

    func testPositionsOutsideBoundsAreReportedNotClamped() {
        let set = HullLines.extract(from: cube(), stationPositions: [-5, 0.5, 12])
        XCTAssertEqual(set.stations.count, 1, "seule la position intérieure coupe la coque")
        XCTAssertEqual(set.stations.first?.position ?? -1, 0.5, accuracy: 1e-6)
        let skipped = set.skippedPositions[.station] ?? []
        XCTAssertEqual(skipped.count, 2)
        XCTAssertTrue(skipped.contains(-5))
        XCTAssertTrue(skipped.contains(12))
    }

    func testCountDrivesNumberOfCurvesEvenly() {
        let set = HullLines.extract(
            from: cube(),
            stationCount: 4,
            waterlineCount: 3,
            buttockCount: 2
        )
        XCTAssertEqual(Set(set.stations.map { ($0.position * 1000).rounded() }).count, 4)
        XCTAssertEqual(Set(set.waterlines.map { ($0.position * 1000).rounded() }).count, 3)
        XCTAssertEqual(Set(set.buttocks.map { ($0.position * 1000).rounded() }).count, 2)
    }

    func testEmptyPositionListFallsBackToCount() {
        let set = HullLines.extract(from: cube(), stationCount: 3, stationPositions: [])
        XCTAssertEqual(Set(set.stations.map { ($0.position * 1000).rounded() }).count, 3)
    }

    func testSectionsHaveUsablePoints() {
        let set = HullLines.extract(from: cube(), stationCount: 3)
        XCTAssertFalse(set.stations.isEmpty)
        for section in set.stations {
            XCTAssertGreaterThanOrEqual(section.points.count, 3)
        }
    }
}

final class HullCurveFilteringTests: XCTestCase {
    /// Assemble des blocs disjoints, chacun défini par son coin minimal et sa taille.
    private func blocks(_ specs: [(origin: SIMD3<Float>, size: Float)]) -> TriangleMesh {
        var positions: [SIMD3<Float>] = []
        var triangles: [SIMD3<UInt32>] = []
        for spec in specs {
            let start = UInt32(positions.count)
            let o = spec.origin
            let s = spec.size
            positions.append(contentsOf: [
                SIMD3(o.x, o.y, o.z), SIMD3(o.x + s, o.y, o.z),
                SIMD3(o.x + s, o.y + s, o.z), SIMD3(o.x, o.y + s, o.z),
                SIMD3(o.x, o.y, o.z + s), SIMD3(o.x + s, o.y, o.z + s),
                SIMD3(o.x + s, o.y + s, o.z + s), SIMD3(o.x, o.y + s, o.z + s)
            ])
            let local: [SIMD3<UInt32>] = [
                SIMD3(0, 2, 1), SIMD3(0, 3, 2), SIMD3(4, 5, 6), SIMD3(4, 6, 7),
                SIMD3(0, 1, 5), SIMD3(0, 5, 4), SIMD3(1, 2, 6), SIMD3(1, 6, 5),
                SIMD3(2, 3, 7), SIMD3(2, 7, 6), SIMD3(3, 0, 4), SIMD3(3, 4, 7)
            ]
            triangles.append(contentsOf: local.map { SIMD3($0.x + start, $0.y + start, $0.z + start) })
        }
        return TriangleMesh(positions: positions, triangles: triangles)
    }

    func testOnePositionGivesExactlyOneCurve() {
        // Choix assumé : une position = une courbe. Sur un plan qui coupe deux
        // surfaces (coque + pont, ou deux coques), seule la plus grande boucle reste.
        let mesh = blocks([
            (SIMD3(0, 0, 0), 1),
            (SIMD3(0, 3, 0), 1)
        ])
        let set = HullLines.extract(from: mesh, stationPositions: [0.5])
        XCTAssertEqual(set.stations.count, 1)
    }

    func testThreeRequestedPositionsGiveThreeCurves() {
        let mesh = blocks([(SIMD3(0, 0, 0), 1)])
        let set = HullLines.extract(from: mesh, stationPositions: [0.2, 0.5, 0.8])
        XCTAssertEqual(set.stations.count, 3)
        XCTAssertEqual(
            set.stations.map { ($0.position * 100).rounded() },
            [20, 50, 80]
        )
    }

    func testTinyDebrisIsDropped() {
        // Grande coque + débris vingt fois plus petit : seul le principal reste.
        let mesh = blocks([
            (SIMD3(0, 0, 0), 1),
            (SIMD3(0, 5, 0), 0.05)
        ])
        let set = HullLines.extract(from: mesh, stationPositions: [0.5])
        XCTAssertEqual(set.stations.count, 1, "seule la coque principale est conservée")
    }

    func testRequestedCountMatchesProducedCurves() {
        let mesh = blocks([(SIMD3(0, 0, 0), 1)])
        let set = HullLines.extract(
            from: mesh,
            stationCount: 5,
            waterlineCount: 4,
            buttockCount: 3
        )
        XCTAssertEqual(set.stations.count, 5)
        XCTAssertEqual(set.waterlines.count, 4)
        XCTAssertEqual(set.buttocks.count, 3)
        XCTAssertTrue(set.skippedPositions.isEmpty)
    }

    func testPositionWithoutSurfaceIsReported() {
        // Deux blocs séparés par un vide : la position 2,0 ne coupe rien.
        let mesh = blocks([
            (SIMD3(0, 0, 0), 1),
            (SIMD3(3, 0, 0), 1)
        ])
        let set = HullLines.extract(from: mesh, stationPositions: [0.5, 2.0])
        XCTAssertEqual(set.stations.count, 1)
        XCTAssertEqual(set.skippedPositions[.station]?.count, 1)
        XCTAssertTrue(set.skippedSummary.contains("station"))
    }
}
