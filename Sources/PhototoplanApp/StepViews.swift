import SwiftUI
import AppKit
import RealityKit
import UniformTypeIdentifiers
import HullGeometry
import Capture
import Photogrammetry
import BoatLibrary
import BoatLibraryUI

struct CaptureStepView: View {
    @Bindable var model: AppModel
    @State private var showVideoPicker = false
    @State private var showPhotoPicker = false
    @State private var showImageFilesPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StepHeader(step: .capture, model: model)
            Text(
                """
                Pour un bon résultat : bateau immobile, lumière diffuse (jour couvert), \
                évitez les reflets sur la coque. Faites le tour du bateau en 3 ceintures \
                de photos (hautes, moyennes, basses), ou filmez une vidéo lente et régulière.
                """
            )
            .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button("Importer une vidéo…") { showVideoPicker = true }
                        .disabled(model.isProcessing)
                    Button("Importer un dossier de photos…") { showPhotoPicker = true }
                        .disabled(model.isProcessing)
                    Button("Importer des images…") { showImageFilesPicker = true }
                        .disabled(model.isProcessing)
                    if let folder = model.inputFolderURL {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([folder])
                        } label: {
                            Label(folder.lastPathComponent, systemImage: "folder")
                        }
                        .buttonStyle(.plain)
                        .help("Ouvrir dans le Finder")
                    }
                }

            if let video = model.pendingVideoURL {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Vidéo : \(video.lastPathComponent)", systemImage: "film")
                    Toggle("Cadence automatique", isOn: $model.automaticFrameRate)
                    if model.automaticFrameRate {
                        Text("Extraction automatique des images les plus nettes et variées.")
                            .captionSecondary()
                    } else {
                        HStack {
                            Text("Images par seconde :")
                            Slider(value: $model.framesPerSecond, in: 0.1...10, step: 0.1)
                            Text("\(String(format: "%.1f", model.framesPerSecond)) im/s")
                                .monospacedDigit()
                                .frame(width: 70, alignment: .trailing)
                        }
                        Text("Une image toutes les \(String(format: "%g", 1 / model.framesPerSecond)) s le long de la vidéo.")
                            .captionSecondary()
                    }
                    Stepper(
                        "Maximum : \(model.maxFrameCount) images",
                        value: $model.maxFrameCount,
                        in: 20...600,
                        step: 20
                    )
                    Button("Extraire les images clés") {
                        extractKeyframes(from: video)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.isProcessing)
                }
                }
            }
            .cardBackground()

            if model.isProcessing {
                ProgressView("Extraction des images clés…")
            }
            if let count = model.extractedCount {
                HStack {
                    Label("\(count) images prêtes pour la photogrammétrie", systemImage: "checkmark.circle")
                        .foregroundStyle(.green)
                    if let folder = model.inputFolderURL {
                        Button("Ouvrir dans le Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([folder])
                        }
                        .buttonStyle(.link)
                    }
                }
            }

            Spacer()
            StatusFooterView(model: model)
        }
        .padding(24)
        .tint(.blue)
        .fileImporter(isPresented: $showVideoPicker, allowedContentTypes: [.movie]) { result in
            if case .success(let url) = result {
                model.pendingVideoURL = url
            }
        }
        .fileImporter(isPresented: $showPhotoPicker, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                importPhotoFolder(url)
            }
        }
        .fileImporter(
            isPresented: $showImageFilesPicker,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                importImageFiles(urls)
            }
        }
    }

    private func importPhotoFolder(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let imageExtensions = ["jpg", "jpeg", "png", "heic", "heif", "tiff"]
        let count = (try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: nil
        ))?.filter { imageExtensions.contains($0.pathExtension.lowercased()) }.count ?? 0
        model.pendingVideoURL = nil
        model.inputFolderURL = url
        model.extractedCount = count
        model.statusMessage = "Dossier de photos sélectionné : \(count) images"
    }

    private func importImageFiles(_ urls: [URL]) {
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhototoplanFrames", isDirectory: true)
        do {
            try? FileManager.default.removeItem(at: outputDirectory)
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            var copied = 0
            for (index, source) in urls.enumerated() {
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                let ext = source.pathExtension.isEmpty ? "png" : source.pathExtension.lowercased()
                let destination = outputDirectory
                    .appendingPathComponent(String(format: "photo_%04d.%@", index, ext))
                try FileManager.default.copyItem(at: source, to: destination)
                copied += 1
            }
            model.pendingVideoURL = nil
            model.inputFolderURL = outputDirectory
            model.extractedCount = copied
            model.statusMessage = "\(copied) images importées"
        } catch {
            model.statusMessage = "Erreur : \(error.localizedDescription)"
        }
    }

    private func extractKeyframes(from url: URL) {
        model.isProcessing = true
        let options = KeyframeExtractor.Options(
            targetFrameCount: model.maxFrameCount,
            framesPerSecond: model.automaticFrameRate ? nil : model.framesPerSecond
        )
        Task { @MainActor in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let outputDirectory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("PhototoplanFrames", isDirectory: true)
                try? FileManager.default.removeItem(at: outputDirectory)
                let urls = try await KeyframeExtractor.extract(
                    from: url,
                    outputDirectory: outputDirectory,
                    options: options
                )
                model.inputFolderURL = outputDirectory
                model.extractedCount = urls.count
                model.statusMessage = "\(urls.count) images clés extraites"
            } catch {
                model.statusMessage = "Erreur : \(error.localizedDescription)"
            }
            model.isProcessing = false
        }
    }
}

