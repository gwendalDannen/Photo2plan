import XCTest
@testable import Fairing
import HullGeometry

final class FairingTests: XCTestCase {
    private func makeSection(position: Double, width: Double) -> HullSection {
        let points: [SIMD2<Double>] = [
            SIMD2(0, 0), SIMD2(width, 0), SIMD2(width, 1), SIMD2(0, 1)
        ]
        return HullSection(kind: .station, position: position, points: points, isClosed: true)
    }

    func testDouglasPeuckerKeepsCollinearEndpoints() {
        var points: [SIMD2<Double>] = []
        for i in 0..<11 {
            points.append(SIMD2(Double(i), Double(i)))
        }
        let simplified = Simplify.douglasPeucker(points, tolerance: 0.01)
        XCTAssertEqual(simplified.count, 2)
        XCTAssertEqual(simplified.first, SIMD2(0, 0))
        XCTAssertEqual(simplified.last, SIMD2(10, 10))
    }

    func testDouglasPeuckerKeepsCorner() {
        let points: [SIMD2<Double>] = [
            SIMD2(0, 0), SIMD2(1, 0.5), SIMD2(2, 1), SIMD2(2.2, 1.2), SIMD2(3, 1.4), SIMD2(3.2, 1.4), SIMD2(4, 1.4)
        ]
        let simplified = Simplify.douglasPeucker(points, tolerance: 0.5)
        XCTAssertLessThan(simplified.count, points.count)
        XCTAssertGreaterThanOrEqual(simplified.count, 2)
    }

