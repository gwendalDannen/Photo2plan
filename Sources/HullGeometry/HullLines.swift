import Foundation
import simd

/// Une courbe navale 2D extraite de la coque.
/// - station : coupe transversale, coordonnées (largeur y, hauteur z)
/// - waterline : ligne d'eau, coordonnées (longueur x, largeur y)
/// - buttock : longitudinale, coordonnées (longueur x, hauteur z)
/// - diagonal : diagonale à 45°, coordonnées (longueur x, distance dans le plan)
public struct HullSection: Identifiable, Sendable {
    public enum Kind: String, Sendable, Codable, CaseIterable, Identifiable {
        case station
        case waterline
        case buttock
        case diagonal

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .station: return "Sections"
            case .waterline: return "Lignes d'eau"
            case .buttock: return "Longitudinales"
            case .diagonal: return "Diagonales"
            }
        }
    }

    public let id: UUID
    public let kind: Kind
    public let position: Double
    public let points: [SIMD2<Double>]
    public let isClosed: Bool

    public init(id: UUID = UUID(), kind: Kind, position: Double, points: [SIMD2<Double>], isClosed: Bool) {
        self.id = id
        self.kind = kind
        self.position = position
        self.points = points
        self.isClosed = isClosed
    }
}

public struct HullLineSet: Sendable {
    public let stations: [HullSection]
    public let waterlines: [HullSection]
    public let buttocks: [HullSection]
    public let diagonals: [HullSection]
    /// Positions demandées qui n'ont rencontré aucune surface : le maillage y est
    /// ouvert ou creux, la courbe n'existe pas.
    public let skippedPositions: [HullSection.Kind: [Double]]

    public init(
        stations: [HullSection] = [],
        waterlines: [HullSection] = [],
        buttocks: [HullSection] = [],
        diagonals: [HullSection] = [],
        skippedPositions: [HullSection.Kind: [Double]] = [:]
    ) {
        self.stations = stations
        self.waterlines = waterlines
        self.buttocks = buttocks
        self.diagonals = diagonals
        self.skippedPositions = skippedPositions
    }

    /// Positions ignorées, mises en forme pour un message.
    public var skippedSummary: String {
        skippedPositions
            .sorted { $0.key.rawValue < $1.key.rawValue }
            .flatMap { kind, positions in
                positions.map { "\(kind.rawValue) \(String(format: "%.2f", $0))" }
            }
            .joined(separator: ", ")
    }
}

public enum HullLines {
    /// Extrait les familles de courbes navales du maillage.
    /// Convention : X = longueur, Y = largeur, Z = hauteur.
    ///
    /// Chaque famille peut recevoir des positions explicites (dans l'axe qui la
    /// concerne : X pour les sections, Z pour les lignes d'eau, Y pour les
    /// longitudinales). Sans positions, `count` courbes sont réparties régulièrement.
    public static func extract(
        from mesh: TriangleMesh,
        stationCount: Int = 11,
        waterlineCount: Int = 9,
        buttockCount: Int = 7,
        diagonalCount: Int = 5,
        insetFraction: Double = 0.02,
        stationPositions: [Double]? = nil,
        waterlinePositions: [Double]? = nil,
        buttockPositions: [Double]? = nil,
        diagonalPositions: [Double]? = nil
    ) -> HullLineSet {
        guard mesh.bounds() != nil else {
            return HullLineSet()
        }

        let stations = extractKind(
            mesh: mesh,
            kind: .station,
            count: stationCount,
            insetFraction: insetFraction,
            explicitPositions: stationPositions
        )
        let waterlines = extractKind(
            mesh: mesh,
            kind: .waterline,
            count: waterlineCount,
            insetFraction: insetFraction,
            explicitPositions: waterlinePositions
        )
        let buttocks = extractKind(
            mesh: mesh,
            kind: .buttock,
            count: buttockCount,
            insetFraction: insetFraction,
            explicitPositions: buttockPositions
        )
        let diagonals = extractKind(
            mesh: mesh,
            kind: .diagonal,
            count: diagonalCount,
            insetFraction: insetFraction,
            explicitPositions: diagonalPositions
        )

        var skipped: [HullSection.Kind: [Double]] = [:]
        if !stations.skipped.isEmpty { skipped[.station] = stations.skipped }
        if !waterlines.skipped.isEmpty { skipped[.waterline] = waterlines.skipped }
        if !buttocks.skipped.isEmpty { skipped[.buttock] = buttocks.skipped }
        if !diagonals.skipped.isEmpty { skipped[.diagonal] = diagonals.skipped }

        return HullLineSet(
            stations: stations.sections,
            waterlines: waterlines.sections,
            buttocks: buttocks.sections,
            diagonals: diagonals.sections,
            skippedPositions: skipped
        )
    }

    /// Axe le long duquel on découpe une famille de courbes (nil pour les
    /// diagonales, dont le plan est incliné à 45° et n'a pas d'axe unique).
    public static func axisIndex(for kind: HullSection.Kind) -> Int? {
        switch kind {
        case .station: return 0
        case .waterline: return 2
        case .buttock: return 1
        case .diagonal: return nil
        }
    }