struct PhotogrammetryStepView: View {
    @Bindable var model: AppModel
    @State private var showFolderPicker = false
    @State private var runTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StepHeader(step: .photogrammetry, model: model)
            Text(
                "RealityKit Object Capture reconstruit un modèle 3D texturé à partir des images. "
                    + "Cette étape prend plusieurs minutes et consomme beaucoup de mémoire."
            )
            .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button("Choisir un dossier d'images…") { showFolderPicker = true }
                        .disabled(model.isProcessing)
                    if let folder = model.inputFolderURL {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([folder])
                        } label: {
                            Label(folder.lastPathComponent, systemImage: "folder")
                        }
                        .buttonStyle(.plain)
                        .help("Ouvrir dans le Finder")
                    }
                }

                HStack {
                    Picker("Qualité", selection: $model.captureQuality) {
                    ForEach(AppModel.CaptureQuality.allCases) { quality in
                        Text(quality.title).tag(quality)
                    }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 360)
                    if model.captureQuality == .full
                        && ProcessInfo.processInfo.physicalMemory < 14 * 1024 * 1024 * 1024 {
                        Label("Qualité Complète : 16 Go de RAM recommandés, risque d'échec sur cette machine", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    Button("Lancer la photogrammétrie") { start() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(model.inputFolderURL == nil || model.isProcessing)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        Text("Images utilisées")
                        Slider(value: $model.photogrammetryImageLimit, in: 40...400, step: 10)
                            .frame(maxWidth: 240)
                        Text("\(Int(model.photogrammetryImageLimit))")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Text(imageLimitCaption)
                        .captionSecondary()
                }
            }
            .cardBackground()

            if model.isProcessing {
                ProgressView(value: model.photogrammetryProgress)
                Text("Reconstruction en cours…").foregroundStyle(.secondary)
            }

            if model.mesh != nil {
                MeshInspectorView(model: model, height: 560)
            }

            StatusFooterView(model: model)
        }
        .padding(24)
        .tint(.purple)
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                model.inputFolderURL = url
                model.refreshInputImageCount()
            }
        }
        .onAppear { model.refreshInputImageCount() }
        .onDisappear { runTask?.cancel() }
    }

    private var imageLimitCaption: String {
        let available = model.inputImageCount
        guard available > 0 else {
            return "Choisissez un dossier d'images pour connaître le nombre disponible. "
                + "Object Capture échoue par manque de mémoire bien avant d'utiliser "
                + "plusieurs centaines d'images."
        }
        let used = min(available, Int(model.photogrammetryImageLimit))
        let selection = used == available
            ? "Les \(available) images du dossier seront utilisées."
            : "\(used) images sur \(available) seront utilisées, réparties uniformément dans le dossier."
        let ramGo = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        let advice = ramGo < 12
            ? " Avec \(Int(ramGo)) Go de RAM, restez autour de 120–150 images, ou passez en Brouillon / Réduite."
            : ""
        return selection + advice
    }

    private func start() {
        guard let input = model.inputFolderURL else { return }
        model.isProcessing = true
        model.photogrammetryProgress = 0
        runTask = Task { @MainActor in
            let scoped = input.startAccessingSecurityScopedResource()
            defer { if scoped { input.stopAccessingSecurityScopedResource() } }
            let service = ObjectCaptureService()
            let outputDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent("PhototoplanOutput", isDirectory: true)
            let configuration = ObjectCaptureConfiguration(
                quality: model.captureQuality.objectCaptureQuality,
                maximumImageCount: Int(model.photogrammetryImageLimit)
            )
            let stream = await service.run(
                input: input,
                outputDirectory: outputDirectory,
                configuration: configuration
            )
            for await event in stream {
                switch event.kind {
                case .progress(let fraction):
                    model.photogrammetryProgress = fraction
                case .completedModel(let url):
                    model.modelURL = url
                    model.loadMesh(from: url)
                case .failed(let message):
                    model.statusMessage = "Échec : \(message)"
                case .finished:
                    break
                }
            }
            model.isProcessing = false
        }
    }
}

struct MeshStepView: View {
    @Bindable var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                StepHeader(step: .mesh, model: model)

