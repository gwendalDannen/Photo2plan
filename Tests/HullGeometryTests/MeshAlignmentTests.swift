import XCTest
import simd
@testable import HullGeometry

final class MeshAlignmentTests: XCTestCase {
    /// Boîte 4 × 2 × 1 posée dans un repère arbitraire, décalée loin de zéro.
    private func offsetBox() -> TriangleMesh {
        let positions: [SIMD3<Float>] = [
            SIMD3(10, -5, 3), SIMD3(14, -5, 3), SIMD3(14, -3, 3), SIMD3(10, -3, 3),
            SIMD3(10, -5, 4), SIMD3(14, -5, 4), SIMD3(14, -3, 4), SIMD3(10, -3, 4)
        ]
        let triangles: [SIMD3<UInt32>] = [
            SIMD3(0, 1, 2), SIMD3(0, 2, 3), SIMD3(4, 6, 5), SIMD3(4, 7, 6)
        ]
        return TriangleMesh(positions: positions, triangles: triangles)
    }

    private func extents(_ mesh: TriangleMesh) -> SIMD3<Float> {
        let bounds = mesh.bounds()!
        return bounds.max - bounds.min
    }

    func testDefaultOriginCentersLengthAndWidthWithKeelAtZero() {
        let bounds = MeshAlignment().apply(to: offsetBox()).bounds()!
        XCTAssertEqual(bounds.min.z, 0, accuracy: 1e-4)
        XCTAssertEqual(bounds.min.x + bounds.max.x, 0, accuracy: 1e-4)
        XCTAssertEqual(bounds.min.y + bounds.max.y, 0, accuracy: 1e-4)
    }

    func testDefaultMappingKeepsExtents() {
        let size = extents(MeshAlignment().apply(to: offsetBox()))
        XCTAssertEqual(size.x, 4, accuracy: 1e-4)
        XCTAssertEqual(size.y, 2, accuracy: 1e-4)
        XCTAssertEqual(size.z, 1, accuracy: 1e-4)
    }

    func testOffsetShiftsTheFrame() {
        let bounds = MeshAlignment(offset: SIMD3(1, 2, 3)).apply(to: offsetBox()).bounds()!
        XCTAssertEqual(bounds.min.z, -3, accuracy: 1e-4)
        XCTAssertEqual(bounds.min.x + bounds.max.x, -2, accuracy: 1e-4)
    }

    func testTrianglesAndUVsArePreserved() {
        var source = offsetBox()
        source.uvs = (0..<source.positions.count).map { SIMD2(Float($0), 0.5) }
        let aligned = MeshAlignment().apply(to: source)
        XCTAssertEqual(aligned.triangles, source.triangles)
        XCTAssertEqual(aligned.vertexCount, source.vertexCount)
        XCTAssertEqual(aligned.uvs?.count, source.positions.count)
    }

    func testEmptyMeshIsReturnedUntouched() {
        XCTAssertEqual(MeshAlignment().apply(to: TriangleMesh()).vertexCount, 0)
    }
}

final class HullScaleTests: XCTestCase {
    func testDerivesMetersPerUnitFromBoatLength() {
        let scale = HullScale.deriving(boatLengthMeters: 12, modelLength: 6)
        XCTAssertEqual(scale.metersPerUnit, 2, accuracy: 1e-9)
        XCTAssertTrue(scale.isCalibrated)
        XCTAssertEqual(scale.scaled(3.5), 7, accuracy: 1e-9)
    }

    func testUnusableInputsGiveIdentity() {
        XCTAssertEqual(HullScale.deriving(boatLengthMeters: 0, modelLength: 6), .identity)
        XCTAssertEqual(HullScale.deriving(boatLengthMeters: 12, modelLength: 0), .identity)
        XCTAssertEqual(HullScale.deriving(boatLengthMeters: -3, modelLength: 6), .identity)
        XCTAssertFalse(HullScale.identity.isCalibrated)
    }
}

final class TextureCoordinateTests: XCTestCase {
    func testSceneKitUVsFlipVOnly() {
        let mesh = TriangleMesh(
            positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)],
            triangles: [SIMD3(0, 1, 2)],
            uvs: [SIMD2(0.25, 0.1), SIMD2(0.5, 0.75), SIMD2(0.9, 0.0)]
        )
        let converted = try! XCTUnwrap(mesh.sceneKitUVs)
        XCTAssertEqual(converted[0], SIMD2(0.25, 0.9))
        XCTAssertEqual(converted[1], SIMD2(0.5, 0.25))
        XCTAssertEqual(converted[2], SIMD2(0.9, 1.0))
        XCTAssertEqual(mesh.uvs?[0], SIMD2(0.25, 0.1), "les UV d'origine sont conservées")
    }

    func testNoUVsGivesNoTextureCoordinates() {
        XCTAssertNil(TriangleMesh(positions: [SIMD3(0, 0, 0)]).sceneKitUVs)
    }

    func testAlignedUVsPadToVertexCount() {
        let mesh = TriangleMesh(
            positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)],
            triangles: [SIMD3(0, 1, 2)],
            uvs: [SIMD2(0.1, 0.2)]
        )
        let aligned = mesh.withAlignedUVs()
        XCTAssertEqual(aligned.uvs?.count, 3)
        XCTAssertEqual(aligned.uvs?[0], SIMD2(0.1, 0.2))
        XCTAssertEqual(aligned.uvs?[2], SIMD2(0, 0))
    }
}

