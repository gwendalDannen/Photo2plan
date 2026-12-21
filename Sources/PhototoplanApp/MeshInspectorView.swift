import SwiftUI
import AppKit
import simd
import HullGeometry
import BoatLibraryUI

/// État d'interaction de l'inspecteur 3D : outils, tracé en cours et résultats.
///
/// Il est porté par un objet (et non par la vue) pour que la `SCNView` puisse
/// recevoir directement les clics : sans cela, un calque SwiftUI posé sur la vue
/// 3D avalerait aussi le clic droit et empêcherait l'orbite en cours de sélection.
@MainActor
@Observable
final class MeshInspectorState {
    var tool: MeshTool = .navigate
    var preset: MeshSceneView.CameraPreset = .perspective
    var dragPoints: [CGPoint] = []
    var measureFirstPoint: SIMD3<Float>?
    var summary: String?
    /// Glissement du manipulateur en cours (nil = pas de gizmo actif).
    var gizmoDrag: GizmoDragState?

    var model: AppModel?
    var controller: MeshSceneController?

    /// Poignée du manipulateur survolée par la souris (surbrillance).
    var hoveredGizmoHandle: String?

    private let selectionStep: CGFloat = 7

    // MARK: Entrées souris (appelées par la vue SceneKit)

    func leftDragBegan(at point: CGPoint) {
        switch tool {
        case .selectRectangle:
            dragPoints = [point, point]
        case .selectLasso:
            dragPoints = [point]
        default:
            break
        }
    }

    func leftDragChanged(to point: CGPoint) {
        switch tool {
        case .selectRectangle:
            guard dragPoints.count == 2 else { return }
            dragPoints[1] = point
        case .selectLasso:
            if let last = dragPoints.last,
               hypot(point.x - last.x, point.y - last.y) < 4 {
                return
            }
            dragPoints.append(point)
        default:
            break
        }
    }

    func leftDragEnded(at point: CGPoint) {
        guard let model, let controller else { return }

        switch tool {
        case .navigate:
            break

        case .selectRectangle:
            let rect = rectangle(from: dragPoints.first ?? point, to: point)
            let indices = controller.triangleIndices(at: gridPoints(in: rect, accepting: rect.contains))
            model.selectElements(touchingTriangleIndices: indices)
            summary = indices.isEmpty ? "Zone vide" : nil
            dragPoints = []

        case .selectLasso:
            let polygon = dragPoints
            let indices = polygonBounds(polygon).map { bounds in
                controller.triangleIndices(at: gridPoints(in: bounds, accepting: { contains(polygon, point: $0) }))
            } ?? []
            model.selectElements(touchingTriangleIndices: indices)
            summary = indices.isEmpty ? "Zone vide" : nil
            dragPoints = []

        case .frame:
            guard let hit = controller.modelPoint(at: point) else {
                summary = "Cliquez sur la surface du maillage."
                return
            }
            if model.pendingOriginPoint == nil || model.hasPendingAxes {
                model.setOriginPoint(hit)
                summary = "1/3 — origine posée. Cliquez un point dans le sens de la longueur (axe X)."
            } else if model.pendingLengthPoint == nil {
                model.setLengthDirectionPoint(hit)
                summary = "2/3 — longueur définie. Cliquez un point vers le haut (axe Z)."
            } else {
                model.setHeightDirectionPoint(hit)
                summary = "3/3 — hauteur définie. Vérifiez les droites puis « Appliquer le repère »."
            }

        case .measure:
            guard let hit = controller.modelPoint(at: point) else {
                summary = "Cliquez sur la surface du maillage."
                return
            }
            if let first = measureFirstPoint {
                model.setMeasurement(from: first, to: hit)
                measureFirstPoint = nil
                summary = String(
                    format: "Mesure : %.4f unités — saisissez la longueur réelle.",
                    model.measuredModelDistance ?? 0
                )
            } else {
                model.clearMeasurement()
                measureFirstPoint = hit
                summary = "Premier point posé : cliquez le second."
            }
        }
    }

    // MARK: - Manipulateur (gizmo) du repère, façon Rhino

    /// État capturé au début d'un glissement du manipulateur. Tous les calculs
    /// se font dans le repère monde normalisé, à partir des positions de
    /// DÉPART (jamais incrémental) : le geste est exact et sans dérive.
    struct GizmoDragState {
        var handle: String
        var kind: GizmoMath.DragKind
        var gizmoOriginWorld: SIMD3<Float>
        var axisWorld: SIMD3<Float>
        var planeNormalWorld: SIMD3<Float>
        var startHitWorld: SIMD3<Float>
        var startPointsWorld: GizmoMath.FramePoints
    }

