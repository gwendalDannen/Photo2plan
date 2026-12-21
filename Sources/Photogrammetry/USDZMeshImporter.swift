import Foundation
import AppKit
import ModelIO
import SceneKit
import HullGeometry

/// Modèle importé : géométrie, coordonnées de texture et texture encodée en PNG.
public struct ImportedModel: Sendable {
    public var mesh: TriangleMesh
    public var texture: Data?

    public init(mesh: TriangleMesh, texture: Data? = nil) {
        self.mesh = mesh
        self.texture = texture
    }
}

/// Convertit un modèle USDZ produit par Object Capture en TriangleMesh exploitable.
public enum USDZMeshImporter {
    /// Taille réelle d'un `float3` dans un buffer : 12 octets.
    /// `MemoryLayout<SIMD3<Float>>.size` vaut 16 (padding à quatre composantes)
    /// et ne doit jamais servir de pas de lecture.
    private static let float3ByteCount = 3 * MemoryLayout<Float>.size

    /// Lit trois `Float` consécutifs : `SIMD3` occupant 16 octets en mémoire,
    /// le lire directement depuis un buffer tassé à 12 décalerait les sommets.
    private static func readFloat3(_ raw: UnsafeRawBufferPointer, at byteOffset: Int) -> SIMD3<Float> {
        let x = raw.loadUnaligned(fromByteOffset: byteOffset, as: Float.self)
        let y = raw.loadUnaligned(fromByteOffset: byteOffset + MemoryLayout<Float>.size, as: Float.self)
        let z = raw.loadUnaligned(fromByteOffset: byteOffset + 2 * MemoryLayout<Float>.size, as: Float.self)
        return SIMD3(x, y, z)
    }

    public static func loadTriangleMesh(from url: URL) throws -> TriangleMesh {
        try load(from: url).mesh
    }

    /// Charge la géométrie, ses coordonnées de texture et la texture du modèle.
    public static func load(from url: URL) throws -> ImportedModel {
        if let mesh = loadWithModelIO(url: url) {
            return ImportedModel(mesh: mesh, texture: texturePNG(from: url))
        }
        if let mesh = loadWithSceneKit(url: url) {
            return ImportedModel(mesh: mesh, texture: texturePNG(from: url))
        }
        throw MeshError.emptyMesh
    }

    /// Récupère la texture diffuse du USDZ via SceneKit, sous forme de PNG.
    /// SceneKit est le seul à exposer la texture déjà décodée du paquet USDZ.
    static func texturePNG(from url: URL) -> Data? {
        // 1. L'archive USDZ contient la texture produite par Object Capture.
        if let baked = USDZArchive.diffuseTexture(in: url) {
            return baked
        }
        // 2. Repli : matériau diffus exposé par SceneKit.
        guard let scene = try? SCNScene(url: url, options: nil) else { return nil }
        var image: NSImage?
        scene.rootNode.enumerateHierarchy { node, stop in
            guard image == nil, let material = node.geometry?.firstMaterial else { return }
            if let content = material.diffuse.contents as? NSImage {
                image = content
                stop.pointee = true
            } else if let contentURL = material.diffuse.contents as? URL,
                      let data = try? Data(contentsOf: contentURL),
                      let decoded = NSImage(data: data) {
                image = decoded
                stop.pointee = true
            }
        }
        guard let image,
              let tiff = image.tiffRepresentation,
              let representation = NSBitmapImageRep(data: tiff) else { return nil }
        return representation.representation(using: .png, properties: [:])
    }

