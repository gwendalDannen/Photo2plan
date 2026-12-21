import Foundation
import HullGeometry

extension HullSection: HullSectionLike {}

public enum StationFairing {
    /// Lissage multi-sections : les sections sont ré-échantillonnées dans une base commune
    /// (même nombre de points, même point de départ) puis lissées dans DEUX directions :
    ///
    /// 1. **Le long de chaque courbe** (`alongCurvePasses`) : chaque section devient une
    ///    belle courbe individuelle, sans les petits à-coups du maillage.
    /// 2. **Entre les sections** (`passes`, `lambda`) : les coefficients correspondants
    ///    sont lissés le long de l'axe des stations, ce qui rend le plan "fair"
    ///    (sans bosses) au lieu de sections lisses mais incohérentes entre elles.
    ///
    /// Les deux utilisent une **combinaison convexe** de voisins
    /// (`PolylineMath.smoothConvex`) : les poids sont positifs et somment à 1 pour toute
    /// force dans [0, 1]. Le résultat reste donc dans l'enveloppe des points d'origine :
    /// il n'y a JAMAIS de dépassement. L'ancien schéma
    /// `current + lambda*((prev+follow)/2 - current)` devenait instable au-delà de
    /// lambda = 0,5 — le mode « une section au-dessus, la suivante en dessous » était
    /// amplifié à chaque passe, d'où une force qui « dépassait » et des courbes en
    /// dents de scie.
    ///
    /// Courbes ouvertes : les extrémités restent figées (étrave, tableau) et les
    /// sections extrêmes ne sont pas déplacées par le lissage inter-sections.
    public static func fair(
        _ sections: [HullSection],
        sampleCount: Int = 64,
        passes: Int = 3,
        lambda: Double = 0.5,
        alongCurvePasses: Int = 1
    ) -> [HullSection] {
        let sorted = sections.sorted { $0.position < $1.position }
        guard sorted.count > 2, sampleCount >= 2 else { return sorted }

        var matrix: [[SIMD2<Double>]] = []
        for section in sorted {
            var points = section.points
            if section.isClosed {
                points = PolylineMath.rotateToDominantStart(points)
            }
            var sampled = PolylineMath.resample(points, count: sampleCount, closed: section.isClosed)
            // 1. Lissage le long de la courbe elle-même.
            if alongCurvePasses > 0 {
                sampled = PolylineMath.smooth(
                    sampled, passes: alongCurvePasses, force: 1.0, closed: section.isClosed
                )
            }
            matrix.append(sampled)
        }

        // 2. Lissage entre les sections, par combinaison convexe (jamais d'overshoot).
        let force = min(max(lambda, 0), 1)
        var smoothed = matrix
        for _ in 0..<max(passes, 0) {
            var next = smoothed
            for row in 1..<(smoothed.count - 1) {
                for column in 0..<sampleCount {
                    let previous = smoothed[row - 1][column]
                    let current = smoothed[row][column]
                    let following = smoothed[row + 1][column]
                    let average = (previous + current * 2 + following) / 4
                    next[row][column] = current * (1 - force) + average * force
                }
            }
            smoothed = next
        }

        return zip(sorted, smoothed).map { section, points in
            HullSection(
                id: section.id,
                kind: section.kind,
                position: section.position,
                points: points,
                isClosed: section.isClosed
            )
        }
    }

    /// MOYENNAGE d'une famille de courbes : renvoie une courbe moyenne
    /// représentative (toutes les courbes ré-échantillonnées puis moyennées
    /// point par point), ou nil si la famille est trop pauvre.
    public static func averagedCurve(
        _ sections: [HullSection],
        sampleCount: Int = 64
    ) -> HullSection? {
        guard let average = PolylineMath.averageCurve(sections, sampleCount: sampleCount),
              let first = sections.first else { return nil }
        return HullSection(
            id: first.id,
            kind: first.kind,
            position: average.position,
            points: average.points,
            isClosed: average.isClosed
        )
    }

    /// MOYENNAGE glissant appliqué à chaque courbe de la famille : adoucit le
    /// bruit de mesure (photogrammétrie) sans déformer la forme générale,
    /// contrairement à un lissage trop fort.
    public static func movingAveraged(
        _ sections: [HullSection],
        window: Int = 5
    ) -> [HullSection] {
        sections.map { section in
            HullSection(
                id: section.id,
                kind: section.kind,
                position: section.position,
                points: PolylineMath.movingAverage(section.points, window: window, closed: section.isClosed),
                isClosed: section.isClosed
            )
        }
    }
}