    /// Centre et diamètre du maillage, depuis le cache du contrôleur quand il
    /// est à jour (évite un parcours de tous les sommets à chaque rendu).
    func meshCenterDiameter() -> (center: SIMD3<Float>, diameter: Float)? {
        guard let model, let controller, let mesh = model.mesh else { return nil }
        if controller.cachedMeshVersion == model.meshVersion {
            return (controller.meshCenter, controller.meshDiameter)
        }
        guard let bounds = mesh.bounds() else { return nil }
        let size = bounds.max - bounds.min
        return ((bounds.min + bounds.max) / 2, max(size.x, max(size.y, size.z)))
    }

    /// Repère courant du manipulateur : origine et axes orthonormalisés, déduits
    /// des points en attente (ou du centre du maillage et de la base canonique).
    func currentGizmo() -> FrameGizmo? {
        guard let model, let centerDiameter = meshCenterDiameter() else { return nil }
        let origin = model.pendingOriginPoint ?? centerDiameter.center
        let xHint: SIMD3<Float>
        if let length = model.pendingLengthPoint, (length - origin).length > 1e-6 {
            xHint = length - origin
        } else {
            xHint = SIMD3<Float>(1, 0, 0)
        }
        let zHint: SIMD3<Float>
        if let height = model.pendingHeightPoint, (height - origin).length > 1e-6 {
            zHint = height - origin
        } else {
            zHint = SIMD3<Float>(0, 0, 1)
        }
        let frame = GizmoMath.orthonormalFrame(xHint: xHint, zHint: zHint)
        return FrameGizmo(
            origin: origin,
            xAxis: frame.x, yAxis: frame.y, zAxis: frame.z,
            diameter: centerDiameter.diameter
        )
    }

    /// Initialise les points du repère à partir du gizmo courant pour que le
    /// manipulateur ait prise, sans écraser ce qui est déjà posé.
    private func ensurePendingFrame(using gizmo: FrameGizmo) {
        guard let model else { return }
        let length = gizmo.diameter * 0.20
        if model.pendingOriginPoint == nil { model.pendingOriginPoint = gizmo.origin }
        if model.pendingLengthPoint == nil {
            model.pendingLengthPoint = gizmo.origin + gizmo.xAxis * length
        }
        if model.pendingHeightPoint == nil {
            model.pendingHeightPoint = gizmo.origin + gizmo.zAxis * length
        }
    }

    /// Début de glissement d'une poignée : boule centrale = translation libre
    /// dans le plan de l'écran, flèche = translation le long de l'axe, anneau =
    /// rotation autour de l'axe.
    func gizmoDragBegan(handle: String, at point: CGPoint) {
        gizmoDrag = nil
        guard let model, let controller, let gizmo = currentGizmo() else { return }
        ensurePendingFrame(using: gizmo)
        guard let origin = model.pendingOriginPoint,
              let length = model.pendingLengthPoint,
              let height = model.pendingHeightPoint,
              let originWorld = controller.worldPoint(fromModel: origin),
              let lengthWorld = controller.worldPoint(fromModel: length),
              let heightWorld = controller.worldPoint(fromModel: height),
              let ray = controller.worldRay(at: point)
        else { return }

        let kind: GizmoMath.DragKind
        var axisWorld = SIMD3<Float>(0, 0, 0)
        let planeNormalWorld: SIMD3<Float>
        switch handle {
        case "gizmo-origin":
            // Plan parallèle à l'écran passant par l'origine du gizmo.
            kind = .freePlane
            planeNormalWorld = ray.direction
        case "gizmo-x", "gizmo-y", "gizmo-z":
            kind = .axisTranslation
            let direction = handle == "gizmo-x" ? gizmo.xAxis
                : (handle == "gizmo-y" ? gizmo.yAxis : gizmo.zAxis)
            guard let world = controller.worldDirection(fromModel: direction),
                  let normal = GizmoMath.translationPlaneNormal(
                      axis: world, viewDirection: ray.direction
                  )
            else { return }
            axisWorld = world
            planeNormalWorld = normal
        case "gizmo-ring-x", "gizmo-ring-y", "gizmo-ring-z":
            kind = .axisRotation
            let direction = handle == "gizmo-ring-x" ? gizmo.xAxis
                : (handle == "gizmo-ring-y" ? gizmo.yAxis : gizmo.zAxis)
            guard let world = controller.worldDirection(fromModel: direction) else { return }
            axisWorld = world
            // Plan perpendiculaire à l'axe : le geste suit le cercle.
            planeNormalWorld = world
        default:
            return
        }

        guard let startHit = GizmoMath.rayPlaneIntersection(
            rayOrigin: ray.origin, rayDirection: ray.direction,
            planePoint: originWorld, planeNormal: planeNormalWorld
        ) else { return }
        gizmoDrag = GizmoDragState(
            handle: handle,
            kind: kind,
            gizmoOriginWorld: originWorld,
            axisWorld: axisWorld,
            planeNormalWorld: planeNormalWorld,
            startHitWorld: startHit,
            startPointsWorld: GizmoMath.FramePoints(
                origin: originWorld, length: lengthWorld, height: heightWorld
            )
        )
        summary = nil
    }

