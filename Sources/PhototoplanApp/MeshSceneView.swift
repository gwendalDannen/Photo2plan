import SwiftUI
import AppKit
import SceneKit
import simd
import HullGeometry

/// Outil actif dans l'inspecteur 3D.
enum MeshTool: String, CaseIterable, Identifiable {
    case navigate, selectRectangle, selectLasso, frame, measure

    var id: String { rawValue }

    /// Titre, icône et aide rassemblés : un seul switch au lieu de trois.
    private var info: (title: String, symbol: String, help: String) {
        switch self {
        case .navigate:
            return ("Naviguer", "hand.draw",
                    "Clic droit + glisser = orbite · Maj + clic droit = déplacer · molette = zoom · double-clic = recadrer.")
        case .selectRectangle:
            return ("Rectangle", "rectangle.dashed",
                    "Encadrer une zone pour y sélectionner des éléments (rien n'est supprimé tout de suite).")
        case .selectLasso:
            return ("Lasso", "lasso", "Dessiner un contour fermé autour des éléments à sélectionner.")
        case .frame:
            return ("Repère", "axis.3d",
                    "Manipulateur façon Rhino : boule jaune = déplacer dans le plan de l'écran, "
                        + "flèches X rouge / Y vert / Z bleu = translater le long d'un axe, "
                        + "anneaux colorés = pivoter autour d'un axe. Les clics sur la coque "
                        + "posent aussi les points, puis « Appliquer le repère ».")
        case .measure:
            return ("Mesurer", "ruler", "Deux clics pour mesurer, puis saisir la longueur réelle.")
        }
    }

    var title: String { info.title }
    var symbol: String { info.symbol }
    var help: String { info.help }
}

/// Passerelle entre la vue SwiftUI et la `SCNView` : seul le coordinateur tient
/// la vue AppKit nécessaire au picking.
@Observable
final class MeshSceneController {
    weak var sceneView: SCNView?
    weak var geometryNode: SCNNode?
    /// Maillage courant, pour l'accrochage des points cliqués aux sommets.
    var currentMesh: TriangleMesh?
    /// Centre et diamètre du maillage, calculés une seule fois par version de
    /// maillage, puis réutilisés par toutes les surcouches.
    var meshCenter = SIMD3<Float>(0, 0, 0)
    var meshDiameter: Float = 1
    /// Version de maillage à laquelle correspond le cache center/diameter
    /// (écrite par MeshSceneView.build, lue par les vues).
    var cachedMeshVersion = -1

    /// Rayon d'accrochage en pixels : en deçà, le point clicé « colle » au
    /// sommet le plus proche du triangle touché.
    static let snapRadiusPixels: CGFloat = 14

    /// Les coordonnées échangées avec SwiftUI sont en repère « écran » (origine
    /// en haut à gauche, comme `Canvas`) ; AppKit et SceneKit utilisent l'origine
    /// en bas à gauche. Cette conversion fait la passerelle.
    private func viewPoint(fromCanvas point: CGPoint) -> CGPoint {
        let height = sceneView?.bounds.height ?? 0
        return CGPoint(x: point.x, y: height - point.y)
    }

    /// Position écran (origine en haut à gauche) d'un point du modèle, pour
    /// dessiner les repères.
    func screenPoint(for modelPoint: SIMD3<Float>) -> CGPoint? {
        guard let sceneView, let geometryNode else { return nil }
        let world = geometryNode.convertPosition(
            SCNVector3(modelPoint.x, modelPoint.y, modelPoint.z),
            to: nil
        )
        let projected = sceneView.projectPoint(world)
        return CGPoint(x: CGFloat(projected.x), y: sceneView.bounds.height - CGFloat(projected.y))
    }

    func hitResults(at point: CGPoint) -> [SCNHitTestResult] {
        guard let sceneView else { return [] }
        // `.closest` : le nœud maillage étant unique, tous les croisements du
        // rayon sur ce nœud sont retournés (toutes les couches traversées).
        // Le masque de catégorie exclut les surcouches (surbrillance, courbes,
        // marqueurs, gizmo) qui masqueraient la surface réelle.
        return sceneView.hitTest(
            viewPoint(fromCanvas: point),
            options: [
                .searchMode: SCNHitTestSearchMode.closest.rawValue,
                .backFaceCulling: false,
                .ignoreHiddenNodes: true,
                .categoryBitMask: MeshSceneView.meshCategory
            ]
        )
    }

    /// Point du maillage sous le curseur, dans le repère du modèle.
    /// Accrochage aux sommets : si un sommet du triangle touché passe à moins
    /// de `snapRadiusPixels` du curseur, c'est lui qui est retourné — le point
    /// posé colle ainsi visiblement au maillage.
    func modelPoint(at point: CGPoint) -> SIMD3<Float>? {
        guard let result = hitResults(at: point).first else { return nil }
        let local = result.localCoordinates
        let hit = SIMD3(Float(local.x), Float(local.y), Float(local.z))

        guard let mesh = currentMesh,
              result.faceIndex >= 0,
              result.faceIndex < mesh.triangles.count
        else { return hit }
        let triangle = mesh.triangles[result.faceIndex]
        var bestVertex: SIMD3<Float>?
        var bestDistance: CGFloat = Self.snapRadiusPixels
        for index in [triangle.x, triangle.y, triangle.z] {
            guard Int(index) < mesh.positions.count else { continue }
            let vertex = mesh.positions[Int(index)]
            guard let screen = screenPoint(for: vertex) else { continue }
            let distance = hypot(screen.x - point.x, screen.y - point.y)
            if distance < bestDistance {
                bestDistance = distance
                bestVertex = vertex
            }
        }
        return bestVertex ?? hit
    }

