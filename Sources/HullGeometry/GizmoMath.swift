import Foundation
import simd

/// Calculs purs du manipulateur 3D (gizmo façon Rhino) : repère
/// orthonormalisé, intersections rayon/plan, translations et rotations.
///
/// Isolés de SceneKit et de SwiftUI pour être testables unitairement. Toutes
/// les positions échangées avec ces fonctions sont exprimées dans le repère
/// monde normalisé de la vue 3D ; la conversion vers le repère du maillage
/// reste à la charge de l'appelant.
public enum GizmoMath {
    /// Bornes de navigation partagées par la vue 3D. Le maillage y est
    /// normalisé (plus grande dimension = 2 unités monde).
    public static let minCameraDistance: Float = 0.5
    public static let maxCameraDistance: Float = 40
    public static let defaultMaxElevation = Float.pi / 2 - 0.02

    /// Base d'une caméra orbitale : direction (cible -> caméra), droite et
    /// haut de l'écran, calculés de façon CONTINUE en azimut et élévation.
    ///
    /// Une construction par `look(at:up:)` avec un « up » fixe bascule
    /// brutalement près du pôle (up presque colinéaire à la visée) et le roll
    /// saute — la vue part en vrille. Ici right = normale(visée × mondeHaut)
    /// et up = right × visée varient continûment tant que l'élévation reste
    /// sous `maxElevation`. La caméra regarde le long de son -Z local :
    /// les colonnes de sa rotation sont (right, up, direction).
    public static func orbitalBasis(
        azimuth: Float, elevation: Float, maxElevation: Float = defaultMaxElevation
    ) -> (direction: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>) {
        let clamped = min(max(elevation, -maxElevation), maxElevation)
        let direction = SIMD3<Float>(
            cos(clamped) * sin(azimuth),
            sin(clamped),
            cos(clamped) * cos(azimuth)
        )
        let forward = -direction // visée, de la caméra vers la cible
        let rightRaw = simd_cross(forward, SIMD3<Float>(0, 1, 0))
        let right = rightRaw.length > 1e-4 ? rightRaw.normalized : SIMD3<Float>(1, 0, 0)
        let up = simd_cross(right, forward)
        return (direction, right, up)
    }

    /// Facteur de zoom pour un événement de molette ou de trackpad, BORNÉ par
    /// événement pour rester progressif. `precise` indique des deltas en
    /// pixels (trackpad, parfois > 100 par événement sur un geste rapide) par
    /// opposition aux deltas en lignes (souris à molette) : sans distinction,
    /// un geste trackpad divisait la distance par 7 en un seul événement et
    /// la caméra entrait dans le maillage.
    public static func zoomFactor(scrollingDeltaY: Float, precise: Bool) -> Float {
        let coefficient: Float = precise ? 0.003 : 0.06
        return min(max(exp(-scrollingDeltaY * coefficient), 0.8), 1.25)
    }

    /// Facteur de zoom pour un pincement, borné par événement.
    public static func zoomFactor(magnification: Float) -> Float {
        let clamped = min(max(magnification, -0.2), 0.2)
        return min(max(1 - clamped, 0.8), 1.25)
    }

    /// Distance de caméra après application d'un facteur de zoom. Le facteur
    /// EST borné ici (défense en profondeur, y compris pour les appels
    /// directs) et la distance bornée pour rester hors du maillage normalisé.
    public static func zoomedDistance(_ distance: Float, factor: Float) -> Float {
        let clampedFactor = min(max(factor, 0.8), 1.25)
        return min(max(distance * clampedFactor, minCameraDistance), maxCameraDistance)
    }

    /// Type de poignée du manipulateur.
    public enum DragKind: Sendable, Equatable {
        /// Boule centrale : translation libre dans le plan parallèle à l'écran.
        case freePlane
        /// Flèche colorée : translation le long de l'axe.
        case axisTranslation
        /// Anneau coloré : rotation autour de l'axe.
        case axisRotation
    }

    /// Points du repère bateau manipulé (origine + deux points de direction),
    /// en coordonnées monde.
    public struct FramePoints: Sendable, Equatable {
        public var origin: SIMD3<Float>
        public var length: SIMD3<Float>
        public var height: SIMD3<Float>

        public init(origin: SIMD3<Float>, length: SIMD3<Float>, height: SIMD3<Float>) {
            self.origin = origin
            self.length = length
            self.height = height
        }
    }

    private static func normalized(_ vector: SIMD3<Float>, fallback: SIMD3<Float>) -> SIMD3<Float> {
        vector.length > 1e-6 ? vector.normalized : fallback
    }

