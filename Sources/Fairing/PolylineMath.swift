import Foundation
import simd

public enum PolylineMath {
    /// Ré-échantillonne une polyligne en `count` points équirépartis en distance cumulée.
    public static func resample(_ points: [SIMD2<Double>], count: Int, closed: Bool) -> [SIMD2<Double>] {
        guard points.count >= 2, count >= 2 else { return points }

        var lengths: [Double] = [0]
        var total = 0.0
        let segmentCount = closed ? points.count : points.count - 1
        for i in 0..<segmentCount {
            let a = points[i]
            let b = points[(i + 1) % points.count]
            total += (b - a).norm
            lengths.append(total)
        }
        guard total > 0 else { return Array(repeating: points[0], count: count) }

        var result: [SIMD2<Double>] = []
        var segment = 0
        let denominator = closed ? Double(count) : Double(count - 1)
        for k in 0..<count {
            let target = total * Double(k) / denominator
            while segment < lengths.count - 2 && lengths[segment + 1] < target {
                segment += 1
            }
            let segmentStart = lengths[segment]
            let segmentEnd = lengths[segment + 1]
            let t = segmentEnd > segmentStart ? (target - segmentStart) / (segmentEnd - segmentStart) : 0
            let a = points[segment % points.count]
            let b = points[(segment + 1) % points.count]
            result.append(a + (b - a) * t)
        }
        return result
    }

    /// Lissage d'une courbe par combinaison CONVEXE de ses voisins :
    /// `next[i] = (1-force)*current[i] + force*(prev + 2*current + next)/4`.
    ///
    /// Tous les poids sont positifs et somment à 1 pour toute `force` dans
    /// [0, 1] : le résultat reste dans l'enveloppe des points d'origine, il n'y
    /// a donc JAMAIS de dépassement (overshoot) ni d'oscillation en damier.
    /// L'ancien schéma `current + lambda*((prev+follow)/2 - current)` devenait
    /// instable au-delà de lambda = 0,5 (le mode « une section au-dessus, la
    /// suivante en dessous » était amplifié) : c'est ce qui faisait « dépasser »
    /// la force de lissage.
    ///
    /// Courbe ouverte : les extrémités restent figées (étrave, tableau).
    public static func smoothConvex(
        _ points: [SIMD2<Double>],
        force: Double = 1.0,
        closed: Bool
    ) -> [SIMD2<Double>] {
        guard points.count >= 3 else { return points }
        let force = min(max(force, 0), 1)
        let count = points.count
        var next = points
        for i in points.indices {
            if !closed && (i == 0 || i == count - 1) { continue }
            let previous = points[(i - 1 + count) % count]
            let following = points[(i + 1) % count]
            let average = (previous + points[i] * 2 + following) / 4
            next[i] = points[i] * (1 - force) + average * force
        }
        return next
    }

    /// Applique `smoothConvex` `passes` fois de suite.
    public static func smooth(
        _ points: [SIMD2<Double>],
        passes: Int,
        force: Double = 1.0,
        closed: Bool
    ) -> [SIMD2<Double>] {
        var current = points
        for _ in 0..<max(passes, 0) {
            current = smoothConvex(current, force: force, closed: closed)
        }
        return current
    }

    /// Moyenne glissante d'une courbe : chaque point devient la moyenne de sa
    /// fenêtre de `window` voisins (impair, >= 3). Combinaison convexe elle
    /// aussi : adoucit le bruit de mesure sans déformer la courbe.
    /// Courbe ouverte : les extrémités sont moyennées sur une fenêtre tronquée.
    public static func movingAverage(
        _ points: [SIMD2<Double>],
        window: Int = 5,
        closed: Bool
    ) -> [SIMD2<Double>] {
        let window = max(window, 1)
        guard points.count >= 3, window > 1 else { return points }
        let half = window / 2
        let count = points.count
        var result: [SIMD2<Double>] = []
        result.reserveCapacity(count)
        for i in points.indices {
            var sum = SIMD2<Double>.zero
            var weight = 0.0
            for offset in -half...half {
                let index = i + offset
                if closed {
                    sum += points[(index + count) % count]
                    weight += 1
                } else if index >= 0 && index < count {
                    sum += points[index]
                    weight += 1
                }
            }
            result.append(weight > 0 ? sum / weight : points[i])
        }
        return result
    }

    /// Courbe MOYENNE d'une famille : toutes les courbes sont ré-échantillonnées
    /// à `sampleCount` points dans une base commune, puis moyennées point par
    /// point. Réduit le bruit de photogrammétrie en une courbe représentative.
    /// Renvoie nil si moins de 2 courbes exploitables.
    public static func averageCurve(
        _ sections: [HullSectionLike],
        sampleCount: Int = 64
    ) -> (points: [SIMD2<Double>], position: Double, isClosed: Bool)? {
        let usable = sections.filter { $0.points.count >= 2 }
        guard usable.count >= 2 else { return nil }
        let closed = usable.allSatisfy { $0.isClosed }
        var matrix: [[SIMD2<Double>]] = []
        for section in usable {
            var points = section.points
            if section.isClosed {
                points = rotateToDominantStart(points)
            }
            matrix.append(resample(points, count: sampleCount, closed: section.isClosed))
        }
        var average = Array(repeating: SIMD2<Double>.zero, count: sampleCount)
        for row in matrix {
            for column in 0..<sampleCount {
                average[column] += row[column]
            }
        }
        let count = Double(matrix.count)
        for column in 0..<sampleCount {
            average[column] /= count
        }
        let position = usable.map { $0.position }.reduce(0, +) / count
        return (average, position, closed)
    }

    /// Fait tourner une polyligne fermée pour commencer au point le plus éloigné du centroïde,
    /// afin d'aligner le paramétrage de plusieurs courbes entre elles.
    public static func rotateToDominantStart(_ points: [SIMD2<Double>]) -> [SIMD2<Double>] {
        guard points.count > 2 else { return points }
        var centroid = SIMD2<Double>.zero
        for point in points { centroid += point }
        centroid /= Double(points.count)

        var bestIndex = 0
        var bestDistance = -1.0
        for (index, point) in points.enumerated() {
            let distance = (point - centroid).norm
            if distance > bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }
        return Array(points[bestIndex...]) + Array(points[..<bestIndex])
    }
}

/// Protestation minimale pour calculer une courbe moyenne sans dépendre du
/// type concret de section (HullSection vit dans HullGeometry, ce module ne
/// l'importe pas pour rester indépendant).
public protocol HullSectionLike {
    var points: [SIMD2<Double>] { get }
    var position: Double { get }
    var isClosed: Bool { get }
}