    /// Remplace une surcouche (porte-nœuds nommé) sans jamais reconstruire la
    /// géométrie du maillage. Le porte-nœuds porte la transformation de
    /// normalisation ; `build` remplit le contenu et dit s'il faut le garder.
    private func replaceHolder(
        named name: String, category: Int, build: (SCNNode) -> Bool
    ) {
        guard let sceneView, let geometryNode, let root = sceneView.scene?.rootNode else { return }
        root.childNode(withName: name, recursively: false)?.removeFromParentNode()
        let holder = SCNNode()
        holder.name = name
        holder.categoryBitMask = category
        holder.simdOrientation = geometryNode.simdOrientation
        holder.simdScale = geometryNode.simdScale
        holder.simdPosition = geometryNode.simdPosition
        if build(holder) { root.addChildNode(holder) }
    }

    /// Repose les marqueurs 3D (points et droites).
    func updateMarkers(_ markers: MarkerSpec) {
        replaceHolder(named: "markers", category: MeshSceneView.markerCategory) { holder in
            guard !markers.isEmpty else { return false }
            MeshSceneView.addMarkers(markers, to: holder, diameter: meshDiameter)
            return true
        }
    }

    /// Surbrillance rouge des triangles sélectionnés.
    func updateHighlight(_ indices: Set<Int>) {
        replaceHolder(named: "highlight", category: MeshSceneView.highlightCategory) { holder in
            guard let mesh = currentMesh, !indices.isEmpty,
                  let node = MeshSceneView.makeHighlight(
                      mesh: mesh, indices: indices, center: meshCenter, diameter: meshDiameter
                  )
            else { return false }
            node.categoryBitMask = MeshSceneView.highlightCategory
            holder.addChildNode(node)
            return true
        }
    }

    /// Courbes navales superposées au maillage.
    func updateOverlays(_ overlays: [CurveOverlay]) {
        replaceHolder(named: "overlays", category: MeshSceneView.overlayCategory) { holder in
            guard !overlays.isEmpty else { return false }
            for overlay in overlays {
                MeshSceneView.addCurves(overlay, to: holder)
            }
            return true
        }
    }

    /// Indices de triangles touchés par un ensemble de points écran.
    func triangleIndices(at points: [CGPoint]) -> Set<Int> {
        var indices = Set<Int>()
        for point in points {
            for result in hitResults(at: point) where result.faceIndex >= 0 {
                indices.insert(result.faceIndex)
            }
        }
        return indices
    }

    /// Poignée du manipulateur (gizmo) sous le curseur : nom du nœud touché.
    func gizmoHandle(at point: CGPoint) -> String? {
        guard let sceneView else { return nil }
        let results = sceneView.hitTest(
            viewPoint(fromCanvas: point),
            options: [
                .searchMode: SCNHitTestSearchMode.closest.rawValue,
                .backFaceCulling: false,
                .ignoreHiddenNodes: true,
                .categoryBitMask: MeshSceneView.gizmoCategory
            ]
        )
        return results.first?.node.name
    }

    // MARK: - Conversions pour le manipulateur

    /// Les gestes du gizmo se calculent dans le repère MONDE normalisé (celui
    /// de la caméra), puis sont reconvertis dans le repère du maillage pour
    /// être stockés dans le modèle. Ces helpers font la passerelle.

    /// Rayon monde (origine + direction normalisée) passant par un point écran
    /// (coordonnées « canvas », origine en haut à gauche).
    func worldRay(at point: CGPoint) -> (origin: SIMD3<Float>, direction: SIMD3<Float>)? {
        guard let sceneView else { return nil }
        let inView = viewPoint(fromCanvas: point)
        let near = sceneView.unprojectPoint(SCNVector3(inView.x, inView.y, 0))
        let far = sceneView.unprojectPoint(SCNVector3(inView.x, inView.y, 1))
        // Composants de SCNVector3 en CGFloat : conversion explicite.
        let origin = SIMD3<Float>(Float(near.x), Float(near.y), Float(near.z))
        let direction = SIMD3<Float>(
            Float(far.x - near.x), Float(far.y - near.y), Float(far.z - near.z)
        )
        guard direction.length > 1e-9 else { return nil }
        return (origin, direction.normalized)
    }

    /// Point du repère maillage converti dans le repère monde.
    func worldPoint(fromModel point: SIMD3<Float>) -> SIMD3<Float>? {
        guard let geometryNode else { return nil }
        let world = geometryNode.convertPosition(
            SCNVector3(point.x, point.y, point.z), to: nil
        )
        return SIMD3<Float>(Float(world.x), Float(world.y), Float(world.z))
    }

    /// Point du repère monde reconverti dans le repère maillage.
    func modelPoint(fromWorld point: SIMD3<Float>) -> SIMD3<Float>? {
        guard let geometryNode else { return nil }
        let local = geometryNode.convertPosition(
            SCNVector3(point.x, point.y, point.z), from: nil
        )
        return SIMD3<Float>(Float(local.x), Float(local.y), Float(local.z))
    }

