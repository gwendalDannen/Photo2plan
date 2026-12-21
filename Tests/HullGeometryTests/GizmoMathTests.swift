import XCTest
import simd
@testable import HullGeometry

/// Vérifie les calculs purs du manipulateur 3D : repère orthonormalisé,
/// intersections rayon/plan et gestes de translation / rotation.
final class GizmoMathTests: XCTestCase {
    private func assertVector(
        _ actual: SIMD3<Float>, _ expected: SIMD3<Float>,
        accuracy: Float = 1e-4, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(actual.x, expected.x, accuracy: accuracy, "x \(message)", file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: accuracy, "y \(message)", file: file, line: line)
        XCTAssertEqual(actual.z, expected.z, accuracy: accuracy, "z \(message)", file: file, line: line)
    }

    // MARK: Repère orthonormalisé

    func testOrthonormalFrameCanonicalHints() {
        let frame = GizmoMath.orthonormalFrame(
            xHint: SIMD3<Float>(1, 0, 0), zHint: SIMD3<Float>(0, 0, 1)
        )
        assertVector(frame.x, SIMD3<Float>(1, 0, 0))
        assertVector(frame.y, SIMD3<Float>(0, 1, 0))
        assertVector(frame.z, SIMD3<Float>(0, 0, 1))
    }

    func testOrthonormalFrameOrthogonalizesNonPerpendicularHints() {
        // Z indicatif non perpendiculaire à X : il doit être projeté.
        let frame = GizmoMath.orthonormalFrame(
            xHint: SIMD3<Float>(2, 0, 0), zHint: SIMD3<Float>(1, 0, 3)
        )
        assertVector(frame.x, SIMD3<Float>(1, 0, 0))
        assertVector(frame.z, SIMD3<Float>(0, 0, 1))
        XCTAssertEqual(simd_dot(frame.x, frame.z), 0, accuracy: 1e-5)
        XCTAssertEqual(simd_dot(frame.x, frame.y), 0, accuracy: 1e-5)
        XCTAssertEqual(simd_dot(frame.y, frame.z), 0, accuracy: 1e-5)
        XCTAssertEqual(frame.x.length, 1, accuracy: 1e-5)
        XCTAssertEqual(frame.y.length, 1, accuracy: 1e-5)
        XCTAssertEqual(frame.z.length, 1, accuracy: 1e-5)
    }

    func testOrthonormalFrameDegenerateHintsFallBack() {
        // Directions nulles : base canonique, pas de NaN.
        let frame = GizmoMath.orthonormalFrame(xHint: .zero, zHint: .zero)
        assertVector(frame.x, SIMD3<Float>(1, 0, 0))
        assertVector(frame.z, SIMD3<Float>(0, 0, 1))
        XCTAssertTrue([frame.y.x, frame.y.y, frame.y.z].allSatisfy { $0.isFinite })

        // Z parallèle à X : une perpendiculaire stable est choisie.
        let parallel = GizmoMath.orthonormalFrame(
            xHint: SIMD3<Float>(0, 1, 0), zHint: SIMD3<Float>(0, 5, 0)
        )
        XCTAssertEqual(simd_dot(parallel.x, parallel.z), 0, accuracy: 1e-5)
        XCTAssertEqual(parallel.z.length, 1, accuracy: 1e-5)
    }

    // MARK: Intersection rayon / plan

    func testRayPlaneIntersectionFrontal() {
        // Rayon le long de -Z qui frappe le plan z = 0 en (1, 2, 0).
        let hit = GizmoMath.rayPlaneIntersection(
            rayOrigin: SIMD3<Float>(1, 2, 5),
            rayDirection: SIMD3<Float>(0, 0, -1),
            planePoint: .zero,
            planeNormal: SIMD3<Float>(0, 0, 1)
        )
        assertVector(hit ?? .zero, SIMD3<Float>(1, 2, 0))
    }

    func testRayPlaneIntersectionParallelAndBehindReturnNil() {
        // Rayon parallèle au plan.
        XCTAssertNil(GizmoMath.rayPlaneIntersection(
            rayOrigin: SIMD3<Float>(0, 0, 1),
            rayDirection: SIMD3<Float>(1, 0, 0),
            planePoint: .zero,
            planeNormal: SIMD3<Float>(0, 0, 1)
        ))
        // Plan derrière le rayon.
        XCTAssertNil(GizmoMath.rayPlaneIntersection(
            rayOrigin: SIMD3<Float>(0, 0, 1),
            rayDirection: SIMD3<Float>(0, 0, 1),
            planePoint: .zero,
            planeNormal: SIMD3<Float>(0, 0, 1)
        ))
    }