                if let mesh = model.mesh {
                    Text(
                        "Triangles : \(mesh.triangleCount) · Sommets : \(mesh.vertexCount) · "
                            + "Longueur : \(String(format: "%.2f", model.displayedLength)) \(model.lengthUnitLabel)"
                    )
                    .font(.callout)
                    .monospacedDigit()

                    MeshInspectorView(model: model, height: 640)

                    calibrationCard
                    repairCard
                } else if let modelURL = model.modelURL {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Le maillage n'a pas pu être chargé depuis le modèle reconstruit.")
                            .foregroundStyle(.secondary)
                        Button("Réessayer le chargement du maillage") {
                            model.loadMesh(from: modelURL)
                        }
                    }
                    .cardBackground()
                } else {
                    Text("Lancez d'abord la photogrammétrie (étape 2).")
                        .foregroundStyle(.secondary)
                        .cardBackground()
                }

                StatusFooterView(model: model)
            }
            .padding(24)
        }
        .tint(.orange)
    }

    private var calibrationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Échelle réelle").font(.headline)
            Text(
                "Object Capture ne connaît pas les dimensions du bateau. Deux façons de calibrer : "
                    + "la longueur totale, ou une mesure de deux points choisie dans la vue 3D "
                    + "avec l'outil Mesurer."
            )
            .captionSecondary()

            if let measured = model.measuredModelDistance {
                HStack(spacing: 12) {
                    Label(
                        String(format: "Mesure : %.4f unités", measured),
                        systemImage: "ruler"
                    )
                    Text("Longueur réelle de cette mesure")
                    TextField("mètres", value: $model.measuredRealLength, format: .number)
                        .frame(width: 100)
                        .textFieldStyle(.roundedBorder)
                    Text("m").foregroundStyle(.secondary)
                    Button("Effacer la mesure") { model.clearMeasurement() }
                        .buttonStyle(.link)
                }
            } else {
                HStack(spacing: 12) {
                    Text("Longueur du bateau")
                    TextField("mètres", value: $model.boatLengthMeters, format: .number)
                        .frame(width: 100)
                        .textFieldStyle(.roundedBorder)
                    Text("m").foregroundStyle(.secondary)
                    if model.scale.isCalibrated {
                        Button("Retirer la calibration") { model.boatLengthMeters = 0 }
                            .buttonStyle(.link)
                    }
                }
            }

            Text(calibrationSummary)
                .font(.caption)
                .foregroundStyle(model.scale.isCalibrated ? Color.green : Color.secondary)
        }
        .cardBackground()
    }

    private var calibrationSummary: String {
        guard model.mesh != nil else { return "Chargez d'abord un maillage." }
        let reference = model.calibrationReferenceLength
        let referenceLabel = model.measuredModelDistance == nil ? "longueur totale" : "mesure"
        if model.scale.isCalibrated {
            return String(
                format: "Référence (%@) : %.3f unités → 1 unité = %.5f m.",
                referenceLabel,
                reference,
                model.scale.metersPerUnit
            )
        }
        return String(
            format: "Référence (%@) : %.3f unités. Sans calibration, les exports restent dans cette unité.",
            referenceLabel,
            reference
        )
    }

    /// Diagnostics et réparations de la surface. Les opérations ne changent que
    /// la géométrie : la texture suit les sommets (UV conservées).
    private var repairCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Réparations").font(.headline)
                if let diagnostics = model.meshDiagnostics {
                    Label(
                        diagnostics.isWatertight ? "Surface fermée" : "Surface ouverte",
                        systemImage: diagnostics.isWatertight ? "checkmark.seal" : "exclamationmark.triangle"
                    )
                    .font(.caption)
                    .foregroundStyle(diagnostics.isWatertight ? Color.green : Color.orange)
                }
                Spacer()
            }
            Text(
                "Répare la surface sans toucher à la texture : soude les sommets "
                    + "superposés, retire les triangles dégénérés, remet les faces dans le "
                    + "bon sens et bouche les trous plus petits que la limite."
            )
            .captionSecondary()

            if let diagnostics = model.meshDiagnostics {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)],
                    alignment: .leading,
                    spacing: 4
                ) {
                    diagnosticItem("Triangles", "\(diagnostics.triangleCount)")
                    diagnosticItem("Sommets", "\(diagnostics.vertexCount)")
                    diagnosticItem("Morceaux", "\(diagnostics.componentCount)")
                    diagnosticItem("Bords libres", "\(diagnostics.boundaryEdges)")
                    diagnosticItem("Arêtes non-manifold", "\(diagnostics.nonManifoldEdges)")
                    diagnosticItem("Triangles dégénérés", "\(diagnostics.degenerateTriangles)")
                    diagnosticItem("Sommets inutilisés", "\(diagnostics.unusedVertices)")
                    diagnosticItem("Sommets doublés", "\(diagnostics.duplicateVertices)")
                    diagnosticItem("Faces incohérentes", "\(diagnostics.inconsistentEdges)")
                }
            }

            HStack(spacing: 16) {
                Stepper(
                    "Soudure : \(model.weldTolerancePermille) ‰ de la longueur",
                    value: $model.weldTolerancePermille,
                    in: 1...20
                )
                .frame(maxWidth: 300)
                Stepper(
                    "Trous ≤ \(model.repairHoleEdgeLimit) arêtes",
                    value: $model.repairHoleEdgeLimit,
                    in: 3...400,
                    step: 10
                )
                .frame(maxWidth: 240)
            }

            HStack(spacing: 12) {
                Button("Souder les sommets") { model.weldMeshVertices() }
                    .disabled(model.isProcessing)
                Button("Triangles dégénérés") { model.removeDegenerateMeshTriangles() }
                    .disabled(model.isProcessing)
                Button("Sommets inutilisés") { model.compactMeshVertices() }
                    .disabled(model.isProcessing)
                Spacer(minLength: 0)
            }

            HStack(spacing: 12) {
                Button("Orienter les faces") { model.orientMeshFaces() }
                    .disabled(model.isProcessing)
                Button("Boucher les trous") { model.fillHoles() }
                    .disabled(model.isProcessing)
                Button("Tout réparer") { model.repairMesh() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isProcessing)
                Spacer(minLength: 0)
                Text(String(format: "Tolérance : %.4f unités", Double(model.weldTolerance)))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .cardBackground()
        .task(id: model.meshVersion) {
            model.refreshMeshDiagnostics()
        }
    }

    private func diagnosticItem(_ title: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .captionSecondary()
            Text(value)
                .font(.caption)
                .monospacedDigit()
        }
    }
}