    /// Direction du repère maillage convertie dans le repère monde (via deux
    /// points, car la transformation inclut rotation et échelle uniforme).
    func worldDirection(fromModel direction: SIMD3<Float>) -> SIMD3<Float>? {
        guard let geometryNode else { return nil }
        let origin = geometryNode.convertPosition(SCNVector3(0, 0, 0), to: nil)
        let tip = geometryNode.convertPosition(
            SCNVector3(direction.x, direction.y, direction.z), to: nil
        )
        let delta = SIMD3<Float>(
            Float(tip.x - origin.x), Float(tip.y - origin.y), Float(tip.z - origin.z)
        )
        guard delta.length > 1e-9 else { return nil }
        return delta.normalized
    }
}

/// `SCNView` pilotée à la souris :
/// - outil « Naviguer » : glisser = orbite, Maj + glisser = déplacer,
///   clic droit = déplacer, molette / pincement = zoom ;
/// - outil actif (rectangle, lasso, repère, mesure) : glisser = outil,
///   clic droit = orbite, Maj + clic droit = déplacer.
/// La vue reçoit les événements directement : un calque SwiftUI les avalerait.
final class RhinoSceneView: SCNView {
    private var target = SIMD3<Float>(0, 0, 0)
    private var distance: Float = 2.6
    private var azimuth: Float = 0.85
    private var elevation: Float = 0.42
    private var camera: SCNNode?

    /// Bornes de navigation. Le maillage est normalisé (plus grande dimension
    /// = 2 unités monde) : en dessous de 0,5 la caméra entrait dans la coque
    /// et l'on voyait des fragments de surface coupés.
    private static let minDistance = GizmoMath.minCameraDistance
    private static let maxDistance = GizmoMath.maxCameraDistance
    /// Élévation maximale : on reste à distance du pôle pour que la base
    /// caméra reste bien conditionnée.
    private static let maxElevation = GizmoMath.defaultMaxElevation