    func testTranslationPlaneNormalContainsAxisAndFacesCamera() {
        let axis = SIMD3<Float>(1, 0, 0)
        let view = SIMD3<Float>(0, 0, -1)
        let normal = GizmoMath.translationPlaneNormal(axis: axis, viewDirection: view)
        XCTAssertNotNil(normal)
        // La normale est perpendiculaire à l'axe (le plan contient l'axe)...
        XCTAssertEqual(simd_dot(normal ?? .zero, axis), 0, accuracy: 1e-5)
        // ... et alignée avec la vue (le plan fait face à la caméra).
        assertVector(normal ?? .zero, view)
        // Axe pointé vers la caméra : pas de plan déterminable.
        XCTAssertNil(GizmoMath.translationPlaneNormal(
            axis: SIMD3<Float>(0, 0, 1), viewDirection: SIMD3<Float>(0, 0, -1)
        ))
    }

    // MARK: Angle signé

    func testSignedAngleQuarterTurn() {
        let angle = GizmoMath.signedAngle(
            from: SIMD3<Float>(1, 0, 0),
            to: SIMD3<Float>(0, 1, 0),
            axis: SIMD3<Float>(0, 0, 1)
        )
        XCTAssertEqual(angle, Float.pi / 2, accuracy: 1e-4)
        // Sens inverse.
        let opposite = GizmoMath.signedAngle(
            from: SIMD3<Float>(0, 1, 0),
            to: SIMD3<Float>(1, 0, 0),
            axis: SIMD3<Float>(0, 0, 1)
        )
        XCTAssertEqual(opposite, -Float.pi / 2, accuracy: 1e-4)
    }

    // MARK: Base caméra orbitale (continuité près du pôle)

    func testOrbitalBasisIsOrthonormalAndDirect() {
        for azimuth in [0.0, 0.85, 2.4, -1.2] {
            for elevation in [0.0, 0.42, 1.2, -0.9, Float.pi / 2 - 0.05] {
                let basis = GizmoMath.orbitalBasis(azimuth: Float(azimuth), elevation: Float(elevation))
                XCTAssertEqual(basis.direction.length, 1, accuracy: 1e-4)
                XCTAssertEqual(basis.right.length, 1, accuracy: 1e-4)
                XCTAssertEqual(basis.up.length, 1, accuracy: 1e-4)
                XCTAssertEqual(simd_dot(basis.direction, basis.right), 0, accuracy: 1e-4)
                XCTAssertEqual(simd_dot(basis.direction, basis.up), 0, accuracy: 1e-4)
                XCTAssertEqual(simd_dot(basis.right, basis.up), 0, accuracy: 1e-4)
                // Base directe : right × up = direction (colonnes de la
                // rotation caméra : +X droite, +Y haut, +Z arrière).
                let cross = simd_cross(basis.right, basis.up)
                XCTAssertEqual(cross.x, basis.direction.x, accuracy: 1e-4)
                XCTAssertEqual(cross.y, basis.direction.y, accuracy: 1e-4)
                XCTAssertEqual(cross.z, basis.direction.z, accuracy: 1e-4)
            }
        }
    }

    /// LE test du bug « la vue part en vrille » : en orbitant verticalement
    /// jusqu'à la limite, le haut de la caméra doit varier CONTINÛMENT. Une
    /// construction à `up` fixe qui bascule près du pôle produisait un saut
    /// de roll de plusieurs dizaines de degrés en un seul pas.
    func testOrbitalBasisUpVariesContinuouslyUpToThePole() {
        let azimuth: Float = 0.85
        var previousUp: SIMD3<Float>?
        var largestStep: Float = 0
        // Pas de 0,5° d'élévation, de l'horizon jusqu'à la limite haute.
        var elevation: Float = 0
        while elevation <= GizmoMath.defaultMaxElevation {
            let basis = GizmoMath.orbitalBasis(azimuth: azimuth, elevation: elevation)
            if let previousUp {
                let dot = max(-1, min(1, simd_dot(previousUp, basis.up)))
                let step = acos(dot)
                largestStep = max(largestStep, step)
            }
            previousUp = basis.up
            elevation += Float(0.5 * Double.pi / 180)
        }
        // Chaque pas de 0,5° ne doit pas faire tourner le haut de plus de 2°.
        XCTAssertLessThan(largestStep, Float(2 * Double.pi / 180),
                           "saut de roll de \(largestStep * 180 / .pi)° près du pôle")
        // Et le haut ne doit jamais être dégénéré (NaN).
        XCTAssertTrue(previousUp.map { [$0.x, $0.y, $0.z].allSatisfy { $0.isFinite } } ?? false)
    }

