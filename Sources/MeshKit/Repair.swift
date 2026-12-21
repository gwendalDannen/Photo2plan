import Foundation
import HullGeometry

/// État de santé d'un maillage, tel qu'affiché dans la carte « Réparations ».
public struct MeshDiagnostics: Sendable, Equatable {
    public var triangleCount: Int = 0
    public var vertexCount: Int = 0
    /// Arêtes parcourues par un seul triangle : autant de trous dans la surface.
    public var boundaryEdges: Int = 0
    /// Arêtes partagées par plus de deux triangles (surface qui se recoupe).
    public var nonManifoldEdges: Int = 0
    /// Triangles d'aire nulle ou avec deux sommets confondus.
    public var degenerateTriangles: Int = 0
    /// Sommets qui ne sont utilisés par aucun triangle.
    public var unusedVertices: Int = 0
    /// Sommets strictement superposés (même position, même texture).
    public var duplicateVertices: Int = 0
    /// Arêtes où deux triangles voisins tournent dans le même sens.
    public var inconsistentEdges: Int = 0
    /// Nombre de morceaux connexes.
    public var componentCount: Int = 0

    public init() {}

    /// Surface fermée : aucun bord libre ni arête à trois triangles.
    public var isWatertight: Bool {
        boundaryEdges == 0 && nonManifoldEdges == 0
    }

    /// Vrai si une réparation automatique a quelque chose à faire.
    public var needsRepair: Bool {
        degenerateTriangles > 0 || unusedVertices > 0 || inconsistentEdges > 0
            || duplicateVertices > 0
    }
}

/// Réparations de maillage : diagnostics et opérations qui remettent la surface
/// en état sans toucher à la texture (les coordonnées UV suivent les sommets).
public enum MeshRepair {
    // MARK: - Diagnostics

    public static func diagnostics(of mesh: TriangleMesh) -> MeshDiagnostics {
        var result = MeshDiagnostics()
        result.triangleCount = mesh.triangles.count
        result.vertexCount = mesh.positions.count
        guard !mesh.triangles.isEmpty else { return result }

        let epsilon = areaEpsilon(for: mesh)
        var edgeUse: [EdgeKey: Int] = [:]
        var edgeDirection: [EdgeKey: Int] = [:]
        var used = Set<UInt32>()

        for triangle in mesh.triangles {
            let indices = [triangle.x, triangle.y, triangle.z]
            used.formUnion(indices)

            if indices[0] == indices[1] || indices[1] == indices[2] || indices[0] == indices[2] {
                result.degenerateTriangles += 1
            } else if area(of: triangle, in: mesh) <= epsilon {
                result.degenerateTriangles += 1
            }

            for i in 0..<3 {
                let a = indices[i]
                let b = indices[(i + 1) % 3]
                let key = EdgeKey(a, b)
                edgeUse[key, default: 0] += 1
                // Sens de parcours : +1 si a < b, -1 sinon.
                edgeDirection[key, default: 0] += a < b ? 1 : -1
            }
        }

        for (edge, use) in edgeUse {
            if use == 1 {
                result.boundaryEdges += 1
            } else if use > 2 {
                result.nonManifoldEdges += 1
            } else if use == 2, edgeDirection[edge] != 0 {
                // Les deux triangles parcourent l'arête dans le même sens (les
                // deux sens s'annuleraient sinon) : l'un des deux est retourné.
                result.inconsistentEdges += 1
            }
        }

        result.unusedVertices = mesh.positions.count - used.count
        result.duplicateVertices = duplicateVertexCount(in: mesh)
        result.componentCount = MeshCleanup.componentCount(of: mesh)
        return result
    }

    // MARK: - Soudure des sommets

    private struct WeldKey: Hashable {
        let x: Int
        let y: Int
        let z: Int
        let u: Int
        let v: Int
    }

    /// Soude les sommets superposés. Deux sommets ne fusionnent que s'ils portent
    /// la même coordonnée de texture : la texture n'est jamais dégradée.
    public static func weldVertices(
        in mesh: TriangleMesh,
        tolerance: Float
    ) -> (mesh: TriangleMesh, merged: Int) {
        guard !mesh.positions.isEmpty else { return (mesh, 0) }
        let tol = max(tolerance, 1e-7)
        let uvScale: Float = 8192

        var remap = [UInt32](repeating: 0, count: mesh.positions.count)
        var keys: [WeldKey: UInt32] = [:]
        var newPositions: [SIMD3<Float>] = []
        var newUVs: [SIMD2<Float>] = mesh.uvs == nil ? [] : []
        var merged = 0

        for (index, position) in mesh.positions.enumerated() {
            let uv = mesh.uvs.flatMap { index < $0.count ? $0[index] : nil }
            let key = WeldKey(
                x: Int((position.x / tol).rounded()),
                y: Int((position.y / tol).rounded()),
                z: Int((position.z / tol).rounded()),
                u: Int(((uv?.x ?? 0) * uvScale).rounded()),
                v: Int(((uv?.y ?? 0) * uvScale).rounded())
            )
            if let existing = keys[key] {
                remap[index] = existing
                merged += 1
            } else {
                let newIndex = UInt32(newPositions.count)
                keys[key] = newIndex
                remap[index] = newIndex
                newPositions.append(position)
                if mesh.uvs != nil {
                    newUVs.append(uv ?? SIMD2<Float>(0, 0))
                }
            }
        }

        guard merged > 0 else { return (mesh, 0) }

        var newTriangles: [SIMD3<UInt32>] = []
        newTriangles.reserveCapacity(mesh.triangles.count)
        for triangle in mesh.triangles {
            newTriangles.append(
                SIMD3(remap[Int(triangle.x)], remap[Int(triangle.y)], remap[Int(triangle.z)])
            )
        }
        let uvs = mesh.uvs == nil ? nil : newUVs
        return (
            TriangleMesh(positions: newPositions, triangles: newTriangles, uvs: uvs),
            merged
        )
    }