final class CustomBasisTests: XCTestCase {
    /// Cube unité tourné de 30° autour de Z et décalé, pour vérifier que la base
    /// manuelle redresse bien le maillage.
    private func rotatedBox() -> TriangleMesh {
        let angle = Float.pi / 6
        let rotation = simd_quatf(angle: angle, axis: SIMD3<Float>(0, 0, 1))
        let positions: [SIMD3<Float>] = [
            SIMD3(0, 0, 0), SIMD3(4, 0, 0), SIMD3(4, 2, 0), SIMD3(0, 2, 0),
            SIMD3(0, 0, 1), SIMD3(4, 0, 1), SIMD3(4, 2, 1), SIMD3(0, 2, 1)
        ].map { rotation.act($0) + SIMD3(10, -3, 5) }
        let triangles: [SIMD3<UInt32>] = [SIMD3(0, 1, 2), SIMD3(0, 2, 3)]
        return TriangleMesh(positions: positions, triangles: triangles)
    }

    func testBasisIsOrthonormalAndRightHanded() throws {
        let basis = try XCTUnwrap(
            MeshAlignment.CustomBasis(
                origin: SIMD3(0, 0, 0),
                lengthPoint: SIMD3(2, 1, 0),
                heightPoint: SIMD3(1, 1, 3)
            ).basis()
        )
        XCTAssertEqual(basis.x.length, 1, accuracy: 1e-5)
        XCTAssertEqual(basis.y.length, 1, accuracy: 1e-5)
        XCTAssertEqual(basis.z.length, 1, accuracy: 1e-5)
        XCTAssertEqual(basis.x.dotProduct(basis.y), 0, accuracy: 1e-5)
        XCTAssertEqual(basis.x.dotProduct(basis.z), 0, accuracy: 1e-5)
        XCTAssertEqual(basis.y.dotProduct(basis.z), 0, accuracy: 1e-5)
        // Trièdre direct : x × y = z
        XCTAssertEqual(basis.z.x, basis.x.crossProduct(basis.y).x, accuracy: 1e-4)
    }

    func testDegenerateDirectionsGiveNoBasis() {
        XCTAssertNil(
            MeshAlignment.CustomBasis(origin: .zero, lengthPoint: .zero, heightPoint: SIMD3(0, 0, 1)).basis()
        )
        // Hauteur colinéaire à la longueur : impossible d'en tirer un plan vertical.
        XCTAssertNil(
            MeshAlignment.CustomBasis(origin: .zero, lengthPoint: SIMD3(1, 0, 0), heightPoint: SIMD3(2, 0, 0)).basis()
        )
    }

    func testAlignmentStraightensRotatedMesh() {
        let mesh = rotatedBox()
        let angle = Float.pi / 6
        let rotation = simd_quatf(angle: angle, axis: SIMD3<Float>(0, 0, 1))
        let origin = SIMD3<Float>(10, -3, 5)

        let alignment = MeshAlignment(
            customBasis: MeshAlignment.CustomBasis(
                origin: origin,
                lengthPoint: origin + rotation.act(SIMD3(1, 0, 0)),
                heightPoint: origin + rotation.act(SIMD3(0, 0, 1))
            )
        )
        let aligned = alignment.apply(to: mesh)
        let bounds = aligned.bounds()!
        let size = bounds.max - bounds.min

        // Le maillage retrouve ses dimensions d'origine : 4 x 2 x 1.
        XCTAssertEqual(size.x, 4, accuracy: 0.01)
        XCTAssertEqual(size.y, 2, accuracy: 0.01)
        XCTAssertEqual(size.z, 1, accuracy: 0.01)
        // L'origine cliquée devient bien (0, 0, 0).
        XCTAssertEqual(bounds.min.x, 0, accuracy: 0.01)
        XCTAssertEqual(bounds.min.y, 0, accuracy: 0.01)
        XCTAssertEqual(bounds.min.z, 0, accuracy: 0.01)
    }


    func testUVsSurviveCustomBasis() {
        var mesh = rotatedBox()
        mesh.uvs = (0..<mesh.positions.count).map { SIMD2(Float($0) / 10, 0.5) }
        let alignment = MeshAlignment(
            customBasis: MeshAlignment.CustomBasis(
                origin: SIMD3(10, -3, 5),
                lengthPoint: SIMD3(10.5, -3, 5),
                heightPoint: SIMD3(10, -3, 6)
            )
        )
        XCTAssertEqual(alignment.apply(to: mesh).uvs?.count, mesh.positions.count)
    }
}
