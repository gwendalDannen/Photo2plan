import Foundation

/// Repère de travail appliqué au maillage brut issu de la photogrammétrie.
///
/// Object Capture ne connaît ni l'orientation ni l'origine du bateau : le maillage
/// arrive dans un repère arbitraire. Sans intervention, l'origine est placée au
/// centre du bateau en longueur et en largeur, à la hauteur de la quille. Le repère
/// par droites (origine et directions cliquées dans la vue 3D) prend le relais.
public struct MeshAlignment: Sendable, Equatable {
    /// Repère construit à la main : une origine et deux directions cliquées.
    public struct CustomBasis: Sendable, Equatable {
        /// Point cliqué pour l'origine (coordonnées du maillage importé).
        public var origin: SIMD3<Float>
        /// Point cliqué qui donne la direction de la longueur.
        public var lengthPoint: SIMD3<Float>
        /// Point cliqué qui donne la direction de la hauteur (verticale).
        public var heightPoint: SIMD3<Float>

        public init(origin: SIMD3<Float>, lengthPoint: SIMD3<Float>, heightPoint: SIMD3<Float>) {
            self.origin = origin
            self.lengthPoint = lengthPoint
            self.heightPoint = heightPoint
        }

        /// Base orthonormée directe (X longueur, Y largeur, Z hauteur) : la hauteur
        /// est orthogonalisée contre la longueur, la largeur est leur produit vectoriel.
        public func basis() -> (origin: SIMD3<Float>, x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>)? {
            let rawX = lengthPoint - origin
            guard rawX.length > 1e-5 else { return nil }
            let x = rawX.normalized
            let rawZ = heightPoint - origin
            guard rawZ.length > 1e-5 else { return nil }
            let z = (rawZ - x * rawZ.dotProduct(x)).normalized
            guard z.length > 0.5 else { return nil }
            let y = z.crossProduct(x).normalized
            guard y.length > 0.5 else { return nil }
            return (origin, x, y, z)
        }
    }

    /// Repère manuel par droites, prioritaire dès qu'il est renseigné.
    public var customBasis: CustomBasis?
    /// Décalage fin appliqué après le placement de l'origine.
    public var offset: SIMD3<Float>

    public init(customBasis: CustomBasis? = nil, offset: SIMD3<Float> = .zero) {
        self.customBasis = customBasis
        self.offset = offset
    }

    public static let identity = MeshAlignment()

    /// Applique le changement de repère au maillage.
    public func apply(to mesh: TriangleMesh) -> TriangleMesh {
        guard !mesh.positions.isEmpty else { return mesh }
        let basis = customBasis?.basis()
        var positions = mesh.positions.map { point -> SIMD3<Float> in
            guard let basis else { return point }
            let relative = point - basis.origin
            return SIMD3(
                relative.dotProduct(basis.x),
                relative.dotProduct(basis.y),
                relative.dotProduct(basis.z)
            )
        }
        var translation = offset
        if basis == nil {
            // Origine par défaut : base centrée (X/Y au centre, Z à la quille).
            var low = positions[0], high = positions[0]
            for point in positions {
                low = SIMD3(min(low.x, point.x), min(low.y, point.y), min(low.z, point.z))
                high = SIMD3(max(high.x, point.x), max(high.y, point.y), max(high.z, point.z))
            }
            translation += SIMD3((low.x + high.x) / 2, (low.y + high.y) / 2, low.z)
        }
        for index in positions.indices {
            positions[index] -= translation
        }
        return TriangleMesh(positions: positions, triangles: mesh.triangles, uvs: mesh.uvs)
    }
}

/// Échelle réelle du maillage.
///
/// Object Capture ne restitue pas les dimensions : le maillage est dans une unité
/// arbitraire. Une fois la longueur du bateau saisie, on en déduit le facteur à
/// appliquer aux coordonnées exportées pour obtenir des mètres.
public struct HullScale: Sendable, Equatable {
    /// Mètres par unité du maillage (1 = non calibré).
    public var metersPerUnit: Double

    public init(metersPerUnit: Double = 1) {
        self.metersPerUnit = metersPerUnit
    }

    public static let identity = HullScale()

    public var isCalibrated: Bool {
        abs(metersPerUnit - 1) > 1e-9
    }

    /// Facteur déduit d'une longueur cible et de la longueur mesurée dans le maillage.
    /// Renvoie l'identité si l'une des deux valeurs est inutilisable.
    public static func deriving(boatLengthMeters: Double, modelLength: Double) -> HullScale {
        guard boatLengthMeters > 0, modelLength > 0, boatLengthMeters.isFinite, modelLength.isFinite else {
            return .identity
        }
        return HullScale(metersPerUnit: boatLengthMeters / modelLength)
    }

    public func scaled(_ value: Double) -> Double {
        value * metersPerUnit
    }
}