struct PlansStepView: View {
    @Bindable var model: AppModel
    @State private var selectedKind: HullSection.Kind = .station
    @State private var visibleKinds: Set<HullSection.Kind> = Set(HullSection.Kind.allCases)
    @State private var zoom: CGFloat = 1
    @State private var panOffset: CGSize = .zero
    @GestureState private var pinchScale: CGFloat = 1
    @GestureState private var dragDelta: CGSize = .zero

    private var sections: [HullSection] {
        model.effectiveSections(kind: selectedKind)
    }

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 16) {
            StepHeader(step: .plans, model: model)
            curvesCard
            PlanToolsBar(model: model, visibleKinds: $visibleKinds)
            if model.mesh != nil {
                MeshInspectorView(
                    model: model,
                    height: 560,
                    overlays: curveOverlays(model: model, visibleKinds: visibleKinds)
                )
            }
            // Sélecteur de famille placé AU-DESSUS DE LA VUE DU PLAN (les
            // courbes 2D), et non plus au-dessus de la vue 3D : c'est lui qui
            // pilote le canvas ci-dessous.
            HStack {
                Picker("Famille", selection: $selectedKind) {
                    ForEach(HullSection.Kind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)
                Text("\(sections.count) courbes · unité : \(model.lengthUnitLabel)")
                    .captionSecondary()
            }
            .cardBackground()
            if sections.isEmpty {
                Text("Aucune courbe : lancez l'extraction (étape 3).")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                PlanCanvasView(sections: sections)
                    .scaleEffect(zoom * pinchScale)
                    .offset(
                        x: panOffset.width + dragDelta.width,
                        y: panOffset.height + dragDelta.height
                    )
                    .gesture(
                        MagnifyGesture()
                            .updating($pinchScale) { value, state, _ in state = value.magnification }
                            .onEnded { value in
                                zoom = min(8, max(0.5, zoom * value.magnification))
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .updating($dragDelta) { value, state, _ in state = value.translation }
                            .onEnded { value in
                                panOffset = CGSize(
                                    width: panOffset.width + value.translation.width,
                                    height: panOffset.height + value.translation.height
                                )
                            }
                    )
                    .frame(height: 380)
                HStack {
                    legend
                    Spacer()
                    Button { zoom = min(8, zoom * 1.25) } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    Button { zoom = max(0.5, zoom / 1.25) } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    Button("Réinitialiser la vue") {
                        zoom = 1
                        panOffset = .zero
                    }
                }
            }
            StatusFooterView(model: model)
        }
        .padding(24)
        }
        .tint(.indigo)
    }

    private var curvesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Courbes navales").font(.headline)
            Text(
                "Réglez le nombre de courbes, ou imposez leurs emplacements : nombres "
                    + "séparés par des espaces ou des points-virgules, virgule décimale. "
                    + "Les positions sont lues dans l'unité affichée (\(model.lengthUnitLabel))."
            )
            .captionSecondary()

            HStack(spacing: 16) {
                Stepper("Sections : \(model.stationCount)", value: $model.stationCount, in: 0...80)
                    .frame(maxWidth: 200)
                Stepper("Lignes d'eau : \(model.waterlineCount)", value: $model.waterlineCount, in: 0...80)
                    .frame(maxWidth: 220)
                Stepper("Longitudinales : \(model.buttockCount)", value: $model.buttockCount, in: 0...80)
                    .frame(maxWidth: 230)
                Stepper("Diagonales : \(model.diagonalCount)", value: $model.diagonalCount, in: 0...80)
                    .frame(maxWidth: 200)
            }

            HStack(spacing: 12) {
                TextField("positions des sections (ex. 0,5 ; 2 ; 4,2)", text: $model.stationPositionsText)
                    .textFieldStyle(.roundedBorder)
                TextField("positions des lignes d'eau", text: $model.waterlinePositionsText)
                    .textFieldStyle(.roundedBorder)
                TextField("positions des longitudinales", text: $model.buttockPositionsText)
                    .textFieldStyle(.roundedBorder)
                TextField("positions des diagonales", text: $model.diagonalPositionsText)
                    .textFieldStyle(.roundedBorder)
            }

            HStack(spacing: 12) {
                Button("Extraire les courbes") { model.extractLines() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.mesh == nil || model.isProcessing)
                if let lineSet = model.lineSet {
                    Label(
                        "\(lineSet.stations.count) sections · \(lineSet.waterlines.count) lignes d'eau "
                            + "· \(lineSet.buttocks.count) longitudinales · \(lineSet.diagonals.count) diagonales",
                        systemImage: "checkmark.circle"
                    )
                    .foregroundStyle(.green)
                    .font(.caption)
                }
            }
        }
        .cardBackground()
    }

    private var legend: some View {
        HStack(spacing: 16) {
            ForEach(HullSection.Kind.allCases) { kind in
                HStack(spacing: 4) {
                    Circle()
                        .fill(PlanCanvasView.color(for: kind))
                        .frame(width: 8, height: 8)
                    Text(kind.title).font(.caption)
                }
            }
        }
    }
}

