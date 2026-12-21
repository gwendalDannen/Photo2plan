import Foundation
import HullGeometry

struct EdgeKey: Hashable {
    let a: UInt32
    let b: UInt32

    init(_ a: UInt32, _ b: UInt32) {
        self.a = min(a, b)
        self.b = max(a, b)
    }
}

public enum MeshCleanup {
    /// Étiquette chaque triangle avec l'identifiant de sa composante connexe.
    public static func componentLabels(of mesh: TriangleMesh) -> [Int] {
        let count = mesh.triangles.count
        guard count > 0 else { return [] }

        var parent = Array(0..<count)
        func find(_ index: Int) -> Int {
            var root = index
            while parent[root] != root {
                parent[root] = parent[parent[root]]
                root = parent[root]
            }
            return root
        }
        func union(_ a: Int, _ b: Int) {
            let rootA = find(a)
            let rootB = find(b)
            if rootA != rootB { parent[rootA] = rootB }
        }

        var edgeOwner: [EdgeKey: Int] = [:]
        for (index, triangle) in mesh.triangles.enumerated() {
            let vertices = [triangle.x, triangle.y, triangle.z]
            for i in 0..<3 {
                let key = EdgeKey(vertices[i], vertices[(i + 1) % 3])
                if let owner = edgeOwner[key] {
                    union(index, owner)
                } else {
                    edgeOwner[key] = index
                }
            }
        }

        var labels: [Int] = []
        var canonical: [Int: Int] = [:]
        var nextLabel = 0
        for index in 0..<count {
            let root = find(index)
            if let known = canonical[root] {
                labels.append(known)
            } else {
                canonical[root] = nextLabel
                labels.append(nextLabel)
                nextLabel += 1
            }
        }
        return labels
    }

    /// Supprime des éléments entiers : chaque triangle touché désigne sa composante
    /// connexe, et toute la composante disparaît. Un clic sur le quai ou sur un
    /// échafaudage retire l'objet, jamais quelques triangles isolés.
    public static func removingComponents(
        of mesh: TriangleMesh,
        touchingTriangleIndices indices: Set<Int>
    ) -> (mesh: TriangleMesh, removedTriangles: Int) {
        guard !indices.isEmpty else { return (mesh, 0) }
        let labels = componentLabels(of: mesh)
        guard !labels.isEmpty else { return (mesh, 0) }

        var doomed = Set<Int>()
        for index in indices where index >= 0 && index < labels.count {
            doomed.insert(labels[index])
        }
        guard !doomed.isEmpty else { return (mesh, 0) }

        var keptTriangles: [SIMD3<UInt32>] = []
        var usedIndices = Set<UInt32>()
        for (triangle, label) in zip(mesh.triangles, labels) where !doomed.contains(label) {
            keptTriangles.append(triangle)
            usedIndices.formUnion([triangle.x, triangle.y, triangle.z])
        }

        let removed = mesh.triangles.count - keptTriangles.count
        guard !keptTriangles.isEmpty else {
            return (TriangleMesh(), removed)
        }

        var remap: [UInt32: UInt32] = [:]
        var newPositions: [SIMD3<Float>] = []
        var newUVs: [SIMD2<Float>] = []
        let sourceUVs = mesh.uvs
        for oldIndex in usedIndices.sorted() {
            remap[oldIndex] = UInt32(newPositions.count)
            newPositions.append(mesh.positions[Int(oldIndex)])
            if let sourceUVs, Int(oldIndex) < sourceUVs.count {
                newUVs.append(sourceUVs[Int(oldIndex)])
            }
        }
        let newTriangles = keptTriangles.map {
            SIMD3(remap[$0.x]!, remap[$0.y]!, remap[$0.z]!)
        }
        let uvs = (sourceUVs != nil && newUVs.count == newPositions.count) ? newUVs : nil
        return (TriangleMesh(positions: newPositions, triangles: newTriangles, uvs: uvs), removed)
    }

    /// Supprime uniquement les triangles désignés (nettoyage fin), puis compacte
    /// les sommets devenus inutiles. Les UV suivent les sommets conservés.
    public static func removingTriangles(
        of mesh: TriangleMesh,
        indices: Set<Int>
    ) -> (mesh: TriangleMesh, removedTriangles: Int) {
        guard !indices.isEmpty else { return (mesh, 0) }
        let kept = mesh.triangles.enumerated().filter { !indices.contains($0.offset) }.map { $0.element }
        let removed = mesh.triangles.count - kept.count
        guard removed > 0 else { return (mesh, 0) }
        guard !kept.isEmpty else { return (TriangleMesh(), removed) }
        var used = Set<UInt32>()
        for triangle in kept { used.formUnion([triangle.x, triangle.y, triangle.z]) }
        var remap: [UInt32: UInt32] = [:]
        var positions: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        for old in used.sorted() where Int(old) < mesh.positions.count {
            remap[old] = UInt32(positions.count)
            positions.append(mesh.positions[Int(old)])
            if let source = mesh.uvs, Int(old) < source.count { uvs.append(source[Int(old)]) }
        }
        let triangles = kept.map { SIMD3(remap[$0.x]!, remap[$0.y]!, remap[$0.z]!) }
        let newUVs = (mesh.uvs != nil && uvs.count == positions.count) ? uvs : nil
        return (TriangleMesh(positions: positions, triangles: triangles, uvs: newUVs), removed)
    }

    /// Nombre de composantes connexes du maillage.
    public static func componentCount(of mesh: TriangleMesh) -> Int {
        Set(componentLabels(of: mesh)).count
    }
}