    /// Orthonormalise un repère à partir de deux directions indicatives
    /// (X = longueur, Z = hauteur) par Gram-Schmidt. Y = Z × X. Repli sur une
    /// base canonique quand les indications sont dégénérées (nulles ou
    /// parallèles), pour que le manipulateur reste toujours utilisable.
    public static func orthonormalFrame(
        xHint: SIMD3<Float>, zHint: SIMD3<Float>
    ) -> (x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>) {
        let x = normalized(xHint, fallback: SIMD3<Float>(1, 0, 0))
        // Direction Z de référence : celle fournie, ou la hauteur canonique
        // quand elle est absente, pour retomber sur la base canonique.
        let zReference = zHint.length > 1e-6 ? zHint : SIMD3<Float>(0, 0, 1)
        var z = zReference - x * simd_dot(zReference, x)
        if z.length < 1e-6 {
            // zReference parallèle à X : perpendiculaire stable, la moins
            // alignée possible avec X.
            let candidate = abs(x.z) < 0.9 ? SIMD3<Float>(0, 0, 1) : SIMD3<Float>(0, 1, 0)
            z = candidate - x * simd_dot(candidate, x)
        }
        z = normalized(z, fallback: SIMD3<Float>(0, 0, 1))
        let y = simd_cross(z, x)
        return (x, normalized(y, fallback: SIMD3<Float>(0, 1, 0)), z)
    }

    /// Intersection d'un rayon avec un plan. Renvoie nil si le rayon est
    /// parallèle au plan ou si l'intersection est derrière l'origine.
    public static func rayPlaneIntersection(
        rayOrigin: SIMD3<Float>, rayDirection: SIMD3<Float>,
        planePoint: SIMD3<Float>, planeNormal: SIMD3<Float>
    ) -> SIMD3<Float>? {
        let denominator = simd_dot(rayDirection, planeNormal)
        guard abs(denominator) > 1e-6 else { return nil }
        let distance = simd_dot(planePoint - rayOrigin, planeNormal) / denominator
        guard distance > 0 else { return nil }
        return rayOrigin + rayDirection * distance
    }

    /// Normale du plan de glissement d'une translation le long de `axis` :
    /// le plan contient l'axe et fait face à la caméra. Renvoie nil quand
    /// l'axe est pointé vers la caméra (glissement alors indéterminé).
    public static func translationPlaneNormal(
        axis: SIMD3<Float>, viewDirection: SIMD3<Float>
    ) -> SIMD3<Float>? {
        let axis = normalized(axis, fallback: SIMD3<Float>(1, 0, 0))
        let perpendicular = viewDirection - axis * simd_dot(viewDirection, axis)
        guard perpendicular.length > 1e-4 else { return nil }
        return perpendicular.normalized
    }

    /// Angle signé (radians) pour aller de `from` vers `to` autour de `axis`,
    /// les deux vecteurs étant projetés dans le plan perpendiculaire à l'axe.
    public static func signedAngle(
        from: SIMD3<Float>, to: SIMD3<Float>, axis: SIMD3<Float>
    ) -> Float {
        let axis = normalized(axis, fallback: SIMD3<Float>(0, 1, 0))
        let projectedFrom = from - axis * simd_dot(from, axis)
        let projectedTo = to - axis * simd_dot(to, axis)
        guard projectedFrom.length > 1e-6, projectedTo.length > 1e-6 else { return 0 }
        let a = projectedFrom.normalized, b = projectedTo.normalized
        return atan2(simd_dot(simd_cross(a, b), axis), simd_dot(a, b))
    }

    /// Nouveaux points du repère après un glissement du manipulateur.
    ///
    /// Tout est calculé par rapport aux positions de DÉPART (jamais de façon
    /// incrémentale) : le geste reste exact et sans dérive, même si la souris
    /// sort puis rentre dans la vue.
    /// - Parameters:
    ///   - kind: type de poignée saisie.
    ///   - startPoints: points du repère au début du glissement (monde).
    ///   - gizmoOrigin: origine du manipulateur au début du glissement (monde).
    ///   - axis: axe de la poignée saisie (monde), ignoré pour `.freePlane`.
    ///   - startHit: intersection du rayon avec le plan de glissement au début.
    ///   - currentHit: même intersection pour la position courante de la souris.
    public static func applyDrag(
        kind: DragKind,
        startPoints: FramePoints,
        gizmoOrigin: SIMD3<Float>,
        axis: SIMD3<Float>,
        startHit: SIMD3<Float>,
        currentHit: SIMD3<Float>
    ) -> FramePoints {
        switch kind {
        case .freePlane:
            let delta = currentHit - startHit
            return FramePoints(
                origin: startPoints.origin + delta,
                length: startPoints.length + delta,
                height: startPoints.height + delta
            )
        case .axisTranslation:
            let axis = normalized(axis, fallback: SIMD3<Float>(1, 0, 0))
            let startT = simd_dot(startHit - gizmoOrigin, axis)
            let currentT = simd_dot(currentHit - gizmoOrigin, axis)
            let delta = axis * (currentT - startT)
            return FramePoints(
                origin: startPoints.origin + delta,
                length: startPoints.length + delta,
                height: startPoints.height + delta
            )
        case .axisRotation:
            let axis = normalized(axis, fallback: SIMD3<Float>(0, 1, 0))
            let angle = signedAngle(
                from: startHit - gizmoOrigin, to: currentHit - gizmoOrigin, axis: axis
            )
            let rotation = simd_quatf(angle: angle, axis: axis)
            return FramePoints(
                origin: startPoints.origin,
                length: gizmoOrigin + rotation.act(startPoints.length - gizmoOrigin),
                height: gizmoOrigin + rotation.act(startPoints.height - gizmoOrigin)
            )
        }
    }
}
