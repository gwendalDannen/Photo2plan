import XCTest
@testable import MeshKit
import HullGeometry

final class RepairTests: XCTestCase {
    /// Cube fermé, faces toutes orientées vers l'extérieur.
    private func makeCube() -> TriangleMesh {
        let positions: [SIMD3<Float>] = [
            SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0),
            SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 1, 1), SIMD3(0, 1, 1)
        ]
        let triangles: [SIMD3<UInt32>] = [
            SIMD3(0, 2, 1), SIMD3(0, 3, 2),
            SIMD3(4, 5, 6), SIMD3(4, 6, 7),
            SIMD3(0, 1, 5), SIMD3(0, 5, 4),
            SIMD3(2, 3, 7), SIMD3(2, 7, 6),
            SIMD3(0, 4, 7), SIMD3(0, 7, 3),
            SIMD3(1, 2, 6), SIMD3(1, 6, 5)
        ]
        return TriangleMesh(positions: positions, triangles: triangles)
    }

    /// Tetraedre ouvert : trois faces, donc trois arêtes de bord.
    private func makeOpenTetrahedron() -> TriangleMesh {
        let positions = [
            SIMD3<Float>(0, 0, 0),
            SIMD3<Float>(1, 0, 0),
            SIMD3<Float>(0, 1, 0),
            SIMD3<Float>(0, 0, 1)
        ]
        let triangles: [SIMD3<UInt32>] = [
            SIMD3(0, 2, 1),
            SIMD3(0, 1, 3),
            SIMD3(1, 2, 3)
        ]
        return TriangleMesh(positions: positions, triangles: triangles)
    }

    func testDiagnosticsOfClosedCube() {
        let diagnostics = MeshRepair.diagnostics(of: makeCube())
        XCTAssertEqual(diagnostics.triangleCount, 12)
        XCTAssertEqual(diagnostics.vertexCount, 8)
        XCTAssertEqual(diagnostics.boundaryEdges, 0)
        XCTAssertEqual(diagnostics.nonManifoldEdges, 0)
        XCTAssertEqual(diagnostics.degenerateTriangles, 0)
        XCTAssertEqual(diagnostics.unusedVertices, 0)
        XCTAssertEqual(diagnostics.duplicateVertices, 0)
        XCTAssertEqual(diagnostics.inconsistentEdges, 0)
        XCTAssertEqual(diagnostics.componentCount, 1)
        XCTAssertTrue(diagnostics.isWatertight)
        XCTAssertFalse(diagnostics.needsRepair)
    }

    func testDiagnosticsSeesBoundaryAndDegenerate() {
        var mesh = makeOpenTetrahedron()
        mesh.positions.append(SIMD3(9, 9, 9)) // sommet inutilisé
        mesh.positions.append(SIMD3(9, 9, 9)) // doublon de position

        let diagnostics = MeshRepair.diagnostics(of: mesh)
        XCTAssertEqual(diagnostics.boundaryEdges, 3)
        XCTAssertEqual(diagnostics.degenerateTriangles, 0)
        XCTAssertGreaterThanOrEqual(diagnostics.unusedVertices, 1)
        XCTAssertGreaterThanOrEqual(diagnostics.duplicateVertices, 1)
        XCTAssertFalse(diagnostics.isWatertight)
        XCTAssertTrue(diagnostics.needsRepair)
    }

    func testDiagnosticsSeesInconsistentFaces() {
        var mesh = makeCube()
        // Retourne un triangle : ses trois arêtes deviennent incohérentes.
        mesh.triangles[0] = SIMD3(0, 1, 2)
        let diagnostics = MeshRepair.diagnostics(of: mesh)
        XCTAssertGreaterThanOrEqual(diagnostics.inconsistentEdges, 1)
        XCTAssertTrue(diagnostics.needsRepair)
    }

    func testRemovingDegenerateTriangles() {
        var mesh = makeOpenTetrahedron()
        mesh.triangles.append(SIMD3(0, 1, 1))
        mesh.triangles.append(SIMD3(2, 2, 2))
        let result = MeshRepair.removingDegenerateTriangles(from: mesh)
        XCTAssertEqual(result.removed, 2)
        XCTAssertEqual(result.mesh.triangleCount, 3)
    }

    /// Deux triangles voisins qui ne partagent leurs sommets que par position.
    private func makeSplitQuads() -> TriangleMesh {
        let positions: [SIMD3<Float>] = [
            SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0),
            SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)
        ]
        let uvs: [SIMD2<Float>] = [
            SIMD2(0, 0), SIMD2(1, 0), SIMD2(0, 1),
            SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)
        ]
        let triangles: [SIMD3<UInt32>] = [SIMD3(0, 1, 2), SIMD3(3, 4, 5)]
        return TriangleMesh(positions: positions, triangles: triangles, uvs: uvs)
    }

    func testWeldVerticesMergesIdenticalTexture() {
        let welded = MeshRepair.weldVertices(in: makeSplitQuads(), tolerance: 1e-4)
        XCTAssertEqual(welded.merged, 2)
        XCTAssertEqual(welded.mesh.vertexCount, 4)
        XCTAssertEqual(welded.mesh.triangleCount, 2)
        XCTAssertEqual(welded.mesh.uvs?.count, welded.mesh.vertexCount)
    }

    func testWeldVerticesKeepsTextureSeam() {
        var mesh = makeSplitQuads()
        // Le sommet 3 porte la même position que le 1 mais une autre texture :
        // le souder dégraderait la texture, il doit rester séparé.
        mesh.uvs?[3] = SIMD2(0.5, 0.5)
        let welded = MeshRepair.weldVertices(in: mesh, tolerance: 1e-4)
        XCTAssertEqual(welded.merged, 1)
        XCTAssertEqual(welded.mesh.vertexCount, 5)
    }

    func testRemovingUnusedVertices() {
        var mesh = makeCube()
        mesh.positions.append(SIMD3(5, 5, 5))
        let result = MeshRepair.removingUnusedVertices(from: mesh)
        XCTAssertEqual(result.removed, 1)
        XCTAssertEqual(result.mesh.vertexCount, 8)
        XCTAssertEqual(result.mesh.triangleCount, 12)
    }

    func testOrientingFacesFixesFlippedTriangle() {
        var mesh = makeCube()
        mesh.triangles[0] = SIMD3(0, 1, 2)
        let result = MeshRepair.orientingFaces(of: mesh)
        XCTAssertGreaterThan(result.flipped, 0)
        let diagnostics = MeshRepair.diagnostics(of: result.mesh)
        XCTAssertEqual(diagnostics.inconsistentEdges, 0)
    }

    func testHoleFillingClosesSmallHole() {
        let mesh = makeOpenTetrahedron()
        let result = HoleFiller.fillHoles(in: mesh, maxBoundaryEdges: 10)
        XCTAssertEqual(result.filled, 1)
        XCTAssertEqual(result.addedTriangles, 3)
        XCTAssertEqual(result.mesh.triangleCount, 6)
        XCTAssertEqual(MeshRepair.diagnostics(of: result.mesh).boundaryEdges, 0)
    }

    func testHoleFillingRespectsSizeLimit() {
        // Cube privé de son couvercle : un trou carré de quatre arêtes.
        var mesh = makeCube()
        mesh.triangles.removeSubrange(2...3)
        XCTAssertEqual(MeshRepair.diagnostics(of: mesh).boundaryEdges, 4)

        let tooSmall = HoleFiller.fillHoles(in: mesh, maxBoundaryEdges: 3)
        XCTAssertEqual(tooSmall.filled, 0)
        XCTAssertEqual(tooSmall.mesh.triangleCount, mesh.triangleCount)

        let allowed = HoleFiller.fillHoles(in: mesh, maxBoundaryEdges: 10)
        XCTAssertEqual(allowed.filled, 1)
        XCTAssertEqual(allowed.addedTriangles, 4)
        XCTAssertTrue(MeshRepair.diagnostics(of: allowed.mesh).isWatertight)
    }

    func testRemovingTrianglesDeletesOnlySelected() {
        var mesh = makeCube()
        mesh.uvs = (0..<mesh.positions.count).map { SIMD2(Float($0), 0.5) }
        let result = MeshCleanup.removingTriangles(of: mesh, indices: Set([0, 1]))
        XCTAssertEqual(result.removedTriangles, 2)
        XCTAssertEqual(result.mesh.triangleCount, 10)
        XCTAssertEqual(result.mesh.uvs?.count, result.mesh.vertexCount)
        // Les triangles restants référencent des sommets valides.
        for triangle in result.mesh.triangles {
            XCTAssertLessThan(Int(triangle.x), result.mesh.vertexCount)
            XCTAssertLessThan(Int(triangle.y), result.mesh.vertexCount)
            XCTAssertLessThan(Int(triangle.z), result.mesh.vertexCount)
        }
    }

    func testRemovingTrianglesCompactsUnusedVertices() {
        var mesh = makeOpenTetrahedron()
        // Isole un sommet en retirant les deux triangles qui l'utilisent.
        let result = MeshCleanup.removingTriangles(of: mesh, indices: Set([0, 1]))
        XCTAssertEqual(result.removedTriangles, 2)
        XCTAssertLessThan(result.mesh.vertexCount, mesh.vertexCount)
    }

    func testFullRepairMakesOpenMeshWatertight() {
        var mesh = makeOpenTetrahedron()
        mesh.triangles.append(SIMD3(0, 1, 1))
        mesh.positions.append(SIMD3(0, 2, 2))

        let result = MeshRepair.repair(mesh, weldTolerance: 1e-4, maxHoleEdges: 10)
        XCTAssertEqual(result.report.removedTriangles, 1)
        XCTAssertEqual(result.report.filledHoles, 1)
        XCTAssertGreaterThanOrEqual(result.report.removedVertices, 1)
        XCTAssertFalse(result.report.summary.isEmpty)

        let diagnostics = MeshRepair.diagnostics(of: result.mesh)
        XCTAssertEqual(diagnostics.boundaryEdges, 0)
        XCTAssertEqual(diagnostics.degenerateTriangles, 0)
        XCTAssertEqual(diagnostics.unusedVertices, 0)
        XCTAssertEqual(diagnostics.inconsistentEdges, 0)
        XCTAssertTrue(diagnostics.isWatertight)
    }
}