    // MARK: - Triangles dégénérés

    public static func removingDegenerateTriangles(
        from mesh: TriangleMesh
    ) -> (mesh: TriangleMesh, removed: Int) {
        let epsilon = areaEpsilon(for: mesh)
        var kept: [SIMD3<UInt32>] = []
        kept.reserveCapacity(mesh.triangles.count)
        for triangle in mesh.triangles {
            if triangle.x == triangle.y || triangle.y == triangle.z || triangle.x == triangle.z {
                continue
            }
            if area(of: triangle, in: mesh) <= epsilon { continue }
            kept.append(triangle)
        }
        guard kept.count != mesh.triangles.count else { return (mesh, 0) }
        return (
            TriangleMesh(positions: mesh.positions, triangles: kept, uvs: mesh.uvs),
            mesh.triangles.count - kept.count
        )
    }

    // MARK: - Sommets inutilisés

    public static func removingUnusedVertices(
        from mesh: TriangleMesh
    ) -> (mesh: TriangleMesh, removed: Int) {
        var used = Set<UInt32>()
        for triangle in mesh.triangles {
            used.formUnion([triangle.x, triangle.y, triangle.z])
        }
        guard used.count != mesh.positions.count else { return (mesh, 0) }

        var remap = [UInt32](repeating: 0, count: mesh.positions.count)
        var newPositions: [SIMD3<Float>] = []
        var newUVs: [SIMD2<Float>] = []
        for oldIndex in used.sorted() where Int(oldIndex) < mesh.positions.count {
            remap[Int(oldIndex)] = UInt32(newPositions.count)
            newPositions.append(mesh.positions[Int(oldIndex)])
            if let uvs = mesh.uvs, Int(oldIndex) < uvs.count {
                newUVs.append(uvs[Int(oldIndex)])
            }
        }
        let newTriangles = mesh.triangles.map {
            SIMD3(remap[Int($0.x)], remap[Int($0.y)], remap[Int($0.z)])
        }
        let uvs = (mesh.uvs != nil && newUVs.count == newPositions.count) ? newUVs : nil
        return (
            TriangleMesh(positions: newPositions, triangles: newTriangles, uvs: uvs),
            mesh.positions.count - newPositions.count
        )
    }

    // MARK: - Orientation des faces

    /// Rend l'orientation des faces cohérente à l'intérieur de chaque morceau :
    /// deux triangles voisins parcourent leur arête commune en sens inverse.
    public static func orientingFaces(
        of mesh: TriangleMesh
    ) -> (mesh: TriangleMesh, flipped: Int) {
        guard !mesh.triangles.isEmpty else { return (mesh, 0) }

        var edgeTriangles: [EdgeKey: [Int]] = [:]
        for (index, triangle) in mesh.triangles.enumerated() {
            let indices = [triangle.x, triangle.y, triangle.z]
            for i in 0..<3 {
                edgeTriangles[EdgeKey(indices[i], indices[(i + 1) % 3]), default: []].append(index)
            }
        }

        var triangles = mesh.triangles
        var visited = [Bool](repeating: false, count: triangles.count)
        var flipped = 0

        for seed in triangles.indices where !visited[seed] {
            visited[seed] = true
            var queue = [seed]
            var cursor = 0
            while cursor < queue.count {
                let current = queue[cursor]
                cursor += 1
                let indices = [triangles[current].x, triangles[current].y, triangles[current].z]
                for i in 0..<3 {
                    let a = indices[i]
                    let b = indices[(i + 1) % 3]
                    guard let neighbours = edgeTriangles[EdgeKey(a, b)] else { continue }
                    // Une arête à trois triangles ou plus reste ambiguë : on n'y touche pas.
                    guard neighbours.count == 2 else { continue }
                    for neighbour in neighbours where neighbour != current {
                        let sameDirection = traverses(triangles[neighbour], edge: (a, b))
                        if sameDirection {
                            triangles[neighbour] = SIMD3(
                                triangles[neighbour].x,
                                triangles[neighbour].z,
                                triangles[neighbour].y
                            )
                            flipped += 1
                        }
                        if !visited[neighbour] {
                            visited[neighbour] = true
                            queue.append(neighbour)
                        }
                    }
                }
            }
        }

        guard flipped > 0 else { return (mesh, 0) }
        return (
            TriangleMesh(positions: mesh.positions, triangles: triangles, uvs: mesh.uvs),
            flipped
        )
    }