    /// Normale du plan de coupe d'une famille. Toutes les normales ont des
    /// composantes positives ou nulles.
    private static func normal(for kind: HullSection.Kind) -> SIMD3<Float> {
        switch kind {
        case .station: return SIMD3(1, 0, 0)
        case .waterline: return SIMD3(0, 0, 1)
        case .buttock: return SIMD3(0, 1, 0)
        case .diagonal: return simd_normalize(SIMD3<Float>(0, 1, 1))
        }
    }

    /// Bornes de la coordonnée de découpe (projection des coins de la boîte
    /// englobante sur la normale du plan).
    private static func sliceRange(
        in mesh: TriangleMesh, kind: HullSection.Kind
    ) -> (low: Double, high: Double)? {
        guard let bounds = mesh.bounds() else { return nil }
        let n = normal(for: kind)
        let low = Double(n.x * bounds.min.x + n.y * bounds.min.y + n.z * bounds.min.z)
        let high = Double(n.x * bounds.max.x + n.y * bounds.max.y + n.z * bounds.max.z)
        return (low, high)
    }

    /// Positions par défaut d'une famille dans les bornes du maillage.
    public static func defaultPositions(
        in mesh: TriangleMesh,
        kind: HullSection.Kind,
        count: Int,
        insetFraction: Double = 0.02
    ) -> [Double] {
        guard count > 0, let range = sliceRange(in: mesh, kind: kind) else { return [] }
        let low = range.low
        let high = range.high
        let span = high - low
        guard span > 0 else { return [] }
        let inset = span * insetFraction
        // Une seule courbe demandée : on la place au milieu de la plage.
        if count == 1 { return [(low + high) / 2] }
        let step = (span - 2 * inset) / Double(count - 1)
        return (0..<count).map { low + inset + step * Double($0) }
    }

    private struct KindExtraction {
        var sections: [HullSection] = []
        var skipped: [Double] = []
    }

    /// Périmètre d'une polyligne, pour distinguer la coque des débris.
    private static func perimeter(_ points: [SIMD3<Float>]) -> Double {
        guard points.count > 1 else { return 0 }
        var total: Double = 0
        for index in 1..<points.count {
            let delta = points[index] - points[index - 1]
            total += Double(delta.length)
        }
        return total
    }

    private static func extractKind(
        mesh: TriangleMesh,
        kind: HullSection.Kind,
        count: Int,
        insetFraction: Double,
        explicitPositions: [Double]? = nil
    ) -> KindExtraction {
        let normal = normal(for: kind)
        guard let range = sliceRange(in: mesh, kind: kind) else { return KindExtraction() }
        let low = range.low
        let high = range.high

        let positions: [Double]
        if let explicitPositions, !explicitPositions.isEmpty {
            // Une position nettement hors bornes est laissée telle quelle : elle ne
            // coupera rien et sera signalée, au lieu d'être ramenée en silence sur
            // le bord où elle produit une courbe dégénérée.
            let span = high - low
            let tolerance = span * 0.01
            positions = explicitPositions
                .filter { $0.isFinite }
                .map { value in
                    if value < low - tolerance || value > high + tolerance { return value }
                    return min(max(value, low), high)
                }
                .sorted()
        } else {
            guard count > 0 else { return KindExtraction() }
            positions = defaultPositions(
                in: mesh,
                kind: kind,
                count: count,
                insetFraction: insetFraction
            )
            guard !positions.isEmpty else { return KindExtraction() }
        }

        var result = KindExtraction()
        for position in positions {
            let plane = Plane(point: normal * Float(position), normal: normal)
            let polylines = intersect(mesh: mesh, plane: plane).filter { $0.points.count >= 3 }
            guard !polylines.isEmpty else {
                result.skipped.append(position)
                continue
            }

            // Un plan coupe la coque mais aussi le pont, des débris ou des surfaces
            // internes. On ne garde que la plus grande boucle, pour que « N positions »
            // donne exactement N courbes. Un catamaran devra se traiter en deux passes.
            let perimeters = polylines.map { perimeter($0.points) }
            guard let bestIndex = perimeters.indices.max(by: { perimeters[$0] < perimeters[$1] }) else {
                result.skipped.append(position)
                continue
            }
            let polyline = polylines[bestIndex]
            let points = polyline.points.map { project($0, kind: kind) }
            result.sections.append(
                HullSection(
                    kind: kind,
                    position: position,
                    points: points,
                    isClosed: polyline.isClosed
                )
            )
        }
        return result
    }

    private static func project(_ point: SIMD3<Float>, kind: HullSection.Kind) -> SIMD2<Double> {
        switch kind {
        case .station: return SIMD2(Double(point.y), Double(point.z))
        case .waterline: return SIMD2(Double(point.x), Double(point.y))
        case .buttock: return SIMD2(Double(point.x), Double(point.z))
        case .diagonal:
            // Coordonnées dans le plan incliné : x le long de la coque,
            // (y - z) / √2 le long de la diagonale.
            return SIMD2(Double(point.x), Double(point.y - point.z) / sqrt(2.0))
        }
    }
}