    func testOrbitalBasisSameContinuityDownward() {
        var previousUp: SIMD3<Float>?
        var largestStep: Float = 0
        var elevation: Float = 0
        while elevation >= -GizmoMath.defaultMaxElevation {
            let basis = GizmoMath.orbitalBasis(azimuth: 2.0, elevation: elevation)
            if let previousUp {
                let dot = max(-1, min(1, simd_dot(previousUp, basis.up)))
                largestStep = max(largestStep, acos(dot))
            }
            previousUp = basis.up
            elevation -= Float(0.5 * Double.pi / 180)
        }
        XCTAssertLessThan(largestStep, Float(2 * Double.pi / 180))
    }

    func testOrbitalBasisClampsBeyondTheLimit() {
        // Au-delà de la limite, la base reste celle de la limite (pas de NaN,
        // pas d'inversion brutale).
        let atLimit = GizmoMath.orbitalBasis(azimuth: 0.7, elevation: GizmoMath.defaultMaxElevation)
        let beyond = GizmoMath.orbitalBasis(azimuth: 0.7, elevation: Float.pi / 2 + 0.5)
        XCTAssertEqual(beyond.direction.x, atLimit.direction.x, accuracy: 1e-5)
        XCTAssertEqual(beyond.direction.y, atLimit.direction.y, accuracy: 1e-5)
        XCTAssertEqual(beyond.up.x, atLimit.up.x, accuracy: 1e-5)
        XCTAssertEqual(beyond.up.y, atLimit.up.y, accuracy: 1e-5)
    }

    // MARK: Zoom borné

    func testZoomFactorAlwaysBoundedPerEvent() {
        for delta in [-1000, -100, -10, 0, 10, 100, 1000] as [Float] {
            for precise in [true, false] {
                let factor = GizmoMath.zoomFactor(scrollingDeltaY: delta, precise: precise)
                XCTAssertGreaterThanOrEqual(factor, 0.8)
                XCTAssertLessThanOrEqual(factor, 1.25)
                XCTAssertTrue(factor.isFinite)
            }
        }
    }

    func testZoomFactorTrackpadIsGentlerThanMouse() {
        // À delta modéré (cas typique), le trackpad (pixels) zoome beaucoup
        // plus doucement que la molette (lignes).
        let trackpad = GizmoMath.zoomFactor(scrollingDeltaY: 10, precise: true)
        let mouse = GizmoMath.zoomFactor(scrollingDeltaY: 10, precise: false)
        XCTAssertGreaterThan(trackpad, mouse)
        // Même un événement trackpad aberrant (100 pixels d'un coup) reste
        // progressif grâce au bornage.
        XCTAssertGreaterThan(GizmoMath.zoomFactor(scrollingDeltaY: 100, precise: true), 0.7)
        // Un delta nul ne change rien.
        XCTAssertEqual(GizmoMath.zoomFactor(scrollingDeltaY: 0, precise: true), 1, accuracy: 1e-6)
    }

    func testZoomFactorMagnificationBounded() {
        // Pincement borné à ±0,2 par événement, puis facteur borné à [0,8 ; 1,25].
        XCTAssertEqual(GizmoMath.zoomFactor(magnification: 5), 0.8, accuracy: 1e-6)
        XCTAssertEqual(GizmoMath.zoomFactor(magnification: -5), 1.2, accuracy: 1e-6)
        XCTAssertEqual(GizmoMath.zoomFactor(magnification: 0), 1, accuracy: 1e-6)
    }

    func testZoomedDistanceStaysOutOfTheMesh() {
        // Le facteur est borné par événement, même pour les appels directs.
        XCTAssertEqual(GizmoMath.zoomedDistance(2.6, factor: 0.001), 2.6 * 0.8, accuracy: 1e-5)
        XCTAssertEqual(GizmoMath.zoomedDistance(2.6, factor: 100), 2.6 * 1.25, accuracy: 1e-5)
        // Même en enchaînant les zooms agressifs, la caméra ne rentre pas
        // dans le maillage normalisé (min 0,5) et ne part pas à l'infini.
        var distance: Float = 2.6
        for _ in 0..<50 {
            distance = GizmoMath.zoomedDistance(distance, factor: 0.8)
        }
        XCTAssertEqual(distance, GizmoMath.minCameraDistance, accuracy: 1e-5)
        for _ in 0..<100 {
            distance = GizmoMath.zoomedDistance(distance, factor: 1.25)
        }
        XCTAssertEqual(distance, GizmoMath.maxCameraDistance, accuracy: 1e-3)
    }