/// Mode d'affichage des sections dans la vue d'ensemble du lissage : toutes,
/// une plage (sections 1-2, 1-2-3…), ou une seule.
enum CurveDisplayMode: String, CaseIterable, Identifiable {
    case all, range, single

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Toutes"
        case .range: return "Plage"
        case .single: return "Une seule"
        }
    }
}

struct FairingStepView: View {
    @Bindable var model: AppModel
    @State private var lambda: Double = 0.5
    @State private var passes: Double = 3
    @State private var visibleKinds: Set<HullSection.Kind> = Set(HullSection.Kind.allCases)
    @State private var curveFamily: HullSection.Kind = .station
    @State private var curveIndex: Int = 0
    @State private var curvePasses: Double = 2
    @State private var displayMode: CurveDisplayMode = .all
    @State private var singleIndex: Int = 0
    @State private var rangeLower: Int = 0
    @State private var rangeUpper: Int = 0
    @State private var averageWindow: Int = 5
    @State private var averageFamily: HullSection.Kind = .station
    @State private var showAverageCurve: Bool = false

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 16) {
            StepHeader(step: .fairing, model: model)
            Text(
                "Le lissage multi-sections aligne le paramétrage de toutes les sections puis "
                    + "lisse les coefficients le long de la coque : le plan devient « fair »."
            )
            .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(String(format: "Force : %.2f", lambda))
                        .frame(width: 110, alignment: .leading)
                        .monospacedDigit()
                    Slider(value: $lambda, in: 0...1)
                }
                HStack {
                    Text("Passes : \(Int(passes))")
                        .frame(width: 110, alignment: .leading)
                        .monospacedDigit()
                    Slider(value: $passes, in: 1...10)
                }
                Button("Appliquer le lissage") {
                    model.applyFairing(lambda: lambda, passes: Int(passes))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled((model.lineSet?.stations.isEmpty ?? true) || model.isProcessing)
            }
            .cardBackground()
            averagingCard
            curveByCurveCard
            PlanToolsBar(model: model, visibleKinds: $visibleKinds)
            if model.mesh != nil {
                MeshInspectorView(
                    model: model,
                    height: 560,
                    overlays: fairingOverlays
                )
            }
            if let faired = model.fairedStations, !faired.isEmpty {
                displayControls(total: faired.count)
                let shown = displayedStations(faired)
                PlanCanvasView(
                    sections: shown,
                    overlaySections: displayedStations(model.lineSet?.stations ?? [])
                )
                .frame(height: 260)
                Text("Gris : sections d'origine · Bleu : après lissage — "
                     + "\(shown.count) section(s) affichée(s) sur \(faired.count)")
                    .captionSecondary()
            } else {
                Spacer()
            }
            StatusFooterView(model: model)
        }
        .padding(24)
        }
        .tint(.pink)
    }

    /// Courbes effectives (lissées et éditées) + référence grise d'origine.
    /// Le filtre d'affichage (toutes / plage / une seule) s'applique aux
    /// sections, dans la vue 3D comme dans la vue 2D.
    private var fairingOverlays: [CurveOverlay] {
        var overlays: [CurveOverlay] = []
        for kind in HullSection.Kind.allCases where visibleKinds.contains(kind) {
            let sections = model.effectiveSections(kind: kind)
            guard !sections.isEmpty else { continue }
            let shown = kind == .station ? displayedStations(sections) : sections
            guard !shown.isEmpty else { continue }
            overlays.append(CurveOverlay(
                sections: shown, color: NSColor(PlanCanvasView.color(for: kind))
            ))
        }
        if visibleKinds.contains(.station), let original = model.lineSet?.stations,
           !original.isEmpty {
            overlays.append(CurveOverlay(sections: displayedStations(original), color: .systemGray))
        }
        // Courbe MOYENNE de la famille choisie, superposée en orange.
        if showAverageCurve, let mean = model.averagedCurve(of: averageFamily) {
            overlays.append(CurveOverlay(sections: [mean], color: .systemOrange))
        }
        return overlays
    }

    // MARK: - Affichage : toutes / plage / une seule section

    /// Sections affichées selon le mode choisi. Le filtrage se fait par index
    /// pour que la référence grise (origines) corresponde aux sections lissées.
    private func displayedStations(_ sections: [HullSection]) -> [HullSection] {
        guard !sections.isEmpty else { return sections }
        let maxIndex = sections.count - 1
        switch displayMode {
        case .all:
            return sections
        case .single:
            let index = min(max(singleIndex, 0), maxIndex)
            return [sections[index]]
        case .range:
            let lower = min(max(rangeLower, 0), maxIndex)
            let upper = min(max(rangeUpper, lower), maxIndex)
            return Array(sections[lower...upper])
        }
    }

    /// Contrôle d'affichage au-dessus de la vue d'ensemble du lissage.
    private func displayControls(total: Int) -> some View {
        let maxIndex = max(total - 1, 0)
        let single = min(max(singleIndex, 0), maxIndex)
        let lower = min(max(rangeLower, 0), maxIndex)
        let upper = min(max(rangeUpper, lower), maxIndex)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Affichage des sections").captionSecondary()
                Picker("Affichage", selection: $displayMode) {
                    ForEach(CurveDisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 280)
                if displayMode == .single {
                    Button("‹") { singleIndex = max(0, single - 1) }
                        .disabled(single == 0)
                    Text("section \(single + 1)/\(total)")
                        .monospacedDigit()
                        .frame(minWidth: 90)
                    Button("›") { singleIndex = min(maxIndex, single + 1) }
                        .disabled(single >= maxIndex)
                }
                Spacer()
            }
            if displayMode == .range {
                HStack(spacing: 16) {
                    Stepper("de la section \(lower + 1)", value: $rangeLower, in: 0...maxIndex)
                        .frame(maxWidth: 230)
                    Stepper("à la section \(upper + 1)", value: $rangeUpper, in: 0...maxIndex)
                        .frame(maxWidth: 230)
                    Text("\(upper - lower + 1) section(s) affichée(s)")
                        .captionSecondary()
                }
            }
        }
        .cardBackground()
    }

    // MARK: - Courbe par courbe

    private var familySections: [HullSection] { model.currentSections(kind: curveFamily) }
    private var safeCurveIndex: Int { min(max(curveIndex, 0), max(familySections.count - 1, 0)) }
    private var currentCurve: HullSection? {
        familySections.indices.contains(safeCurveIndex) ? familySections[safeCurveIndex] : nil
    }

    /// Onglet spécial : une courbe à la fois, avec ses outils de modification.
    // MARK: - Moyennage des courbes

    /// Moyennage : moyenne glissante anti-bruit (réversible) et courbe moyenne
    /// de la famille superposée à la vue 3D.
    private var averagingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Moyennage des courbes").font(.headline)
            Text(
                "La moyenne glissante adoucit le bruit de mesure sans déformer la forme, "
                    + "contrairement à un lissage trop fort qui « dépasse »."
            )
            .foregroundStyle(.secondary)
            .font(.callout)
            Picker("Famille", selection: $averageFamily) {
                ForEach(HullSection.Kind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            Stepper("Fenêtre : \(averageWindow) points", value: $averageWindow, in: 3...15)
            HStack {
                Button("Appliquer la moyenne glissante") {
                    model.averageFamily(averageFamily, window: averageWindow)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.effectiveSections(kind: averageFamily).isEmpty)
                Button("Réinitialiser la famille") {
                    model.resetFamily(averageFamily)
                }
                .disabled(model.effectiveSections(kind: averageFamily).isEmpty)
            }
            Toggle("Afficher la courbe moyenne (orange)", isOn: $showAverageCurve)
                .disabled(model.effectiveSections(kind: averageFamily).count < 2)
        }
        .cardBackground()
    }

    private var curveByCurveCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Courbe par courbe").font(.headline)
            HStack(spacing: 8) {
                Picker("Famille", selection: $curveFamily) {
                    ForEach(HullSection.Kind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 320)
                Button("‹") { curveIndex = max(0, safeCurveIndex - 1) }
                    .disabled(safeCurveIndex == 0)
                Text("\(familySections.isEmpty ? 0 : safeCurveIndex + 1)/\(familySections.count)")
                    .monospacedDigit()
                    .frame(minWidth: 44)
                Button("›") { curveIndex = min(familySections.count - 1, safeCurveIndex + 1) }
                    .disabled(safeCurveIndex >= familySections.count - 1)
                if let curve = currentCurve {
                    Text(String(format: "position %.2f %@", curve.position, model.lengthUnitLabel))
                        .captionSecondary()
                }
                Spacer()
            }
            .onChange(of: curveFamily) { curveIndex = 0 }

            if let curve = currentCurve {
                let excluded = model.isCurveExcluded(curve.id)
                let modified = model.isCurveModified(curve.id)
                let shown = excluded ? [] : model.effectiveSections([curve])
                ZStack(alignment: .topTrailing) {
                    PlanCanvasView(
                        sections: shown,
                        overlaySections: (modified || excluded) ? [curve] : [],
                        overlayColor: .gray
                    )
                    .frame(height: 190)
                    if excluded {
                        Text("EXCLUE DES EXPORTS")
                            .font(.caption.bold())
                            .foregroundStyle(.red)
                            .padding(6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.3)))
                HStack(spacing: 12) {
                    Stepper("Lissage : \(Int(curvePasses)) passe(s)", value: $curvePasses, in: 1...10)
                        .frame(maxWidth: 260)
                    Button("Lisser cette courbe") {
                        model.smoothCurve(id: curve.id, passes: Int(curvePasses))
                    }
                    .disabled(excluded)
                    Toggle("Exclure de l'export", isOn: Binding(
                        get: { model.isCurveExcluded(curve.id) },
                        set: { model.setCurveExcluded(curve.id, excluded: $0) }
                    ))
                    .toggleStyle(.checkbox)
                    Button("Réinitialiser") { model.resetCurve(curve.id) }
                        .disabled(!modified && !excluded)
                }
                Text("Gris : courbe d'origine · couleur : courbe modifiée. "
                     + "Les exports DXF, CSV et PDF tiennent compte de ces réglages.")
                    .captionSecondary()
            } else {
                Text("Aucune courbe dans cette famille — lancez l'extraction (étape 3).")
                    .captionSecondary()
            }
        }
        .cardBackground()
    }
}

