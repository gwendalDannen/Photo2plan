import XCTest
@testable import MeshKit
import HullGeometry

final class MeshKitTests: XCTestCase {
    private func makeCube() -> TriangleMesh {
        let positions: [SIMD3<Float>] = [
            SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0),
            SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 1, 1), SIMD3(0, 1, 1)
        ]
        let triangles: [SIMD3<UInt32>] = [
            SIMD3(0, 2, 1), SIMD3(0, 3, 2),
            SIMD3(4, 5, 6), SIMD3(4, 6, 7),
            SIMD3(0, 1, 5), SIMD3(0, 5, 4),
            SIMD3(3, 2, 6), SIMD3(3, 6, 7),
            SIMD3(0, 4, 7), SIMD3(0, 7, 3),
            SIMD3(1, 2, 6), SIMD3(1, 6, 5)
        ]
        return TriangleMesh(positions: positions, triangles: triangles)
    }

    private func makeTetrahedron(offset: SIMD3<Float>) -> TriangleMesh {
        let positions = [
            SIMD3(0, 0, 0) + offset,
            SIMD3(1, 0, 0) + offset,
            SIMD3(0, 1, 0) + offset,
            SIMD3(0, 0, 1) + offset
        ]
        let triangles: [SIMD3<UInt32>] = [
            SIMD3(0, 2, 1), SIMD3(0, 1, 3), SIMD3(0, 3, 2), SIMD3(1, 2, 3)
        ]
        return TriangleMesh(positions: positions, triangles: triangles)
    }

    private func boundaryEdgeCount(_ mesh: TriangleMesh) -> Int {
        var counts: [String: Int] = [:]
        for triangle in mesh.triangles {
            let ids = [triangle.x, triangle.y, triangle.z]
            for i in 0..<3 {
                let a = ids[i]
                let b = ids[(i + 1) % 3]
                let key = a < b ? "\(a)-\(b)" : "\(b)-\(a)"
                counts[key, default: 0] += 1
            }
        }
        return counts.values.filter { $0 == 1 }.count
    }

    func testConnectedComponentsFindsTwoBodies() {
        var mesh = makeCube()
        let tetra = makeTetrahedron(offset: SIMD3(5, 5, 5))
        mesh.positions.append(contentsOf: tetra.positions)
        let base = UInt32(8)
        mesh.triangles.append(contentsOf: tetra.triangles.map {
            SIMD3($0.x + base, $0.y + base, $0.z + base)
        })

        let labels = MeshCleanup.componentLabels(of: mesh)
        XCTAssertEqual(labels.count, 16)
        XCTAssertEqual(Set(labels).count, 2)
    }

    func testFillHolesRemovesBoundaryEdges() {
        var mesh = makeCube()
        mesh.triangles.removeLast()
        XCTAssertEqual(boundaryEdgeCount(mesh), 3)

        let filled = HoleFiller.fillHoles(in: mesh)
        XCTAssertEqual(boundaryEdgeCount(filled), 0)
    }
}

final class ComponentSelectionTests: XCTestCase {
    /// Deux cubes séparés de 12 triangles chacun.
    private func twoCubes() -> TriangleMesh {
        var positions: [SIMD3<Float>] = []
        var triangles: [SIMD3<UInt32>] = []
        for block in 0..<2 {
            let base = Float(block) * 4
            let start = UInt32(positions.count)
            positions.append(contentsOf: [
                SIMD3(base, 0, 0), SIMD3(base + 1, 0, 0), SIMD3(base + 1, 1, 0), SIMD3(base, 1, 0),
                SIMD3(base, 0, 1), SIMD3(base + 1, 0, 1), SIMD3(base + 1, 1, 1), SIMD3(base, 1, 1)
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

    func testClickingOneTriangleRemovesItsWholeElement() {
        let mesh = twoCubes()
        XCTAssertEqual(MeshCleanup.componentCount(of: mesh), 2)

        let result = MeshCleanup.removingComponents(of: mesh, touchingTriangleIndices: [0])
        XCTAssertEqual(result.removedTriangles, 12, "tout le cube touché disparaît")
        XCTAssertEqual(result.mesh.triangleCount, 12, "l'autre cube reste intact")
        XCTAssertEqual(MeshCleanup.componentCount(of: result.mesh), 1)
    }

    func testClickingBothElementsEmptiesTheMesh() {
        let mesh = twoCubes()
        let result = MeshCleanup.removingComponents(of: mesh, touchingTriangleIndices: [0, 12])
        XCTAssertEqual(result.mesh.triangleCount, 0)
        XCTAssertEqual(result.removedTriangles, 24)
    }

    func testEmptySelectionChangesNothing() {
        let mesh = twoCubes()
        let result = MeshCleanup.removingComponents(of: mesh, touchingTriangleIndices: [])
        XCTAssertEqual(result.mesh.triangleCount, mesh.triangleCount)
        XCTAssertEqual(result.removedTriangles, 0)
    }

    func testOutOfRangeIndicesAreIgnored() {
        let mesh = twoCubes()
        let result = MeshCleanup.removingComponents(of: mesh, touchingTriangleIndices: [999])
        XCTAssertEqual(result.removedTriangles, 0)
    }

    func testUVsSurviveComponentRemoval() {
        let uvs = (0..<16).map { SIMD2<Float>(Float($0) / 16, 0.5) }
        let withUVs = TriangleMesh(
            positions: twoCubes().positions,
            triangles: twoCubes().triangles,
            uvs: uvs
        )
        let result = MeshCleanup.removingComponents(of: withUVs, touchingTriangleIndices: [0])
        let keptUVs = try! XCTUnwrap(result.mesh.uvs)
        XCTAssertEqual(keptUVs.count, result.mesh.vertexCount)
    }
}