    // MARK: Gestes du manipulateur

    private let start = GizmoMath.FramePoints(
        origin: SIMD3<Float>(0, 0, 0),
        length: SIMD3<Float>(1, 0, 0),
        height: SIMD3<Float>(0, 0, 1)
    )

    func testFreePlaneDragTranslatesAllPoints() {
        let result = GizmoMath.applyDrag(
            kind: .freePlane,
            startPoints: start,
            gizmoOrigin: start.origin,
            axis: .zero,
            startHit: SIMD3<Float>(0, 0, 0),
            currentHit: SIMD3<Float>(0.5, -0.25, 0)
        )
        let delta = SIMD3<Float>(0.5, -0.25, 0)
        assertVector(result.origin, start.origin + delta)
        assertVector(result.length, start.length + delta)
        assertVector(result.height, start.height + delta)
    }

    func testAxisTranslationMovesOnlyAlongAxis() {
        // Glissement le long de X : le plan de drag est le plan XY (normale Z).
        // La souris part de l'origine et arrive en (0.4, 0.9, 0) : seule la
        // composante X doit déplacer le repère, la composante Y est ignorée.
        let result = GizmoMath.applyDrag(
            kind: .axisTranslation,
            startPoints: start,
            gizmoOrigin: start.origin,
            axis: SIMD3<Float>(1, 0, 0),
            startHit: SIMD3<Float>(0, 0, 0),
            currentHit: SIMD3<Float>(0.4, 0.9, 0)
        )
        let delta = SIMD3<Float>(0.4, 0, 0)
        assertVector(result.origin, start.origin + delta)
        assertVector(result.length, start.length + delta)
        assertVector(result.height, start.height + delta)
    }

    func testAxisRotationTurnsDirectionsAroundOrigin() {
        // Anneau de l'axe Z : quart de tour de X vers Y dans le plan XY.
        let result = GizmoMath.applyDrag(
            kind: .axisRotation,
            startPoints: start,
            gizmoOrigin: start.origin,
            axis: SIMD3<Float>(0, 0, 1),
            startHit: SIMD3<Float>(1, 0, 0),
            currentHit: SIMD3<Float>(0, 1, 0)
        )
        // L'origine ne bouge pas, la direction X devient Y.
        assertVector(result.origin, start.origin)
        assertVector(result.length, SIMD3<Float>(0, 1, 0))
        // La hauteur (sur l'axe de rotation) est inchangée.
        assertVector(result.height, start.height)
    }

    func testAxisRotationAroundXLeavesXDirectionUntouched() {
        // Rotation autour de X : la direction portée par X ne change pas,
        // la hauteur Z pivote vers -Y pour un angle de +90°.
        let result = GizmoMath.applyDrag(
            kind: .axisRotation,
            startPoints: start,
            gizmoOrigin: start.origin,
            axis: SIMD3<Float>(1, 0, 0),
            startHit: SIMD3<Float>(0, 1, 0),
            currentHit: SIMD3<Float>(0, 0, 1)
        )
        assertVector(result.length, start.length)
        assertVector(result.height, SIMD3<Float>(0, -1, 0))
    }

    func testDragIsComputedFromStartPointsWithoutDrift() {
        // Deux évaluations successives avec le même currentHit donnent le même
        // résultat : le calcul ne dépend pas d'un état incrémental.
        let first = GizmoMath.applyDrag(
            kind: .axisTranslation,
            startPoints: start,
            gizmoOrigin: start.origin,
            axis: SIMD3<Float>(1, 0, 0),
            startHit: .zero,
            currentHit: SIMD3<Float>(0.3, 0, 0)
        )
        let second = GizmoMath.applyDrag(
            kind: .axisTranslation,
            startPoints: start,
            gizmoOrigin: start.origin,
            axis: SIMD3<Float>(1, 0, 0),
            startHit: .zero,
            currentHit: SIMD3<Float>(0.3, 0, 0)
        )
        XCTAssertEqual(first, second)
        // Revenir à la position de départ annule exactement le geste.
        let back = GizmoMath.applyDrag(
            kind: .axisTranslation,
            startPoints: start,
            gizmoOrigin: start.origin,
            axis: SIMD3<Float>(1, 0, 0),
            startHit: .zero,
            currentHit: .zero
        )
        XCTAssertEqual(back, start)
    }
}