    /// Lit les coordonnées de texture d'un maillage ModelIO.
    static func readUVs(from mesh: MDLMesh, vertexCount: Int) -> [SIMD2<Float>]? {
        let attributes = mesh.vertexDescriptor.attributes.compactMap { $0 as? MDLVertexAttribute }
        guard let uvAttribute = attributes.first(where: {
            $0.name.caseInsensitiveCompare(MDLVertexAttributeTextureCoordinate) == .orderedSame
        }) else { return nil }

        let bufferIndex = uvAttribute.bufferIndex
        guard bufferIndex < mesh.vertexBuffers.count else { return nil }
        let layout = mesh.vertexDescriptor.layouts[bufferIndex] as? MDLVertexBufferLayout
        var stride = Int(layout?.stride ?? 0)
        let uvByteCount = 2 * MemoryLayout<Float>.size
        if stride < uvByteCount { stride = uvByteCount }

        let data = data(from: mesh.vertexBuffers[bufferIndex])
        let offset = uvAttribute.offset
        var uvs: [SIMD2<Float>] = []
        uvs.reserveCapacity(vertexCount)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for index in 0..<vertexCount {
                let byteOffset = offset + index * stride
                guard byteOffset + uvByteCount <= data.count else { break }
                let u = raw.loadUnaligned(fromByteOffset: byteOffset, as: Float.self)
                let v = raw.loadUnaligned(fromByteOffset: byteOffset + MemoryLayout<Float>.size, as: Float.self)
                uvs.append(SIMD2(u, v))
            }
        }
        return uvs.count == vertexCount ? uvs : nil
    }

    private static func loadWithModelIO(url: URL) -> TriangleMesh? {
        let asset = MDLAsset(url: url)
        var positions: [SIMD3<Float>] = []
        var triangles: [SIMD3<UInt32>] = []
        var uvs: [SIMD2<Float>] = []
        var everyMeshHasUVs = true

        // Object Capture range le maillage à deux niveaux sous la racine
        // (ObjectCapture → Geometry → MDLMesh) : sans parcours récursif,
        // aucun MDLMesh n'est trouvé et le repli SceneKit lit une géométrie
        // tronquée dont les indices sortent des bornes.
        var meshes: [MDLMesh] = []
        for objectIndex in 0..<asset.count {
            collectMeshes(from: asset.object(at: objectIndex), into: &meshes)
        }

        for mesh in meshes {
            let descriptor = mesh.vertexDescriptor
            let attributes = descriptor.attributes.compactMap { $0 as? MDLVertexAttribute }
            let positionAttribute = attributes.first {
                $0.name.caseInsensitiveCompare(MDLVertexAttributePosition) == .orderedSame
            }

            let bufferIndex = positionAttribute?.bufferIndex ?? 0
            let offset = positionAttribute?.offset ?? 0
            guard bufferIndex < mesh.vertexBuffers.count else { continue }
            let vertexBuffer = mesh.vertexBuffers[bufferIndex]

            let layout = descriptor.layouts[bufferIndex] as? MDLVertexBufferLayout
            var stride = Int(layout?.stride ?? 0)
            if stride < float3ByteCount {
                stride = float3ByteCount
            }

            let vertexCount = Int(mesh.vertexCount)
            guard vertexCount > 0 else { continue }

            let vertexData = data(from: vertexBuffer)
            guard vertexData.count >= offset + float3ByteCount else { continue }

            let baseIndex = UInt32(positions.count)
            let bufferPositions = vertexData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [SIMD3<Float>] in
                var result: [SIMD3<Float>] = []
                result.reserveCapacity(vertexCount)
                for i in 0..<vertexCount {
                    let byteOffset = offset + i * stride
                    guard byteOffset + float3ByteCount <= vertexData.count else { break }
                    result.append(readFloat3(raw, at: byteOffset))
                }
                return result
            }
            positions.append(contentsOf: bufferPositions)

            if let meshUVs = readUVs(from: mesh, vertexCount: vertexCount),
               meshUVs.count == bufferPositions.count {
                uvs.append(contentsOf: meshUVs)
            } else {
                everyMeshHasUVs = false
            }

            for case let submesh as MDLSubmesh in (mesh.submeshes ?? []) {
                let indexCount = submesh.indexCount
                guard indexCount >= 3 else { continue }
                let indexData = data(from: submesh.indexBuffer)
                switch submesh.indexType {
                case .uInt32:
                    indexData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                        appendTriangles(
                            from: raw.assumingMemoryBound(to: UInt32.self),
                            count: min(indexCount, indexData.count / MemoryLayout<UInt32>.size),
                            vertexLimit: vertexCount,
                            offset: baseIndex,
                            into: &triangles
                        )
                    }
                case .uInt16:
                    indexData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                        appendTriangles(
                            from: raw.assumingMemoryBound(to: UInt16.self),
                            count: min(indexCount, indexData.count / MemoryLayout<UInt16>.size),
                            vertexLimit: vertexCount,
                            offset: baseIndex,
                            into: &triangles
                        )
                    }
                case .invalid, .uInt8:
                    break
                @unknown default:
                    break
                }
            }
        }

        guard !triangles.isEmpty else { return nil }
        let textureCoordinates = (everyMeshHasUVs && uvs.count == positions.count) ? uvs : nil
        return TriangleMesh(positions: positions, triangles: triangles, uvs: textureCoordinates)
    }

    /// Rassemble tous les `MDLMesh` d'une hiérarchie ModelIO, à n'importe quelle profondeur.
    private static func collectMeshes(from object: MDLObject, into meshes: inout [MDLMesh]) {
        if let mesh = object as? MDLMesh {
            meshes.append(mesh)
        }
        for child in object.children.objects {
            collectMeshes(from: child, into: &meshes)
        }
    }

    private static func loadWithSceneKit(url: URL) -> TriangleMesh? {
        guard let scene = try? SCNScene(url: url, options: nil) else { return nil }
        var positions: [SIMD3<Float>] = []
        var triangles: [SIMD3<UInt32>] = []

        scene.rootNode.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry,
                  let vertexSource = geometry.sources(for: .vertex).first,
                  vertexSource.usesFloatComponents,
                  vertexSource.componentsPerVector >= 3,
                  vertexSource.bytesPerComponent == MemoryLayout<Float>.size else { return }

            let vertexData = vertexSource.data
            let stride = max(vertexSource.dataStride, float3ByteCount)
            let offset = vertexSource.dataOffset
            let count = vertexSource.vectorCount
            let baseIndex = UInt32(positions.count)

            vertexData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                for i in 0..<count {
                    let byteOffset = offset + i * stride
                    guard byteOffset + float3ByteCount <= vertexData.count else { break }
                    positions.append(readFloat3(raw, at: byteOffset))
                }
            }

            for element in geometry.elements {
                guard element.primitiveType == .triangles else { continue }
                let indexCount = element.primitiveCount * 3
                guard indexCount >= 3 else { continue }
                let indexData = element.data
                let bytesPerIndex = element.bytesPerIndex
                // Indices locaux à cette géométrie : la limite est le nombre de
                // sommets réellement lus, pas le vectorCount annoncé.
                let vertexLimit = positions.count - Int(baseIndex)
                guard vertexLimit > 0 else { continue }
                indexData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                    if bytesPerIndex == MemoryLayout<UInt32>.size {
                        appendTriangles(
                            from: raw.assumingMemoryBound(to: UInt32.self),
                            count: min(indexCount, indexData.count / MemoryLayout<UInt32>.size),
                            vertexLimit: vertexLimit,
                            offset: baseIndex,
                            into: &triangles
                        )
                    } else if bytesPerIndex == MemoryLayout<UInt16>.size {
                        appendTriangles(
                            from: raw.assumingMemoryBound(to: UInt16.self),
                            count: min(indexCount, indexData.count / MemoryLayout<UInt16>.size),
                            vertexLimit: vertexLimit,
                            offset: baseIndex,
                            into: &triangles
                        )
                    }
                }
            }
        }

        guard !triangles.isEmpty else { return nil }
        return TriangleMesh(positions: positions, triangles: triangles)
    }

    private static func data(from buffer: MDLMeshBuffer) -> Data {
        let map = buffer.map()
        return Data(bytes: map.bytes, count: buffer.length)
    }

    /// Ajoute les triangles d'un buffer d'indices en écartant ceux qui
    /// référencent des sommets inexistants : un USDZ converti par SceneKit peut
    /// livrer un buffer d'indices plus large que la source de sommets.
    private static func appendTriangles<Scalar: FixedWidthInteger>(
        from indices: UnsafeBufferPointer<Scalar>,
        count: Int,
        vertexLimit: Int,
        offset: UInt32,
        into triangles: inout [SIMD3<UInt32>]
    ) {
        var i = 0
        while i + 2 < count {
            let a = Int(indices[i])
            let b = Int(indices[i + 1])
            let c = Int(indices[i + 2])
            if a < vertexLimit, b < vertexLimit, c < vertexLimit {
                triangles.append(
                    SIMD3(
                        offset + UInt32(a),
                        offset + UInt32(b),
                        offset + UInt32(c)
                    )
                )
            }
            i += 3
        }
    }
}