    /// Pendant le glissement : recalcule les trois points du repère à partir
    /// des positions de départ et de la position courante de la souris.
    func gizmoDragChanged(to point: CGPoint) {
        guard let drag = gizmoDrag, let model, let controller,
              let ray = controller.worldRay(at: point),
              let hit = GizmoMath.rayPlaneIntersection(
                  rayOrigin: ray.origin, rayDirection: ray.direction,
                  planePoint: drag.gizmoOriginWorld, planeNormal: drag.planeNormalWorld
              )
        else { return }
        let updated = GizmoMath.applyDrag(
            kind: drag.kind,
            startPoints: drag.startPointsWorld,
            gizmoOrigin: drag.gizmoOriginWorld,
            axis: drag.axisWorld,
            startHit: drag.startHitWorld,
            currentHit: hit
        )
        guard let origin = controller.modelPoint(fromWorld: updated.origin),
              let length = controller.modelPoint(fromWorld: updated.length),
              let height = controller.modelPoint(fromWorld: updated.height)
        else { return }
        model.pendingOriginPoint = origin
        model.pendingLengthPoint = length
        model.pendingHeightPoint = height
    }

    func gizmoDragEnded(at point: CGPoint) {
        guard gizmoDrag != nil else { return }
        gizmoDragChanged(to: point)
        let handle = gizmoDrag?.handle ?? ""
        gizmoDrag = nil
        switch handle {
        case "gizmo-origin":
            summary = "Origine déplacée — « Appliquer le repère » pour cuire la transformation."
        case "gizmo-x", "gizmo-y", "gizmo-z":
            summary = "Repère translaté le long de l'axe — « Appliquer le repère » pour cuire."
        default:
            summary = "Repère pivoté — « Appliquer le repère » pour cuire la transformation."
        }
    }

    // MARK: Géométrie de sélection

    private func rectangle(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    /// Échantillonne une zone rectangulaire, en ne gardant que les points qui
    /// satisfont `accepts` (dedans le rectangle, ou dedans le polygone du lasso).
    private func gridPoints(in bounds: CGRect, accepting accepts: (CGPoint) -> Bool) -> [CGPoint] {
        guard bounds.width > 2, bounds.height > 2 else { return [] }
        let step = max(selectionStep, bounds.width / 60, bounds.height / 60)
        var points: [CGPoint] = []
        var y = bounds.minY
        while y <= bounds.maxY {
            var x = bounds.minX
            while x <= bounds.maxX {
                let candidate = CGPoint(x: x, y: y)
                if accepts(candidate) { points.append(candidate) }
                x += step
            }
            y += step
        }
        return points
    }

    private func polygonBounds(_ polygon: [CGPoint]) -> CGRect? {
        guard polygon.count >= 3 else { return nil }
        let xs = polygon.map { $0.x }, ys = polygon.map { $0.y }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else {
            return nil
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Test point-dans-polygone par lancer de rayon.
    private func contains(_ polygon: [CGPoint], point: CGPoint) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let a = polygon[i]
            let b = polygon[j]
            if (a.y > point.y) != (b.y > point.y) {
                let denominator = b.y - a.y
                if denominator != 0 {
                    let xCross = a.x + (point.y - a.y) / denominator * (b.x - a.x)
                    if point.x < xCross { inside.toggle() }
                }
            }
            j = i
        }
        return inside
    }
}

/// Inspecteur 3D : texture, navigation Rhino, sélection d'éléments à supprimer,
/// repère par origine + droites, et mesure pour l'échelle.
struct MeshInspectorView: View {
    @Bindable var model: AppModel
    var height: CGFloat = 560
    /// Courbes navales à superposer au maillage (onglets Plans et Lissage).
    var overlays: [CurveOverlay] = []

    @State private var controller = MeshSceneController()
    @State private var state = MeshInspectorState()