    func testResampleExactCount() {
        let square: [SIMD2<Double>] = [
            SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)
        ]
        let resampled = PolylineMath.resample(square, count: 32, closed: true)
        XCTAssertEqual(resampled.count, 32)
    }

    func testSmoothConvexReducesNoise() {
        var points: [SIMD2<Double>] = []
        for i in 0..<20 {
            let noise = i % 2 == 0 ? 0.1 : -0.1
            points.append(SIMD2(Double(i), noise))
        }
        let smoothed = PolylineMath.smooth(points, passes: 5, force: 1.0, closed: false)
        let variance = { (values: [SIMD2<Double>]) -> Double in
            values.map { $0.y * $0.y }.reduce(0, +) / Double(values.count)
        }
        XCTAssertLessThan(variance(smoothed), variance(points))
        // le lissage convexe (ouvert) préserve les extrémités
        XCTAssertEqual(smoothed.first?.y ?? 99, 0.1, accuracy: 1e-12)
        XCTAssertEqual(smoothed.last?.y ?? 99, -0.1, accuracy: 1e-12)
    }

    /// La force de lissage ne doit JAMAIS faire dépasser la courbe : pour toute
    /// force dans [0, 1], le résultat reste dans l'enveloppe des valeurs d'origine.
    func testSmoothConvexNeverOvershootsAtFullForce() {
        // Signal en damier : le pire cas pour un lissage instable.
        var points: [SIMD2<Double>] = []
        for i in 0..<40 {
            points.append(SIMD2(Double(i), i % 2 == 0 ? 1.0 : -1.0))
        }
        for force in [0.25, 0.5, 0.75, 1.0] {
            let smoothed = PolylineMath.smooth(points, passes: 10, force: force, closed: false)
            for point in smoothed {
                XCTAssertGreaterThanOrEqual(point.y, -1.0 - 1e-9, "overshoot bas à force \(force)")
                XCTAssertLessThanOrEqual(point.y, 1.0 + 1e-9, "overshoot haut à force \(force)")
            }
        }
    }

    /// Le lissage inter-sections ne doit pas non plus diverger à force maximale :
    /// c'est le bug « la force dépasse » de l'onglet Lissage.
    func testFairStationsStableAtFullForce() {
        // Sections alternant volontairement au-dessus / en dessous (mode damier).
        let sections = (0..<7).map { index -> HullSection in
            let sign = index % 2 == 0 ? 1.0 : -1.0
            let points = (0..<12).map { SIMD2(Double($0), sign * (1.0 + Double($0) * 0.01)) }
            return HullSection(kind: .station, position: Double(index), points: points, isClosed: false)
        }
        let faired = StationFairing.fair(sections, sampleCount: 12, passes: 20, lambda: 1.0)
        XCTAssertEqual(faired.count, 7)
        for section in faired {
            for point in section.points {
                XCTAssertTrue(point.y.isFinite, "coordonnée non finie après lissage à force 1")
                XCTAssertLessThanOrEqual(abs(point.y), 1.2, "divergence du lissage inter-sections")
            }
        }
        // Les sections extrêmes restent figées par le lissage inter-sections.
        XCTAssertEqual(faired.first?.position, sections.first?.position)
        XCTAssertEqual(faired.last?.position, sections.last?.position)
    }

    func testMovingAverageReducesNoiseAndKeepsCount() {
        var points: [SIMD2<Double>] = []
        for i in 0..<30 {
            points.append(SIMD2(Double(i), i % 2 == 0 ? 0.2 : -0.2))
        }
        let averaged = PolylineMath.movingAverage(points, window: 5, closed: false)
        XCTAssertEqual(averaged.count, points.count)
        let energy = { (values: [SIMD2<Double>]) -> Double in
            values.map { $0.y * $0.y }.reduce(0, +)
        }
        XCTAssertLessThan(energy(averaged), energy(points))
        for point in averaged {
            XCTAssertGreaterThanOrEqual(point.y, -0.2 - 1e-9)
            XCTAssertLessThanOrEqual(point.y, 0.2 + 1e-9)
        }
    }

    func testAverageCurveProducesRepresentativeMean() {
        // Deux courbes parallèles : la moyenne doit être à mi-chemin.
        let a = HullSection(kind: .waterline, position: 0,
                            points: (0..<10).map { SIMD2(Double($0), 0.0) }, isClosed: false)
        let b = HullSection(kind: .waterline, position: 1,
                            points: (0..<10).map { SIMD2(Double($0), 2.0) }, isClosed: false)
        let mean = StationFairing.averagedCurve([a, b], sampleCount: 10)
        XCTAssertNotNil(mean)
        XCTAssertEqual(mean?.points.count, 10)
        for point in mean?.points ?? [] {
            XCTAssertEqual(point.y, 1.0, accuracy: 1e-9)
        }
        XCTAssertEqual(mean?.position ?? -1, 0.5, accuracy: 1e-9)
    }

    func testMovingAveragedFamilyKeepsIdsAndPositions() {
        let sections = (0..<4).map { makeSection(position: Double($0), width: 2 + Double($0) * 0.1) }
        let averaged = StationFairing.movingAveraged(sections, window: 3)
        XCTAssertEqual(averaged.count, sections.count)
        XCTAssertEqual(averaged.map { $0.id }, sections.map { $0.id })
        XCTAssertEqual(averaged.map { $0.position }, sections.map { $0.position })
    }

    func testFairStationsPreservesSectionsAndSampleCount() {
        let sections = (0..<5).map { makeSection(position: Double($0), width: 2 + Double($0) * 0.1) }
        let faired = StationFairing.fair(sections, sampleCount: 16, passes: 2, lambda: 0.5)
        XCTAssertEqual(faired.count, 5)
        for section in faired {
            XCTAssertEqual(section.points.count, 16)
        }
        XCTAssertEqual(faired.map { $0.position }, sections.map { $0.position })
    }

    func testRotateToDominantStart() {
        let square: [SIMD2<Double>] = [
            SIMD2(0, 0), SIMD2(2, 0), SIMD2(2, 2), SIMD2(0, 2)
        ]
        let rotated = PolylineMath.rotateToDominantStart(square)
        XCTAssertEqual(rotated.count, 4)
        XCTAssertEqual(Set(rotated), Set(square))
        XCTAssertEqual(rotated.first, SIMD2(0, 0))
    }
}
