import Foundation
import HullGeometry

public enum HoleFiller {
    /// Bouche les trous du maillage (dessous de coque manquant, zones non
    /// reconstruites) par éventail depuis le centroïde de chaque contour libre.
    ///
    /// Les contours sont suivis dans le sens des arêtes de bord, ce qui garde
    /// l'orientation de la surface. `maxBoundaryEdges` limite la taille des trous
    /// bouchés : au-delà, mieux vaut un trou qu'une surface inventée.
    public static func fillHoles(
        in mesh: TriangleMesh,
        maxBoundaryEdges: Int = .max
    ) -> (mesh: TriangleMesh, filled: Int, addedTriangles: Int) {
        guard !mesh.triangles.isEmpty else { return (mesh, 0, 0) }
        let limit = max(3, maxBoundaryEdges)

        // Arêtes de bord orientées : elles n'appartiennent qu'à un triangle.
        var edgeUse: [EdgeKey: Int] = [:]
        for triangle in mesh.triangles {
            let indices = [triangle.x, triangle.y, triangle.z]
            for i in 0..<3 {
                edgeUse[EdgeKey(indices[i], indices[(i + 1) % 3]), default: 0] += 1
            }
        }
        var boundary: [(a: UInt32, b: UInt32)] = []
        for triangle in mesh.triangles {
            let indices = [triangle.x, triangle.y, triangle.z]
            for i in 0..<3 {
                let a = indices[i]
                let b = indices[(i + 1) % 3]
                if edgeUse[EdgeKey(a, b)] == 1 {
                    boundary.append((a, b))
                }
            }
        }
        guard !boundary.isEmpty else { return (mesh, 0, 0) }

        // Un contour se suit en enchaînant les arêtes de bord de début → fin.
        var outgoing: [UInt32: [Int]] = [:]
        for (index, edge) in boundary.enumerated() {
            outgoing[edge.a, default: []].append(index)
        }

        var usedEdge = [Bool](repeating: false, count: boundary.count)
        var positions = mesh.positions
        var triangles = mesh.triangles
        var uvs = mesh.uvs
        var filled = 0
        var addedTriangles = 0

        func loop(from start: Int) -> [UInt32]? {
            var chain: [UInt32] = [boundary[start].a, boundary[start].b]
            usedEdge[start] = true
            var currentEdge = start
            while chain.count <= limit {
                let tail = chain[chain.count - 1]
                guard let candidates = outgoing[tail] else { return nil }
                var next: Int?
                for candidate in candidates where !usedEdge[candidate] {
                    next = candidate
                    break
                }
                guard let candidate = next else { return nil }
                usedEdge[candidate] = true
                currentEdge = candidate
                let head = boundary[candidate].b
                if head == chain[0] {
                    return chain.count >= 3 ? chain : nil
                }
                chain.append(head)
            }
            return nil
        }

        for start in boundary.indices where !usedEdge[start] {
            guard let chain = loop(from: start) else { continue }
            guard chain.count <= limit else { continue }

            var centroid = SIMD3<Float>.zero
            for index in chain { centroid += positions[Int(index)] }
            centroid /= Float(chain.count)
            let centroidIndex = UInt32(positions.count)
            positions.append(centroid)

            // La texture du raccord suit celle du contour : sans cela, la surface
            // ajoutée échantillonnerait un coin arbitraire de l'image.
            if var currentUVs = uvs, currentUVs.count == positions.count - 1 {
                var uv = SIMD2<Float>.zero
                for index in chain where Int(index) < currentUVs.count {
                    uv += currentUVs[Int(index)]
                }
                uv /= Float(chain.count)
                currentUVs.append(uv)
                uvs = currentUVs
            }

            for i in 0..<chain.count {
                let a = chain[i]
                let b = chain[(i + 1) % chain.count]
                // L'arête de bord est parcourue a → b par le triangle existant :
                // le nouveau triangle doit la parcourir b → a pour rester dans
                // le même sens que la surface.
                triangles.append(SIMD3(centroidIndex, b, a))
                addedTriangles += 1
            }
            filled += 1
        }

        guard filled > 0 else { return (mesh, 0, 0) }
        var repaired = TriangleMesh(positions: positions, triangles: triangles, uvs: uvs)
        if repaired.uvs != nil {
            repaired = repaired.withAlignedUVs()
        }
        return (repaired, filled, addedTriangles)
    }

    /// Variante historique : bouche tous les trous et ne renvoie que le maillage.
    public static func fillHoles(in mesh: TriangleMesh) -> TriangleMesh {
        fillHoles(in: mesh, maxBoundaryEdges: .max).mesh
    }
}