    var body: some View {
        VStack(spacing: 8) {
            toolbar
            if state.tool == .frame {
                frameToolbox
            }
            ZStack(alignment: .bottom) {
                MeshSceneView(
                    mesh: model.mesh,
                    texture: model.meshTexture,
                    meshVersion: model.meshVersion,
                    controller: controller,
                    cameraPreset: state.preset,
                    selectedTriangleIndices: model.pendingSelectionTriangles,
                    interaction: state,
                    overlays: overlays,
                    markers: markerSpec
                )
                overlay
                if model.mesh == nil {
                    Text("Aucun maillage chargé.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background.opacity(0.6))
                }
                selectionBar
            }
            // Vue 3D CARRÉE et centrée : elle ne prend plus toute la largeur de
            // la page. aspectRatio(1, .fit) lui donne la plus grande taille
            // carrée qui rentre dans la hauteur disponible.
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.4))
            )
            statusLine
        }
        .frame(height: height)
        .onAppear {
            state.model = model
            state.controller = controller
        }
    }

    // MARK: - Barre d'outils

    private var toolbar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(MeshTool.allCases) { candidate in
                    toolButton(candidate)
                }
                Spacer(minLength: 0)
                Text("Nettoyage")
                    .captionSecondary()
                Picker("Nettoyage", selection: $model.selectionGranularity) {
                    ForEach(AppModel.SelectionGranularity.allCases) { granularity in
                        Text(granularity.title).tag(granularity)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)
                .help(AppModel.SelectionGranularity.triangles.help)
                .onChange(of: model.selectionGranularity) { model.clearPendingSelection() }
            }

            HStack(spacing: 4) {
                Text("Vue")
                    .captionSecondary()
                ForEach(MeshSceneView.CameraPreset.allCases, id: \.rawValue) { candidate in
                    Button(candidate.title) { state.preset = candidate }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Spacer(minLength: 0)
                Button("Réinitialiser le maillage") {
                    model.clearPendingSelection()
                    model.resetMesh()
                }
                .controlSize(.small)
                .disabled(model.importedMesh == nil || model.isProcessing)
            }
        }
    }

    /// Bouton d'outil : l'outil actif est plein, les autres sont discrets.
    @ViewBuilder
    private func toolButton(_ tool: MeshTool) -> some View {
        if state.tool == tool {
            Button { selectTool(tool) } label: {
                Label(tool.title, systemImage: tool.symbol).labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help(tool.help)
        } else {
            Button { selectTool(tool) } label: {
                Label(tool.title, systemImage: tool.symbol).labelStyle(.titleAndIcon)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(tool.help)
        }
    }

    /// Change d'outil et met à jour le curseur de la vue 3D.
    private func selectTool(_ tool: MeshTool) {
        state.tool = tool
        state.dragPoints = []
        state.summary = nil
        if tool == .measure { state.measureFirstPoint = nil }
        (controller.sceneView as? RhinoSceneView)?.refreshCursor()
    }

    // MARK: - Barre de sélection

    @ViewBuilder
    private var selectionBar: some View {
        if !model.pendingSelectionTriangles.isEmpty {
            HStack(spacing: 12) {
                Label(model.pendingSelectionLabel, systemImage: "square.dashed")
                .font(.callout)
                Button("Supprimer la sélection") { model.deletePendingSelection() }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                Button("Annuler") { model.clearPendingSelection() }
            }
            .padding(10)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(10)
        }
    }

    private var statusLine: some View {
        HStack(spacing: 8) {
            Text(state.summary ?? state.tool.help)
                .captionSecondary()
                .lineLimit(2)
            Spacer()

            if let measured = model.measuredModelDistance, state.tool == .measure {
                Text(String(format: "Mesure : %.3f unités", measured))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Color.green)
                Button("Effacer") { model.clearMeasurement() }
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
    }

    // MARK: - Marqueurs 3D

    /// Points et droites posés sur le maillage, dessinés dans la scène 3D :
    /// ils restent soudés à la surface quand la caméra bouge.
    private var markerSpec: MarkerSpec {
        var spec = MarkerSpec()
        let blue = NSColor.systemBlue
        let orange = NSColor.systemOrange
        let green = NSColor.systemGreen
        if let origin = model.pendingOriginPoint {
            spec.points.append((origin, blue))
            if let length = model.pendingLengthPoint {
                spec.points.append((length, orange))
                spec.lines.append((from: origin, to: length, color: orange))
                if let height = model.pendingHeightPoint {
                    spec.points.append((height, green))
                    spec.lines.append((from: origin, to: height, color: green))
                }
            }
        }
        if let first = state.measureFirstPoint {
            spec.points.append((first, blue))
        }
        if model.measuredPoints.count == 2 {
            let start = model.measuredPoints[0], end = model.measuredPoints[1]
            spec.points.append((start, green))
            spec.points.append((end, green))
            spec.lines.append((from: start, to: end, color: green))
        }

        // Manipulateur du repère façon Rhino : boule jaune (origine), flèches
        // X rouge / Y vert / Z bleu (translation le long de l'axe) et anneaux
        // colorés (rotation autour de l'axe). Toujours visible avec l'outil
        // Repère, même avant de poser le moindre point ; la poignée survolée
        // s'illumine.
        if state.tool == .frame, let gizmo = state.currentGizmo() {
            let axisLength = gizmo.diameter * 0.20
            let ringRadius = gizmo.diameter * 0.13
            spec.hoveredHandle = state.hoveredGizmoHandle
            spec.handles.append((gizmo.origin, NSColor.systemYellow, "gizmo-origin"))
            let axes: [(direction: SIMD3<Float>, color: NSColor, name: String)] = [
                (gizmo.xAxis, .systemRed, "x"),
                (gizmo.yAxis, .systemGreen, "y"),
                (gizmo.zAxis, .systemBlue, "z")
            ]
            for (direction, color, name) in axes {
                spec.axes.append(GizmoAxis(
                    origin: gizmo.origin, direction: direction, length: axisLength,
                    color: color, name: "gizmo-\(name)"
                ))
                spec.rings.append(GizmoRing(
                    center: gizmo.origin, axis: direction, radius: ringRadius,
                    color: color, name: "gizmo-ring-\(name)"
                ))
            }
        }
        return spec
    }

    // MARK: - Boîte à outils Repère

    /// Panneau dédié au repère : gestes du manipulateur, coordonnées des
    /// points, application ou reprise.
    private var frameToolbox: some View {
        let origin = model.pendingOriginPoint
        let length = model.pendingLengthPoint
        let height = model.pendingHeightPoint
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Label("Repère du bateau", systemImage: "axis.3d")
                    .font(.headline)
                Spacer()
                Button("Recommencer") { model.clearPendingAxes() }
                    .controlSize(.small)
                    .disabled(origin == nil)
                Button("Appliquer le repère") { model.applyPendingAxes() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!model.hasPendingAxes)
            }
            Text("Boule jaune : déplacer dans le plan de l'écran · Flèches X rouge / Y vert / Z bleu : "
                 + "translater le long de l'axe · Anneaux colorés : pivoter autour de l'axe. "
                 + "Les clics sur la coque posent aussi les points (origine, puis longueur, puis hauteur).")
                .captionSecondary()
            HStack(spacing: 14) {
                framePointLabel("Origine", origin, color: .blue)
                framePointLabel("Axe X", length, color: .orange)
                framePointLabel("Axe Z", height, color: .green)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// Coordonnées d'un point posé, ou invite à cliquer.
    private func framePointLabel(_ title: String, _ point: SIMD3<Float>?, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).font(.caption).foregroundStyle(.secondary)
            if let point {
                Text(String(format: "%.3f ; %.3f ; %.3f", point.x, point.y, point.z))
                    .font(.caption.monospacedDigit())
            } else {
                Text("à placer").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - Calque de dessin (non interactif)

    /// Seul le tracé en cours (rectangle, lasso) reste en 2D : il est mis à
    /// jour à chaque mouvement de souris. Les points posés sont des marqueurs
    /// 3D dans la scène (voir markerSpec).
    private var overlay: some View {
        Canvas { context, _ in
            drawSelection(in: context)
        }
        .allowsHitTesting(false)
    }

    private func drawSelection(in context: GraphicsContext) {
        guard !state.dragPoints.isEmpty else { return }
        switch state.tool {
        case .selectRectangle:
            guard state.dragPoints.count == 2 else { return }
            let start = state.dragPoints[0]
            let end = state.dragPoints[1]
            let rect = CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            )
            context.fill(Path(rect), with: .color(.accentColor.opacity(0.15)))
            context.stroke(Path(rect), with: .color(.accentColor), lineWidth: 1.5)
        case .selectLasso:
            guard state.dragPoints.count >= 2 else { return }
            var path = Path()
            path.addLines(state.dragPoints)
            path.closeSubpath()
            context.fill(path, with: .color(.accentColor.opacity(0.15)))
            context.stroke(path, with: .color(.accentColor), lineWidth: 1.5)
        default:
            break
        }
    }

}