struct ExportStepView: View {
    @Bindable var model: AppModel

    /// Lien avec la base de données BoatLibrary : enregistrer le projet comme
    /// nouvelle fiche, ou le rattacher à une fiche existante.
    private var databaseCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Base de données (fiches bateau)").font(.headline)
            HStack(spacing: 10) {
                TextField("Nom de la nouvelle fiche", text: $model.newBoatRecordName)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                Button("Enregistrer le projet dans la base") {
                    model.saveProjectToDatabase(named: model.newBoatRecordName)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.newBoatRecordName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || (model.inputFolderURL == nil && model.mesh == nil))
            }
            if !model.boatRecords.isEmpty {
                HStack(spacing: 10) {
                    Picker("Fiche existante", selection: $model.selectedBoatRecordID) {
                        Text("Choisir une fiche…").tag(UUID?.none)
                        ForEach(model.boatRecords) { record in
                            Text(record.name).tag(UUID?.some(record.id))
                        }
                    }
                    .frame(maxWidth: 300)
                    Button("Raccorder le projet à cette fiche") {
                        if let id = model.selectedBoatRecordID {
                            model.attachProjectToDatabase(boatID: id)
                        }
                    }
                    .disabled(model.selectedBoatRecordID == nil
                        || (model.inputFolderURL == nil && model.mesh == nil))
                }
            }
            Text(model.databaseMessage
                ?? "Enregistre le dossier projet (images, maillage, plans, cotes) dans les médias de la fiche.")
                .captionSecondary()
            Text(model.databaseLocationNote)
                .captionSecondary()
                .textSelection(.enabled)
        }
        .cardBackground()
        .onAppear { model.loadBoatRecords() }
    }

    /// Planche composée avec les réglages de mise en page courants.
    private var sheetDrawing: PlanSheetDrawing {
        PlanSheetDrawing.build(
            stations: model.effectiveSections(kind: .station),
            waterlines: model.effectiveSections(kind: .waterline),
            buttocks: model.effectiveSections(kind: .buttock),
            diagonals: model.effectiveSections(kind: .diagonal),
            layout: model.pageLayout,
            scaleNote: model.pageLayout.scaleNote.isEmpty
                ? model.defaultScaleNote : model.pageLayout.scaleNote,
            dimensions: model.sheetDimensions
        )
    }

    /// Outils de mise en page + aperçu fidèle au PDF exporté.
    private var layoutCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Planche de plans (PDF)").font(.headline)
            HStack(spacing: 14) {
                Picker("Format", selection: $model.pageLayout.format) {
                    ForEach(AppModel.PageLayout.Format.allCases) { format in
                        Text(format.title).tag(format)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 110)
                Toggle("Paysage", isOn: $model.pageLayout.landscape).toggleStyle(.checkbox)
                Stepper("Marge : \(Int(model.pageLayout.marginMM)) mm",
                        value: $model.pageLayout.marginMM, in: 5...30, step: 5)
                    .frame(maxWidth: 230)
                Toggle("Cartouche", isOn: $model.pageLayout.showCartouche).toggleStyle(.checkbox)
                Toggle("Cotes", isOn: $model.pageLayout.showLabels).toggleStyle(.checkbox)
            }
            HStack(spacing: 12) {
                TextField("Titre du cartouche", text: $model.pageLayout.title)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
                TextField("Note d'échelle (vide = automatique)", text: $model.pageLayout.scaleNote)
                    .textFieldStyle(.roundedBorder)
            }
            // Outils de composition : vues et éléments activables pour finir
            // la planche avant export.
            HStack(spacing: 14) {
                Text("Vues et éléments").captionSecondary()
                Toggle("Profil", isOn: $model.pageLayout.showProfile).toggleStyle(.checkbox)
                Toggle("Demi-largeur", isOn: $model.pageLayout.showHalfBreadth).toggleStyle(.checkbox)
                Toggle("Couples", isOn: $model.pageLayout.showBodyPlan).toggleStyle(.checkbox)
                Toggle("Grille", isOn: $model.pageLayout.showGrid).toggleStyle(.checkbox)
                Toggle("Diagonales", isOn: $model.pageLayout.showDiagonals).toggleStyle(.checkbox)
                Toggle("Demi-coque", isOn: $model.pageLayout.showHalfHull).toggleStyle(.checkbox)
            }
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "Profil : %.0f %% de la hauteur", model.pageLayout.profileShare * 100))
                        .captionSecondary()
                    Slider(value: $model.pageLayout.profileShare, in: 0.2...0.7)
                        .frame(maxWidth: 260)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "Colonne droite : %.0f %% de la largeur", model.pageLayout.rightColumnShare * 100))
                        .captionSecondary()
                    Slider(value: $model.pageLayout.rightColumnShare, in: 0.22...0.45)
                        .frame(maxWidth: 260)
                }
            }
            HStack(spacing: 12) {
                TextField("Note libre du cartouche (constructeur, date…)", text: $model.pageLayout.cartoucheNotes)
                    .textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 12) {
                Toggle("Cotes manuelles", isOn: $model.pageLayout.manualDimensions)
                    .toggleStyle(.checkbox)
                    .help("Utile quand le maillage contient des éléments parasites qui faussent les cotes automatiques.")
                if model.pageLayout.manualDimensions {
                    TextField("Longueur", text: $model.pageLayout.lengthText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                    TextField("Largeur", text: $model.pageLayout.widthText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                    TextField("Hauteur", text: $model.pageLayout.heightText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                    Text("vide = cote automatique").captionSecondary()
                }
            }
            if model.canExport {
                PlanSheetPreview(drawing: sheetDrawing)
                    .frame(height: 320)
                HStack(spacing: 12) {
                    Button("Exporter la planche (PDF)…") {
                        if let url = SavePanelHelper.run(nameExtension: "pdf") {
                            try? model.exportPlanSheetPDF(to: url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    Text("PDF vectoriel : profil, demi-largeur et plan de couples à échelle unique, "
                         + "cartouche. L'aperçu est fidèle à l'export.")
                        .captionSecondary()
                }
            } else {
                Text("Extrayez d'abord les courbes navales (étape 3) pour composer la planche.")
                    .captionSecondary()
            }
        }
        .cardBackground()
    }

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 16) {
            StepHeader(step: .exportStep, model: model)
            Text(
                "Le DXF s'ouvre dans toute CAO, Rhino inclus ; le CSV contient le tableau de cotes. "
                    + "Rhino importe aussi directement le maillage OBJ (Fichier > Importer)."
            )
            .foregroundStyle(.secondary)
            if model.mesh != nil {
                MeshInspectorView(model: model, height: 480)
            }
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button("Exporter en DXF…") {
                        if let url = SavePanelHelper.run(nameExtension: "dxf") {
                            try? model.exportDXF(to: url)
                        }
                    }
                    .disabled(!model.canExport)
                    Button("Exporter le tableau de cotes (CSV)…") {
                        if let url = SavePanelHelper.run(nameExtension: "csv") {
                            try? model.exportCSV(to: url)
                        }
                    }
                    .disabled(!model.canExport)
                    Button("Exporter le maillage (OBJ)…") {
                        if let url = SavePanelHelper.run(nameExtension: "obj") {
                            try? model.exportOBJ(to: url)
                        }
                    }
                    .disabled(model.mesh == nil)
                }
                Divider()
                HStack {
                    Button("Enregistrer le projet…") {
                        if let url = OpenPanelHelper.directory() {
                            model.saveProject(to: url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.inputFolderURL == nil && model.mesh == nil)
                    Text("Images, modèle USDZ, maillage OBJ, plans DXF, cotes CSV et métadonnées dans un dossier.")
                        .captionSecondary()
                }
            }
            .cardBackground()
            layoutCard
            databaseCard
            if let last = model.lastExportURL {
                HStack {
                    Label("Dernier export : \(last.lastPathComponent)", systemImage: "tray.full")
                        .captionSecondary()
                    Button("Ouvrir dans le Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([last])
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
            Spacer()
            StatusFooterView(model: model)
        }
        .padding(24)
        }
        .tint(.mint)
    }
}

/// Barre d'outils des plans : familles affichées dans la vue 3D et exports.
struct PlanToolsBar: View {
    @Bindable var model: AppModel
    @Binding var visibleKinds: Set<HullSection.Kind>

    var body: some View {
        HStack(spacing: 10) {
            Text("Courbes 3D")
                .captionSecondary()
            ForEach(HullSection.Kind.allCases) { kind in
                Button {
                    if visibleKinds.contains(kind) {
                        visibleKinds.remove(kind)
                    } else {
                        visibleKinds.insert(kind)
                    }
                } label: {
                    Label(kind.title, systemImage: visibleKinds.contains(kind) ? "eye.fill" : "eye.slash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(PlanCanvasView.color(for: kind))
            }
            Spacer(minLength: 0)
            Button("Exporter DXF…") {
                if let url = SavePanelHelper.run(nameExtension: "dxf") {
                    try? model.exportDXF(to: url)
                }
            }
            .controlSize(.small)
            .disabled(!model.canExport)
            Button("Exporter CSV…") {
                if let url = SavePanelHelper.run(nameExtension: "csv") {
                    try? model.exportCSV(to: url)
                }
            }
            .controlSize(.small)
            .disabled(!model.canExport)
        }
    }
}

/// Overlays 3D correspondant aux familles visibles, éditions courbes incluses.
@MainActor
func curveOverlays(model: AppModel, visibleKinds: Set<HullSection.Kind>) -> [CurveOverlay] {
    HullSection.Kind.allCases.compactMap { kind in
        guard visibleKinds.contains(kind) else { return nil }
        let sections = model.effectiveSections(kind: kind)
        guard !sections.isEmpty else { return nil }
        return CurveOverlay(sections: sections, color: NSColor(PlanCanvasView.color(for: kind)))
    }
}

enum SavePanelHelper {
    static func run(nameExtension: String) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: nameExtension) ?? .data]
        panel.nameFieldStringValue = "photo2plan"
        return panel.runModal() == .OK ? panel.url : nil
    }
}

enum OpenPanelHelper {
    static func directory() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Enregistrer le projet"
        return panel.runModal() == .OK ? panel.url : nil
    }
}