    // MARK: - Réparation complète

    /// Enchaîne les réparations sûres : soudure, triangles dégénérés, orientation
    /// et bouchage des trous plus petits que `maxHoleEdges` arêtes.
    public static func repair(
        _ mesh: TriangleMesh,
        weldTolerance: Float,
        maxHoleEdges: Int
    ) -> (mesh: TriangleMesh, report: RepairReport) {
        var report = RepairReport()
        var current = mesh

        let welded = weldVertices(in: current, tolerance: weldTolerance)
        current = welded.mesh
        report.mergedVertices = welded.merged

        let cleaned = removingDegenerateTriangles(from: current)
        current = cleaned.mesh
        report.removedTriangles = cleaned.removed

        let oriented = orientingFaces(of: current)
        current = oriented.mesh
        report.flippedTriangles = oriented.flipped

        let filled = HoleFiller.fillHoles(in: current, maxBoundaryEdges: maxHoleEdges)
        current = filled.mesh
        report.filledHoles = filled.filled
        report.addedTriangles = filled.addedTriangles

        let compacted = removingUnusedVertices(from: current)
        current = compacted.mesh
        report.removedVertices = compacted.removed
        return (current, report)
    }

    // MARK: - Outils internes

    /// Seuil d'aire en dessous duquel un triangle est considéré comme dégénéré.
    static func areaEpsilon(for mesh: TriangleMesh) -> Float {
        guard let bounds = mesh.bounds() else { return 0 }
        let diagonal = (bounds.max - bounds.min).length
        let scale = max(diagonal, 1e-4)
        return scale * scale * 1e-9
    }

    static func area(of triangle: SIMD3<UInt32>, in mesh: TriangleMesh) -> Float {
        let count = mesh.positions.count
        guard Int(triangle.x) < count, Int(triangle.y) < count, Int(triangle.z) < count else {
            return 0
        }
        let a = mesh.positions[Int(triangle.x)]
        let b = mesh.positions[Int(triangle.y)]
        let c = mesh.positions[Int(triangle.z)]
        return (b - a).crossProduct(c - a).length * 0.5
    }

    private static func duplicateVertexCount(in mesh: TriangleMesh) -> Int {
        var seen = Set<WeldKey>()
        var duplicates = 0
        let tol: Float = 1e-6
        let uvScale: Float = 8192
        for (index, position) in mesh.positions.enumerated() {
            let uv = mesh.uvs.flatMap { index < $0.count ? $0[index] : nil }
            let key = WeldKey(
                x: Int((position.x / tol).rounded()),
                y: Int((position.y / tol).rounded()),
                z: Int((position.z / tol).rounded()),
                u: Int(((uv?.x ?? 0) * uvScale).rounded()),
                v: Int(((uv?.y ?? 0) * uvScale).rounded())
            )
            if !seen.insert(key).inserted { duplicates += 1 }
        }
        return duplicates
    }

    private static func traverses(_ triangle: SIMD3<UInt32>, edge: (UInt32, UInt32)) -> Bool {
        let indices = [triangle.x, triangle.y, triangle.z]
        for i in 0..<3 where indices[i] == edge.0 && indices[(i + 1) % 3] == edge.1 {
            return true
        }
        return false
    }
}

/// Compte rendu d'une réparation complète.
public struct RepairReport: Sendable, Equatable {
    public var mergedVertices = 0
    public var removedTriangles = 0
    public var flippedTriangles = 0
    public var filledHoles = 0
    public var addedTriangles = 0
    public var removedVertices = 0

    public init() {}

    public var isEmpty: Bool {
        mergedVertices == 0 && removedTriangles == 0 && flippedTriangles == 0
            && filledHoles == 0 && removedVertices == 0
    }

    public var summary: String {
        guard !isEmpty else { return "Rien à réparer : le maillage est déjà propre." }
        var parts: [String] = []
        if mergedVertices > 0 { parts.append("\(mergedVertices) sommets soudés") }
        if removedTriangles > 0 { parts.append("\(removedTriangles) triangles dégénérés retirés") }
        if flippedTriangles > 0 { parts.append("\(flippedTriangles) faces réorientées") }
        if filledHoles > 0 { parts.append("\(filledHoles) trous bouchés (+\(addedTriangles) triangles)") }
        if removedVertices > 0 { parts.append("\(removedVertices) sommets inutilisés retirés") }
        return parts.joined(separator: ", ")
    }
}