    /// Outils de sélection / repère. La vue 3D reçoit directement les clics :
    /// un calque SwiftUI intercepterait aussi le clic droit et casserait l'orbite.
    weak var interaction: MeshInspectorState?
    private var leftDragActive = false
    private var orbiting = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        installCameraIfNeeded()
    }

    private func installCameraIfNeeded() {
        guard camera == nil else { return }
        let node = SCNNode()
        node.camera = SCNCamera()
        node.camera?.fieldOfView = 40
        node.camera?.zNear = 0.01
        node.camera?.zFar = 500
        scene?.rootNode.addChildNode(node)
        pointOfView = node
        camera = node
        updateCamera()
    }

    /// Rattache la caméra à une nouvelle scène (la scène est reconstruite à
    /// chaque modification du maillage).
    func reattachCamera() {
        guard let camera else {
            installCameraIfNeeded()
            return
        }
        if camera.parent == nil {
            scene?.rootNode.addChildNode(camera)
        }
        pointOfView = camera
        updateCamera()
    }

    func apply(preset: MeshSceneView.CameraPreset) {
        // azimut, élévation, distance pour chaque vue
        let values: [MeshSceneView.CameraPreset: (Float, Float, Float)] = [
            .perspective: (0.85, 0.42, 2.6),
            .profile: (0, 0, 2.2),
            .top: (0, .pi / 2 - 0.01, 2.4),
            .front: (.pi / 2, 0, 2.2)
        ]
        guard let (azimuth, elevation, distance) = values[preset] else { return }
        self.azimuth = azimuth
        self.elevation = elevation
        self.distance = distance
        target = .zero
        updateCamera()
    }

    /// Base caméra courante, calculée par GizmoMath.orbitalBasis (continue,
    /// testée unitairement). Partagée par `updateCamera` et `pan`.
    private var cameraBasis: (direction: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>) {
        GizmoMath.orbitalBasis(azimuth: azimuth, elevation: elevation, maxElevation: Self.maxElevation)
    }

    private func updateCamera() {
        guard let camera else { return }
        let basis = cameraBasis
        camera.simdPosition = target + basis.direction * distance
        // La caméra regarde le long de son -Z local : colonnes = image de +X
        // (droite), +Y (haut), +Z (arrière = direction cible -> caméra).
        // Construction continue : plus de saut de roll près du pôle.
        camera.simdOrientation = simd_quatf(simd_float3x3(basis.right, basis.up, basis.direction))
    }

    // MARK: - Souris

    /// Coordonnées « écran » (origine en haut à gauche), comme la vue SwiftUI.
    private func canvasPoint(_ event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        return CGPoint(x: local.x, y: bounds.height - local.y)
    }

    /// Vrai quand le clic gauche appartient à l'outil (sinon il orbite).
    private var toolTakesLeftDrag: Bool {
        guard let interaction else { return false }
        return interaction.tool != .navigate
    }

    override func mouseDown(with event: NSEvent) {
        // Double-clic : recadre la vue sur le maillage (Zoom Extents).
        if event.clickCount == 2 && !toolTakesLeftDrag {
            zoomExtents()
            return
        }
        if toolTakesLeftDrag, let interaction {
            // Manipulateur du repère : priorité aux poignées du gizmo.
            if interaction.tool == .frame,
               let handle = interaction.controller?.gizmoHandle(at: canvasPoint(event)) {
                interaction.gizmoDragBegan(handle: handle, at: canvasPoint(event))
                // Si le geste n'a pas pu démarrer (géométrie dégénérée), on
                // ignore le clic plutôt que de poser un point par accident.
                leftDragActive = interaction.gizmoDrag != nil
                return
            }
            leftDragActive = true
            interaction.leftDragBegan(at: canvasPoint(event))
        } else {
            leftDragActive = false
            orbiting = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if leftDragActive, let interaction {
            if interaction.gizmoDrag != nil {
                interaction.gizmoDragChanged(to: canvasPoint(event))
            } else {
                interaction.leftDragChanged(to: canvasPoint(event))
            }
        } else if orbiting {
            if event.modifierFlags.contains(.shift) {
                pan(deltaX: Float(event.deltaX), deltaY: Float(event.deltaY))
            } else {
                orbit(deltaX: Float(event.deltaX), deltaY: Float(event.deltaY))
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        if leftDragActive, let interaction {
            leftDragActive = false
            if interaction.gizmoDrag != nil {
                interaction.gizmoDragEnded(at: canvasPoint(event))
            } else {
                interaction.leftDragEnded(at: canvasPoint(event))
            }
        }
        orbiting = false
    }

    override func rightMouseDragged(with event: NSEvent) {
        // Navigation façon Rhino : le clic droit orbite TOUJOURS (même avec un
        // outil actif) ; Maj + clic droit déplace ; la molette zoome.
        if event.modifierFlags.contains(.shift) {
            pan(deltaX: Float(event.deltaX), deltaY: Float(event.deltaY))
        } else {
            orbit(deltaX: Float(event.deltaX), deltaY: Float(event.deltaY))
        }
    }

    /// Double-clic : recentre la cible et ajuste la distance (Zoom Extents).
    /// Le maillage est normalisé (plus grande dimension = 2), 2,6 cadre large.
    func zoomExtents() {
        target = .zero
        distance = 2.6
        updateCamera()
    }

    /// Curseur explicite : main pour la navigation, croix pour les outils,
    /// main pointée au survol d'une poignée du manipulateur.
    override func resetCursorRects() {
        super.resetCursorRects()
        let cursor: NSCursor
        if toolTakesLeftDrag {
            cursor = interaction?.hoveredGizmoHandle != nil ? .pointingHand : .crosshair
        } else {
            cursor = orbiting ? .closedHand : .openHand
        }
        addCursorRect(bounds, cursor: cursor)
    }

    /// Appelé quand l'outil change, pour rafraîchir le curseur.
    func refreshCursor() {
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Survol des poignées du manipulateur

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    /// Surbrillance de la poignée survolée (façon Rhino) : la vue SwiftUI se
    /// redessine via l'état observable, le curseur suit.
    override func mouseMoved(with event: NSEvent) {
        guard let interaction else { return }
        let handle: String?
        if interaction.tool == .frame {
            handle = interaction.controller?.gizmoHandle(at: canvasPoint(event))
        } else {
            handle = nil
        }
        guard handle != interaction.hoveredGizmoHandle else { return }
        interaction.hoveredGizmoHandle = handle
        window?.invalidateCursorRects(for: self)
    }

    override func otherMouseDragged(with event: NSEvent) {
        pan(deltaX: Float(event.deltaX), deltaY: Float(event.deltaY))
    }

    override func scrollWheel(with event: NSEvent) {
        // Trackpad (deltas précis en pixels) et souris à molette (deltas en
        // lignes) n'ont pas la même échelle : GizmoMath.zoomFactor gère les
        // deux et borne le facteur par événement.
        zoom(factor: GizmoMath.zoomFactor(
            scrollingDeltaY: Float(event.scrollingDeltaY),
            precise: event.hasPreciseScrollingDeltas
        ))
    }

    override func magnify(with event: NSEvent) {
        zoom(factor: GizmoMath.zoomFactor(magnification: Float(event.magnification)))
    }

    /// Orbite proportionnelle à la taille de la vue : balayer la largeur de la
    /// fenêtre fait un demi-tour, comme dans Rhino, quelle que soit la fenêtre.
    /// Horizontal « trackball » : la scène pivote dans le sens du geste
    /// (glisser à droite fait tourner l'objet vers la droite, comme dans
    /// Rhino). Vertical : glisser vers le haut fait monter la caméra, on voit
    /// le dessus — convention des modeleurs 3D.
    private func orbit(deltaX: Float, deltaY: Float) {
        let width = max(Float(bounds.width), 1)
        let height = max(Float(bounds.height), 1)
        // Deltas bornés par événement : un événement aberrant ne doit pas
        // faire faire un demi-tour instantané à la caméra.
        let dx = min(max(deltaX, -150), 150)
        let dy = min(max(deltaY, -150), 150)
        azimuth -= dx * (Float.pi / width)
        elevation = min(max(elevation + dy * (Float.pi / height), -Self.maxElevation), Self.maxElevation)
        updateCamera()
    }

    /// Déplacement : la scène SUIT le curseur au pixel près. Le déplacement
    /// monde d'un pixel est déduit de la distance à la cible et du champ de
    /// vision, pas d'une constante arbitraire.
    private func pan(deltaX: Float, deltaY: Float) {
        let basis = cameraBasis
        let fieldOfView = Float(camera?.camera?.fieldOfView ?? 40) * Float.pi / 180
        let visibleHeight = 2 * distance * tan(fieldOfView / 2)
        let worldPerPixel = visibleHeight / max(Float(bounds.height), 1)
        // La cible recule dans le sens opposé au geste pour que la scène
        // suive le curseur.
        target -= (basis.right * deltaX + basis.up * deltaY) * worldPerPixel
        updateCamera()
    }

    /// Zoom par facteur BORNÉ par événement : progressif, jamais de saut
    /// brutal, et distance bornée pour rester hors du maillage.
    private func zoom(factor: Float) {
        distance = GizmoMath.zoomedDistance(distance, factor: factor)
        updateCamera()
    }
}

/// Courbes navales superposées au maillage dans la vue 3D.
struct CurveOverlay {
    let sections: [HullSection]
    let color: NSColor

    /// Hash complet (positions ET points) : une courbe lissée ou éditée doit
    /// rafraîchir la surcouche 3D même si le nombre de sections ne change pas.
    var hash: Int {
        var h = sections.count &+ color.hashValue
        for section in sections {
            h = h &* 31 &+ Int(section.position * 1000) &+ section.points.count
            for point in section.points {
                h = h &* 31 &+ Int(point.x * 1000) &+ Int(point.y * 1000)
            }
        }
        return h
    }
}

/// Marqueurs 3D (points et droites) posés sur le maillage : origine, axes,
/// mesures. Dessinés comme nœuds de la scène — pas dans un calque 2D — pour
/// rester soudés au maillage quand la caméra bouge.
/// Axe du manipulateur (gizmo façon Rhino) : tige cylindrique + cône colorés,
/// nommés pour le picking ("gizmo-x", "gizmo-y", "gizmo-z").
struct GizmoAxis {
    var origin: SIMD3<Float>
    var direction: SIMD3<Float>
    var length: Float
    var color: NSColor
    var name: String
}

/// Anneau de rotation du manipulateur : tore coloré autour d'un axe, nommé
/// pour le picking ("gizmo-ring-x", etc.). Glisser l'anneau fait tourner le
/// repère autour de cet axe, comme dans Rhino.
struct GizmoRing {
    var center: SIMD3<Float>
    var axis: SIMD3<Float>
    var radius: Float
    var color: NSColor
    var name: String
}

/// Repère courant du manipulateur : origine et axes orthonormalisés, déduits
/// des points en attente du modèle (ou de valeurs par défaut).
struct FrameGizmo {
    var origin: SIMD3<Float>
    var xAxis: SIMD3<Float>
    var yAxis: SIMD3<Float>
    var zAxis: SIMD3<Float>
    var diameter: Float
}

struct MarkerSpec {
    var points: [(point: SIMD3<Float>, color: NSColor)] = []
    var lines: [(from: SIMD3<Float>, to: SIMD3<Float>, color: NSColor)] = []
    var axes: [GizmoAxis] = []
    var rings: [GizmoRing] = []
    /// Poignées sphériques nommées (origine du gizmo), pickables.
    var handles: [(point: SIMD3<Float>, color: NSColor, name: String)] = []
    /// Poignée survolée par la souris : dessinée en surbrillance.
    var hoveredHandle: String?

    var isEmpty: Bool {
        points.isEmpty && lines.isEmpty && axes.isEmpty && rings.isEmpty && handles.isEmpty
    }

    var hash: Int {
        var h = points.count &+ lines.count &+ axes.count &+ rings.count &+ handles.count
        h = h &* 31 &+ (hoveredHandle?.hashValue ?? 0)
        for (point, color) in points {
            h = h &* 31 &+ Int(point.x * 1000) &+ Int(point.y * 1000) &+ Int(point.z * 1000)
            h = h &* 31 &+ color.hashValue
        }
        for (from, to, color) in lines {
            h = h &* 31 &+ Int(from.x * 1000) &+ Int(from.y * 1000) &+ Int(from.z * 1000)
            h = h &* 31 &+ Int(to.x * 1000) &+ Int(to.y * 1000) &+ Int(to.z * 1000)
            h = h &* 31 &+ color.hashValue
        }
        for axis in axes {
            h = h &* 31 &+ Int(axis.origin.x * 1000) &+ Int(axis.origin.y * 1000) &+ Int(axis.origin.z * 1000)
            h = h &* 31 &+ Int(axis.direction.x * 1000) &+ Int(axis.direction.y * 1000) &+ Int(axis.direction.z * 1000)
            h = h &* 31 &+ Int(axis.length * 1000) &+ axis.name.hashValue &+ axis.color.hashValue
        }
        for ring in rings {
            h = h &* 31 &+ Int(ring.center.x * 1000) &+ Int(ring.center.y * 1000) &+ Int(ring.center.z * 1000)
            h = h &* 31 &+ Int(ring.axis.x * 1000) &+ Int(ring.axis.y * 1000) &+ Int(ring.axis.z * 1000)
            h = h &* 31 &+ Int(ring.radius * 1000) &+ ring.name.hashValue &+ ring.color.hashValue
        }
        for handle in handles {
            h = h &* 31 &+ Int(handle.point.x * 1000) &+ Int(handle.point.y * 1000) &+ Int(handle.point.z * 1000)
            h = h &* 31 &+ handle.name.hashValue &+ handle.color.hashValue
        }
        return h
    }
}

/// Vue SceneKit du maillage : texture, navigation, picking et courbes en surimpression.
struct MeshSceneView: NSViewRepresentable {
    let mesh: TriangleMesh?
    let texture: Data?
    let meshVersion: Int
    let controller: MeshSceneController
    var cameraPreset: CameraPreset
    var selectedTriangleIndices: Set<Int> = []
    var interaction: MeshInspectorState?
    var overlays: [CurveOverlay] = []
    var markers: MarkerSpec = MarkerSpec()

    /// Catégories de nœuds : le picking ne vise que la surface du maillage.
    /// Chaque nœud reçoit un masque explicite — la valeur par défaut (1)
    /// collisionnerait avec meshCategory et fausserait le picking.
    static let meshCategory = 1
    static let highlightCategory = 2
    static let overlayCategory = 4
    static let markerCategory = 8
    static let gizmoCategory = 16

    enum CameraPreset: String, CaseIterable {
        case perspective, profile, top, front

        var title: String {
            switch self {
            case .perspective: return "3D"
            case .profile: return "Profil"
            case .top: return "Dessus"
            case .front: return "Avant"
            }
        }
    }

    final class Coordinator {
        var builtVersion = -1
        var builtPreset: CameraPreset?
        var builtSelectionHash = -1
        var builtOverlayHash = -1
        var builtMarkerHash = -1
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let view = RhinoSceneView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.autoenablesDefaultLighting = false
        view.allowsCameraControl = false
        view.interaction = interaction
        controller.sceneView = view
        build(in: view, coordinator: context.coordinator, force: true)
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        (view as? RhinoSceneView)?.interaction = interaction
        controller.sceneView = view
        build(in: view, coordinator: context.coordinator, force: false)
    }

    private func build(in view: SCNView, coordinator: Coordinator, force: Bool) {
        let selectionHash = selectedTriangleIndices.hashValue
        let overlayHash = overlays.reduce(0) { $0 &+ $1.hash }
        let markerHash = markers.hash
        controller.currentMesh = mesh
        // La scène (géométrie du maillage + texture) n'est reconstruite que
        // quand le maillage change : sélection, courbes et marqueurs sont des
        // surcouches mises à jour indépendamment, sans re-téléverser le maillage.
        if force || coordinator.builtVersion != meshVersion || view.scene == nil {
            if let bounds = mesh?.bounds() {
                controller.meshCenter = (bounds.min + bounds.max) / 2
                let size = bounds.max - bounds.min
                controller.meshDiameter = max(size.x, max(size.y, size.z))
            }
            controller.cachedMeshVersion = meshVersion
            coordinator.builtVersion = meshVersion
            view.scene = Self.makeScene(
                mesh: mesh, texture: texture,
                center: controller.meshCenter, diameter: controller.meshDiameter
            )
            controller.geometryNode = view.scene?.rootNode.childNodes.first {
                $0.geometry != nil && $0.categoryBitMask == Self.meshCategory
            }
            // Scène neuve : toutes les surcouches doivent être reposées.
            coordinator.builtSelectionHash = -1
            coordinator.builtOverlayHash = -1
            coordinator.builtMarkerHash = -1
            // Le repère a été ré-appliqué (le maillage a été recalé dans un
            // nouveau repère) : on oublie le preset déjà appliqué pour que la
            // vue Profil/Dessus/Avant soit RECALCULÉE dans ce nouveau repère,
            // au lieu de garder l'ancienne orientation.
            coordinator.builtPreset = nil
        }
        if coordinator.builtSelectionHash != selectionHash {
            coordinator.builtSelectionHash = selectionHash
            controller.updateHighlight(selectedTriangleIndices)
        }
        if coordinator.builtOverlayHash != overlayHash {
            coordinator.builtOverlayHash = overlayHash
            controller.updateOverlays(overlays)
        }
        if coordinator.builtMarkerHash != markerHash {
            coordinator.builtMarkerHash = markerHash
            controller.updateMarkers(markers)
        }
        if let rhino = view as? RhinoSceneView {
            rhino.reattachCamera()
            if coordinator.builtPreset != cameraPreset || force {
                coordinator.builtPreset = cameraPreset
                rhino.apply(preset: cameraPreset)
            }
        }
    }

    static func makeScene(
        mesh: TriangleMesh?,
        texture: Data?,
        center: SIMD3<Float>,
        diameter: Float
    ) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = NSColor.textBackgroundColor

        let lights: [(SCNLight.LightType, CGFloat, SCNVector3)] = [
            (.ambient, 450, SCNVector3(0, 0, 0)),
            (.omni, 1100, SCNVector3(3, 4, 5)),
            (.omni, 400, SCNVector3(-4, -2, -3))
        ]
        for (type, intensity, position) in lights {
            let node = SCNNode()
            node.light = SCNLight()
            node.light?.type = type
            node.light?.intensity = intensity
            node.position = position
            scene.rootNode.addChildNode(node)
        }

        guard let mesh, !mesh.triangles.isEmpty, !mesh.positions.isEmpty, diameter > 0
        else { return scene }
        let maxDimension = diameter

        let vertexSource = SCNGeometrySource(vertices: mesh.positions.map {
            SCNVector3($0.x, $0.y, $0.z)
        })
        var sources = [vertexSource]
        if let uvs = mesh.sceneKitUVs, uvs.count == mesh.positions.count {
            sources.append(
                SCNGeometrySource(textureCoordinates: uvs.map {
                    CGPoint(x: CGFloat($0.x), y: CGFloat($0.y))
                })
            )
        }

        let indices: [UInt32] = mesh.triangles.flatMap { [$0.x, $0.y, $0.z] }
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: sources, elements: [element])

        let material = SCNMaterial()
        material.lightingModel = .blinn
        material.isDoubleSided = true
        if let texture, let image = NSImage(data: texture), sources.count > 1 {
            material.diffuse.contents = image
        } else {
            material.diffuse.contents = NSColor.systemBlue
        }
        geometry.materials = [material]

        let rotation = simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
        let factor = Float(2.0 / maxDimension)
        let node = SCNNode(geometry: geometry)
        node.categoryBitMask = Self.meshCategory
        node.simdOrientation = rotation
        node.simdScale = SIMD3(repeating: factor)
        node.simdPosition = rotation.act(-center) * factor
        scene.rootNode.addChildNode(node)
        return scene
    }

    /// Point 3D d'une courbe navale (les sections sont stockées en 2D).
    static func point3D(_ section: HullSection, _ point: SIMD2<Double>) -> SIMD3<Float> {
        switch section.kind {
        case .station: return SIMD3(Float(section.position), Float(point.x), Float(point.y))
        case .waterline: return SIMD3(Float(point.x), Float(point.y), Float(section.position))
        case .buttock: return SIMD3(Float(point.x), Float(section.position), Float(point.y))
        case .diagonal:
            // Inverse de la projection : x = u, y + z = d·√2, y - z = v·√2.
            let d = Float(section.position)
            let v = Float(point.y)
            let invSqrt2 = Float(1.0 / sqrt(2.0))
            return SIMD3(Float(point.x), (d + v) * invSqrt2, (d - v) * invSqrt2)
        }
    }

    /// Ajoute les courbes d'un overlay comme lignes SceneKit dans le repère du
    /// porte-nœuds (qui porte la transformation du maillage).
    static func addCurves(_ overlay: CurveOverlay, to holder: SCNNode) {
        for section in overlay.sections where section.points.count >= 2 {
            var points = section.points
            if section.isClosed, let first = section.points.first { points.append(first) }
            let vertices = points.map { point3D(section, $0) }.map { SCNVector3($0.x, $0.y, $0.z) }
            var indices: [Int32] = []
            for index in 0..<(vertices.count - 1) {
                indices.append(contentsOf: [Int32(index), Int32(index + 1)])
            }
            holder.addChildNode(makeLineNode(
                vertices: vertices, indices: indices, color: overlay.color,
                category: overlayCategory, renderingOrder: 10
            ))
        }
    }

    /// Nœud « lignes » mutualisé par les courbes navales et les droites de repère.
    static func makeLineNode(
        vertices: [SCNVector3], indices: [Int32], color: NSColor,
        category: Int, renderingOrder: Int
    ) -> SCNNode {
        let source = SCNGeometrySource(vertices: vertices)
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geometry = SCNGeometry(sources: [source], elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = color
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.categoryBitMask = category
        node.renderingOrder = renderingOrder
        return node
    }

    /// Couleur éclaircie pour la surbrillance d'une poignée survolée.
    private static func highlighted(_ color: NSColor) -> NSColor {
        color.blended(withFraction: 0.55, of: .white) ?? color
    }

    /// Marqueurs 3D (points et droites) dans le même repère que le maillage :
    /// ils restent soudés à la surface quel que soit le mouvement de caméra.
    static func addMarkers(_ markers: MarkerSpec, to holder: SCNNode, diameter: Float) {
        let radius = CGFloat(max(diameter * 0.007, 0.0001))
        for (point, color) in markers.points {
            let sphere = SCNSphere(radius: radius)
            sphere.firstMaterial?.lightingModel = .constant
            sphere.firstMaterial?.diffuse.contents = color
            let node = SCNNode(geometry: sphere)
            node.categoryBitMask = markerCategory
            node.renderingOrder = 20
            node.simdPosition = point
            holder.addChildNode(node)
        }

        // Poignées sphériques nommées (pickables par le gizmo).
        for handle in markers.handles {
            let hovered = handle.name == markers.hoveredHandle
            let sphere = SCNSphere(radius: radius * (hovered ? 2.3 : 1.7))
            sphere.firstMaterial?.lightingModel = .constant
            sphere.firstMaterial?.diffuse.contents =
                hovered ? highlighted(handle.color) : handle.color
            let node = SCNNode(geometry: sphere)
            node.name = handle.name
            node.categoryBitMask = gizmoCategory
            node.renderingOrder = 30
            node.simdPosition = handle.point
            holder.addChildNode(node)
        }

        // Axes du manipulateur : tige cylindrique (cliquable, contrairement à
        // une simple ligne) + cône orienté, nommés pour le picking.
        for axis in markers.axes {
            guard axis.direction.length > 1e-6 else { continue }
            let dir = axis.direction.normalized
            let hovered = axis.name == markers.hoveredHandle
            let color = hovered ? highlighted(axis.color) : axis.color
            let coneHeight = axis.length * 0.28
            let shaftLength = max(axis.length - coneHeight, 0)

            let shaft = SCNCylinder(
                radius: radius * (hovered ? 0.85 : 0.5), height: CGFloat(shaftLength)
            )
            shaft.firstMaterial?.lightingModel = .constant
            shaft.firstMaterial?.diffuse.contents = color
            let shaftNode = SCNNode(geometry: shaft)
            shaftNode.name = axis.name
            shaftNode.categoryBitMask = gizmoCategory
            shaftNode.renderingOrder = 30
            shaftNode.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: dir)
            shaftNode.simdPosition = axis.origin + dir * (shaftLength / 2)
            holder.addChildNode(shaftNode)

            let cone = SCNCone(
                topRadius: 0, bottomRadius: radius * (hovered ? 3.0 : 2.4), height: CGFloat(coneHeight)
            )
            cone.firstMaterial?.lightingModel = .constant
            cone.firstMaterial?.diffuse.contents = color
            let coneNode = SCNNode(geometry: cone)
            coneNode.name = axis.name
            coneNode.categoryBitMask = gizmoCategory
            coneNode.renderingOrder = 30
            coneNode.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: dir)
            let tip = axis.origin + dir * axis.length
            coneNode.simdPosition = tip - dir * (coneHeight / 2)
            holder.addChildNode(coneNode)
        }

        // Anneaux de rotation : tores colorés autour de chaque axe. Glisser un
        // anneau fait tourner le repère autour de l'axe correspondant.
        for ring in markers.rings {
            guard ring.axis.length > 1e-6, ring.radius > 0 else { continue }
            let hovered = ring.name == markers.hoveredHandle
            let torus = SCNTorus(
                ringRadius: CGFloat(ring.radius),
                pipeRadius: radius * (hovered ? 0.34 : 0.18)
            )
            torus.firstMaterial?.lightingModel = .constant
            torus.firstMaterial?.diffuse.contents =
                hovered ? highlighted(ring.color) : ring.color
            let node = SCNNode(geometry: torus)
            node.name = ring.name
            node.categoryBitMask = gizmoCategory
            node.renderingOrder = 30
            // Le tore est dans le plan XZ (axe Y) : on l'oriente sur l'axe visé.
            node.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: ring.axis.normalized)
            node.simdPosition = ring.center
            holder.addChildNode(node)
        }

        // Une géométrie de droites par couleur.
        var byColor: [NSColor: [SCNVector3]] = [:]
        for (from, to, color) in markers.lines {
            byColor[color, default: []].append(contentsOf: [
                SCNVector3(from.x, from.y, from.z), SCNVector3(to.x, to.y, to.z)
            ])
        }
        for (color, vertices) in byColor {
            var indices: [Int32] = []
            for base in stride(from: 0, to: vertices.count, by: 2) {
                indices.append(contentsOf: [Int32(base), Int32(base + 1)])
            }
            holder.addChildNode(makeLineNode(
                vertices: vertices, indices: indices, color: color,
                category: markerCategory, renderingOrder: 20
            ))
        }
    }

    /// Surcouche rouge des triangles sélectionnés : elle est décalée vers
    /// l'extérieur pour éviter le z-fighting avec la surface d'origine.
    static func makeHighlight(
        mesh: TriangleMesh,
        indices: Set<Int>,
        center: SIMD3<Float>,
        diameter: Float
    ) -> SCNNode? {
        let triangles = indices.compactMap { index -> SIMD3<UInt32>? in
            index >= 0 && index < mesh.triangles.count ? mesh.triangles[index] : nil
        }
        guard !triangles.isEmpty else { return nil }

        var usedVertices = Set<UInt32>()
        for triangle in triangles {
            usedVertices.formUnion([triangle.x, triangle.y, triangle.z])
        }
        guard !usedVertices.isEmpty else { return nil }

        let push = max(diameter, 0.0001) * 0.002

        var remap: [UInt32: UInt32] = [:]
        var positions: [SCNVector3] = []
        for oldIndex in usedVertices.sorted() where Int(oldIndex) < mesh.positions.count {
            let point = mesh.positions[Int(oldIndex)]
            let outward = point - center
            // Garde-fou : un sommet exactement au centre donnerait des NaN.
            let direction = outward.length > 1e-6 ? outward.normalized : SIMD3<Float>(0, 1, 0)
            let moved = point + direction * push
            remap[oldIndex] = UInt32(positions.count)
            positions.append(SCNVector3(moved.x, moved.y, moved.z))
        }

        var localIndices: [UInt32] = []
        for triangle in triangles {
            guard let a = remap[triangle.x], let b = remap[triangle.y], let c = remap[triangle.z] else { continue }
            localIndices.append(contentsOf: [a, b, c])
        }
        guard !localIndices.isEmpty else { return nil }

        let source = SCNGeometrySource(vertices: positions)
        let element = SCNGeometryElement(indices: localIndices, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: [source], elements: [element])

        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = NSColor.systemRed
        material.isDoubleSided = true
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }
}
