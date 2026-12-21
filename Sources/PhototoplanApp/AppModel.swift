import SwiftUI
import HullGeometry
import MeshKit
import Fairing
import Export
import Photogrammetry
import Capture
import BoatLibrary

@Observable
@MainActor
final class AppModel {
    enum Step: String, CaseIterable, Identifiable {
        case capture
        case photogrammetry
        case mesh
        case plans
        case fairing
        case exportStep = "export"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .capture: return "1 · Capture"
            case .photogrammetry: return "2 · Photogrammétrie"
            case .mesh: return "3 · Nettoyage mesh"
            case .plans: return "4 · Plans"
            case .fairing: return "5 · Lissage"
            case .exportStep: return "6 · Export"
            }
        }

        var symbol: String {
            switch self {
            case .capture: return "camera"
            case .photogrammetry: return "view.3d"
            case .mesh: return "square.3.layers.3d"
            case .plans: return "pencil.and.ruler"
            case .fairing: return "wand.and.stars"
            case .exportStep: return "square.and.arrow.up"
            }
        }

        var name: String {
            switch self {
            case .capture: return "Capture"
            case .photogrammetry: return "Photogrammétrie"
            case .mesh: return "Nettoyage mesh"
            case .plans: return "Plans"
            case .fairing: return "Lissage"
            case .exportStep: return "Export"
            }
        }

        var tint: Color {
            switch self {
            case .capture: return .blue
            case .photogrammetry: return .purple
            case .mesh: return .orange
            case .plans: return .indigo
            case .fairing: return .pink
            case .exportStep: return .mint
            }
        }
    }

    enum CaptureQuality: String, CaseIterable, Identifiable {
        case preview
        case reduced
        case medium
        case full

        var id: String { rawValue }

        var title: String {
            switch self {
            case .preview: return "Brouillon"
            case .reduced: return "Réduite"
            case .medium: return "Standard"
            case .full: return "Complète"
            }
        }

        var objectCaptureQuality: ObjectCaptureConfiguration.Quality {
            switch self {
            case .preview: return .preview
            case .reduced: return .reduced
            case .medium: return .medium
            case .full: return .full
            }
        }
    }

    var inputFolderURL: URL?
    var modelURL: URL?
    /// Maillage tel que livré par Object Capture, avant tout repère ni nettoyage.
    var importedMesh: TriangleMesh?
    /// Texture diffuse du modèle reconstruit, affichée sur l'aperçu 3D.
    var meshTexture: Data?
    var mesh: TriangleMesh? {
        didSet {
            meshVersion &+= 1
            // Diagnostic invalidé : il est recalculé quand la carte Réparations
            // est affichée, pas à chaque modification du maillage.
            meshDiagnostics = nil
            // Une mutation du maillage renumérote les triangles : les indices
            // d'une sélection en attente deviennent périmés, on l'efface.
            clearSelectionState()
        }
    }
    /// Incrémenté à chaque changement de maillage : sert d'identité aux aperçus 3D
    /// pour qu'ils reconstruisent leur géométrie.
    var meshVersion = 0
    var lineSet: HullLineSet?
    var fairedStations: [HullSection]?

    /// Repère de travail : quel axe du maillage devient X (longueur), Y (largeur),
    /// Z (hauteur), et où se trouve l'origine.
    var alignment = MeshAlignment()
    /// Longueur réelle du bateau en mètres (0 = pas encore calibré).
    var boatLengthMeters = 0.0
    /// Granularité du nettoyage manuel : morceaux entiers ou triangles seuls.
    enum SelectionGranularity: String, CaseIterable, Identifiable {
        case elements, triangles
        var id: String { rawValue }
        var title: String { self == .elements ? "Éléments" : "Triangles" }
        var help: String {
            self == .elements
                ? "Supprime les morceaux entiers touchés par la sélection."
                : "Supprime uniquement les triangles survolés : nettoyage précis."
        }
    }

    var selectionGranularity: SelectionGranularity = .elements
    /// Sélection en attente de confirmation : indices de triangles touchés.
    var pendingSelectionTriangles: Set<Int> = []
    /// Nombre d'éléments (composantes connexes) que la sélection couvre,
    /// calculé une seule fois au moment de la sélection.
    var pendingSelectionElementCount = 0
    /// Points cliqués pour construire le repère par droites.
    var pendingOriginPoint: SIMD3<Float>?
    var pendingLengthPoint: SIMD3<Float>?
    var pendingHeightPoint: SIMD3<Float>?

    /// Mesure de deux points choisis dans la vue 3D, en unités du maillage.
    var measuredModelDistance: Double?
    var measuredPoints: [SIMD3<Float>] = []
    /// Longueur réelle correspondant à la mesure (mètres).
    var measuredRealLength = 0.0

    /// Diagnostic de la carte « Réparations », recalculé à la demande.
    var meshDiagnostics: MeshDiagnostics?
    /// Version du maillage à laquelle correspond `meshDiagnostics`.
    var diagnosticsVersion = -1
    /// Tolérance de soudure en pour mille de la longueur du maillage.
    var weldTolerancePermille = 1
    /// Taille maximale (en arêtes de bord) des trous que l'on accepte de boucher.
    var repairHoleEdgeLimit = 80

    /// Nombre de courbes par famille et, si renseignées, leurs emplacements
    /// exacts (mètres si calibré, unités du maillage sinon).
    var stationCount = 11
    var waterlineCount = 9
    var buttockCount = 7
    var diagonalCount = 5
    var stationPositionsText = ""
    var waterlinePositionsText = ""
    var buttockPositionsText = ""
    var diagonalPositionsText = ""

    var captureQuality: CaptureQuality = .medium
    /// Nombre maximal d'images transmises à Object Capture (les images sont
    /// réparties sur tout le dossier). Object Capture manque de mémoire bien
    /// avant d'utiliser tout un dossier de plusieurs centaines d'images.
    /// Stocké en `Double` pour être lié directement au `Slider`, sans closure.
    var photogrammetryImageLimit = 150.0
    var inputImageCount = 0
    var lastExportURL: URL?
    var statusMessage = "Prêt"
    var isProcessing = false

    var pendingVideoURL: URL?
    var automaticFrameRate = true
    var framesPerSecond = 2.0
    var maxFrameCount = 240
    var extractedCount: Int?
    var photogrammetryProgress = 0.0

    /// Éditions courbe par courbe : points modifiés et/ou exclusion de l'export.
    struct CurveEdit {
        var points: [SIMD2<Double>]?
        var excluded = false
    }
    var curveEdits: [UUID: CurveEdit] = [:]

    /// Mise en page de la planche exportée (aperçu et PDF).
    struct PageLayout {
        enum Format: String, CaseIterable, Identifiable {
            case a4, a3
            var id: String { rawValue }
            var title: String { self == .a4 ? "A4" : "A3" }
            /// Dimensions en points PDF (1/72 de pouce), portrait.
            var pageSize: CGSize {
                self == .a4 ? CGSize(width: 595.28, height: 841.89) : CGSize(width: 841.89, height: 1190.55)
            }
        }
        var format: Format = .a4
        var landscape = true
        var marginMM = 10.0
        var title = "Plan de formes"
        var scaleNote = ""
        var showCartouche = true
        var showLabels = true
        // Éléments de la planche activables pour « finir » la composition.
        var showProfile = true
        var showHalfBreadth = true
        var showBodyPlan = true
        var showGrid = true
        var showDiagonals = true
        /// Demi-coque : ne dessiner que la moitié tribord (Y >= 0) du plan de
        /// couples et de la demi-largeur, comme sur un plan de formes classique.
        var showHalfHull = false
        /// Part de la hauteur de la colonne gauche consacrée au profil (le
        /// reste revient à la demi-largeur) quand les deux vues sont actives.
        var profileShare = 0.40
        /// Largeur de la colonne de droite (titre, couples, cartouche).
        var rightColumnShare = 0.32
        /// Ligne de texte libre ajoutée au cartouche (constructeur, date…).
        var cartoucheNotes = ""
        /// Cotes du cartouche saisies à la main : utile quand le maillage
        /// contient des éléments parasites qui faussent les cotes automatiques.
        /// Vide = dimension automatique.
        var manualDimensions = false
        var lengthText = ""
        var widthText = ""
        var heightText = ""

        var pageSize: CGSize {
            let size = format.pageSize
            return landscape ? CGSize(width: size.height, height: size.width) : size
        }
        var marginPoints: CGFloat { CGFloat(marginMM) * 72.0 / 25.4 }
    }
    var pageLayout = PageLayout()

    // MARK: - Base de données (BoatLibrary)

    /// Fiches de la base, rechargées à l'affichage de l'onglet Export.
    var boatRecords: [BoatRecord] = []
    var selectedBoatRecordID: UUID?
    var newBoatRecordName = ""
    var databaseMessage: String?

    private enum DatabaseError: LocalizedError {
        case emptyProject
        case boatNotFound
        case duplicateBoat

        var errorDescription: String? {
            switch self {
            case .emptyProject: return "Le projet est vide : rien à enregistrer."
            case .boatNotFound: return "La fiche n'existe plus dans la base."
            case .duplicateBoat: return "Une fiche avec cet identifiant existe déjà."
            }
        }
    }

    /// Résout le même emplacement que Le Port, mais propage toute erreur
    /// de signet : une base par défaut lisible ne doit jamais remplacer
    /// silencieusement l'emplacement personnalisé choisi par l'utilisateur.
    private func resolvedBoatLibraryRepository() throws -> BoatLibraryRepository {
        let directory = try BoatLibraryLocationManager().currentDirectory()
        return BoatLibraryRepository(directory: directory)
    }

    /// Chemin de la base réellement utilisée, ou erreur explicite à afficher
    /// dans l'onglet Export si le signet est illisible.
    var databaseLocationNote: String {
        do {
            return "Base : \(try resolvedBoatLibraryRepository().directory.path)"
        } catch {
            return "Base indisponible : \(error.localizedDescription) Choisissez un nouvel emplacement dans la bibliothèque."
        }
    }

    func loadBoatRecords() {
        do {
            let repository = try resolvedBoatLibraryRepository()
            boatRecords = try repository.load()
            databaseMessage = nil
        } catch {
            databaseMessage = "Base de données illisible : \(error.localizedDescription)"
        }
    }

    /// Enregistre le projet courant comme nouvelle fiche de la base.
    func saveProjectToDatabase(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            databaseMessage = "Donnez un nom à la fiche."
            return
        }
        do {
            let repository = try resolvedBoatLibraryRepository()
            var record = BoatRecord(
                name: trimmed,
                lengthMeters: scale.isCalibrated ? boatLengthMeters : nil,
                tags: ["photo2plan"]
            )
            // Lire l'index avant toute copie : si la base est illisible, aucun
            // fichier orphelin n'est créé dans son dossier Media.
            _ = try repository.load()
            var folders: [BoatMediaFolder] = []
            record.media = try importProjectMedia(
                into: record.id,
                repository: repository,
                folders: &folders
            )
            record.mediaFolders = folders
            do {
                boatRecords = try repository.update { current in
                    guard !current.contains(where: { $0.id == record.id }) else {
                        throw DatabaseError.duplicateBoat
                    }
                    current.append(record)
                }
            } catch {
                try? repository.removeBoatMedia(boatID: record.id)
                throw error
            }
            selectedBoatRecordID = record.id
            newBoatRecordName = ""
            databaseMessage = "Projet enregistré dans la fiche « \(trimmed) » (\(record.media.count) fichiers, \(folders.count) dossiers)."
        } catch {
            databaseMessage = "Échec de l'enregistrement : \(error.localizedDescription)"
        }
    }

    /// Rattache le projet courant à une fiche existante (médias ajoutés).
    func attachProjectToDatabase(boatID: UUID) {
        guard boatRecords.contains(where: { $0.id == boatID }) else { return }
        do {
            let repository = try resolvedBoatLibraryRepository()
            let existingBoats = try repository.load()
            guard let existing = existingBoats.first(where: { $0.id == boatID }) else {
                databaseMessage = "Cette fiche n'existe plus dans la base. Rechargez la liste."
                return
            }
            let recordName = existing.name
            let existingFolderIDs = Set(existing.mediaFolders.map { $0.id })
            var folders = existing.mediaFolders
            let media = try importProjectMedia(
                into: boatID,
                repository: repository,
                folders: &folders
            )
            do {
                boatRecords = try repository.update { current in
                    guard let storedIndex = current.firstIndex(where: { $0.id == boatID }) else {
                        throw DatabaseError.boatNotFound
                    }
                    var latest = current[storedIndex]
                    var importedMedia = media
                    for folder in folders {
                        if existingFolderIDs.contains(folder.id) {
                            // Une suppression concurrente du dossier est
                            // respectée : les nouveaux fichiers deviennent
                            // simplement « Sans dossier ».
                            if !latest.mediaFolders.contains(where: { $0.id == folder.id }) {
                                for index in importedMedia.indices {
                                    if importedMedia[index].folderID == folder.id {
                                        importedMedia[index].folderID = nil
                                    }
                                }
                            }
                        } else {
                            let resolvedID = BoatMediaFolderNaming.upsert(
                                named: folder.name,
                                in: &latest.mediaFolders
                            )
                            if resolvedID != folder.id {
                                for index in importedMedia.indices {
                                    if importedMedia[index].folderID == folder.id {
                                        importedMedia[index].folderID = resolvedID
                                    }
                                }
                            }
                        }
                    }
                    latest.media.append(contentsOf: importedMedia)
                    latest.updatedAt = Date()
                    current[storedIndex] = latest
                }
            } catch {
                for item in media {
                    try? repository.removeMedia(item, boatID: boatID)
                }
                throw error
            }
            databaseMessage = "Projet rattaché à la fiche « \(recordName) » (\(media.count) fichiers ajoutés dans \(folders.count) dossiers)."
        } catch {
            databaseMessage = "Échec du rattachement : \(error.localizedDescription)"
        }
    }

    /// Sauvegarde le projet dans un dossier temporaire puis importe chaque
    /// fichier comme média de la fiche via le repository (copie : l'original
    /// n'est jamais modifié).
    private func importProjectMedia(
        into boatID: UUID,
        repository: BoatLibraryRepository,
        folders: inout [BoatMediaFolder]
    ) throws -> [BoatMedia] {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Photo2plan-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        var media: [BoatMedia] = []
        let fileManager = FileManager.default
        do {
            try writeProject(to: tempDir)
            if let enumerator = fileManager.enumerator(at: tempDir, includingPropertiesForKeys: nil) {
                for case let fileURL as URL in enumerator {
                    var isDirectory: ObjCBool = false
                    guard fileManager.fileExists(atPath: fileURL.path, isDirectory: &isDirectory),
                          !isDirectory.boolValue
                    else { continue }

                    let rootPath = tempDir.standardizedFileURL.path
                    let filePath = fileURL.standardizedFileURL.path
                    let relativePath = filePath.hasPrefix(rootPath + "/")
                        ? String(filePath.dropFirst(rootPath.count + 1))
                        : fileURL.lastPathComponent
                    let classification = BoatMediaProjectClassifier.classify(relativePath: relativePath)
                    let folderID = ensureFolderID(named: classification.folderName, in: &folders)
                    let imported = try repository.importMedia(
                        from: fileURL,
                        boatID: boatID,
                        kind: classification.kind,
                        folderID: folderID
                    )
                    media.append(imported)
                }
            }
            guard !media.isEmpty else { throw DatabaseError.emptyProject }
            return media
        } catch {
            // Une importation partielle ne doit jamais laisser des fichiers
            // orphelins dans le dossier du bateau.
            for item in media {
                try? repository.removeMedia(item, boatID: boatID)
            }
            throw error
        }
    }

    /// Réutilise le dossier automatique s'il existe déjà dans la fiche.
    private func ensureFolderID(
        named name: String,
        in folders: inout [BoatMediaFolder]
    ) -> UUID {
        BoatMediaFolderNaming.upsert(named: name, in: &folders)
    }

    var canExport: Bool { lineSet != nil }

    func isStepDone(_ step: Step) -> Bool {
        switch step {
        case .capture: return inputFolderURL != nil
        case .photogrammetry: return modelURL != nil
        case .mesh: return mesh != nil
        case .plans: return lineSet != nil
        case .fairing: return fairedStations != nil
        case .exportStep: return lastExportURL != nil
        }
    }

    func stepSubtitle(_ step: Step) -> String {
        switch step {
        case .capture:
            if let folder = inputFolderURL { return folder.lastPathComponent }
            return "Aucune source"
        case .photogrammetry:
            return modelURL != nil ? "Modèle reconstruit" : "En attente d'images"
        case .mesh:
            if let mesh { return "\(mesh.triangleCount) triangles" }
            return "Aucun maillage"
        case .plans:
            guard let lineSet else { return "Aucune courbe" }
            return "\(lineSet.stations.count) sections · \(lineSet.waterlines.count) lignes d'eau"
        case .fairing:
            return fairedStations != nil ? "Plan lissé" : "Non appliqué"
        case .exportStep:
            if let last = lastExportURL { return last.lastPathComponent }
            return "Rien d'exporté"
        }
    }

    func refreshInputImageCount() {
        guard let folder = inputFolderURL else {
            inputImageCount = 0
            return
        }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let extensions = ["jpg", "jpeg", "png", "heic", "heif", "tiff"]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil
        )) ?? []
        inputImageCount = urls.filter { extensions.contains($0.pathExtension.lowercased()) }.count
    }

    /// Dimensions du maillage aligné, dans ses unités (X = longueur).
    var modelDimensions: SIMD3<Float>? {
        guard let bounds = mesh?.bounds() else { return nil }
        return bounds.max - bounds.min
    }

    var modelLength: Double { Double(modelDimensions?.x ?? 0) }

    /// Longueur de référence : la mesure de deux points si elle existe, sinon
    /// la longueur totale du maillage. C'est la partie du maillage sur laquelle
    /// s'applique l'échelle.
    var calibrationReferenceLength: Double {
        measuredModelDistance ?? modelLength
    }

    /// Échelle réelle déduite de la longueur saisie ou de la mesure de deux points.
    var scale: HullScale {
        if let measured = measuredModelDistance, measured > 0 {
            return HullScale.deriving(boatLengthMeters: measuredRealLength, modelLength: measured)
        }
        return HullScale.deriving(boatLengthMeters: boatLengthMeters, modelLength: modelLength)
    }

    /// Longueur affichable, en mètres si le bateau est calibré.
    var displayedLength: Double {
        scale.isCalibrated ? scale.scaled(modelLength) : modelLength
    }

    var lengthUnitLabel: String { scale.isCalibrated ? "m" : "u" }

    func loadMesh(from modelFileURL: URL) {
        do {
            let loaded = try USDZMeshImporter.load(from: modelFileURL)
            importedMesh = loaded.mesh
            meshTexture = loaded.texture
            alignment.offset = .zero
            measuredModelDistance = nil
            measuredPoints = []
            applyAlignment(applyCleanupAutomatically: false)
            let textureNote = loaded.texture == nil ? " · texture absente" : " · texture chargée"
            statusMessage = "Maillage chargé : \(loaded.mesh.triangleCount) triangles"
                + (loaded.mesh.uvs != nil ? " · UV" : "") + textureNote
        } catch {
            statusMessage = "Impossible de charger le maillage : \(error.localizedDescription)"
        }
    }

    /// Libellé de la sélection en attente (« 3 éléments · 240 triangles »).
    /// Peu coûteux : tout est précalculé lors de la sélection. En mode
    /// « Éléments », `pendingSelectionTriangles` contient déjà les triangles
    /// résolus — inutile de relancer l'analyse de composantes à chaque rendu.
    var pendingSelectionLabel: String {
        let count = pendingSelectionTriangles.count
        guard count > 0 else { return "" }
        if selectionGranularity == .triangles { return "\(count) triangle(s)" }
        return "\(pendingSelectionElementCount) élément(s) · \(count) triangles"
    }

    /// Met des éléments en attente de suppression : rien n'est retiré tant que
    /// l'utilisateur ne confirme pas.
    func selectElements(touchingTriangleIndices indices: Set<Int>) {
        guard let current = mesh, !indices.isEmpty else {
            clearSelectionState()
            statusMessage = "Rien sous la sélection"
            return
        }
        if selectionGranularity == .triangles {
            pendingSelectionTriangles = indices
            pendingSelectionElementCount = 0
        } else {
            // Une seule passe d'étiquetage des composantes : triangles résolus
            // et nombre d'éléments en sortent ensemble.
            let labels = MeshCleanup.componentLabels(of: current)
            var doomed = Set<Int>()
            for index in indices where index >= 0 && index < labels.count {
                doomed.insert(labels[index])
            }
            guard !doomed.isEmpty else {
                clearSelectionState()
                statusMessage = "Rien sous la sélection"
                return
            }
            pendingSelectionTriangles = Set(labels.indices.filter { doomed.contains(labels[$0]) })
            pendingSelectionElementCount = doomed.count
        }
        statusMessage = "Sélection : \(pendingSelectionLabel) — à supprimer ou à annuler"
    }

    private func clearSelectionState() {
        pendingSelectionTriangles = []
        pendingSelectionElementCount = 0
    }

    func clearPendingSelection() {
        guard !pendingSelectionTriangles.isEmpty else { return }
        clearSelectionState()
        statusMessage = "Sélection annulée"
    }

    /// Supprime les éléments sélectionnés (action explicite de l'utilisateur).
    func deletePendingSelection() {
        guard let current = mesh, !pendingSelectionTriangles.isEmpty else { return }
        isProcessing = true
        let removed: Int
        if selectionGranularity == .triangles {
            let result = MeshCleanup.removingTriangles(of: current, indices: pendingSelectionTriangles)
            mesh = result.mesh
            removed = result.removedTriangles
        } else {
            let result = MeshCleanup.removingComponents(
                of: current,
                touchingTriangleIndices: pendingSelectionTriangles
            )
            mesh = result.mesh
            removed = result.removedTriangles
        }
        clearSelectionState()
        lineSet = nil
        fairedStations = nil
        isProcessing = false
        statusMessage = removed > 0
            ? "Suppression : \(removed) triangles retirés, \(mesh?.triangleCount ?? 0) restants"
            : "Sélection vide : rien à supprimer"
    }

    // MARK: Repère par droites

    func setOriginPoint(_ point: SIMD3<Float>) {
        pendingOriginPoint = point
        pendingLengthPoint = nil
        pendingHeightPoint = nil
        statusMessage = "Origine posée — cliquez un point pour la direction de la longueur (axe X)"
    }

    func setLengthDirectionPoint(_ point: SIMD3<Float>) {
        guard pendingOriginPoint != nil else {
            statusMessage = "Posez d'abord l'origine"
            return
        }
        pendingLengthPoint = point
        statusMessage = "Longueur définie — cliquez un point vers le haut pour l'axe Z"
    }

    func setHeightDirectionPoint(_ point: SIMD3<Float>) {
        guard pendingOriginPoint != nil, pendingLengthPoint != nil else {
            statusMessage = "Définissez d'abord l'origine puis la longueur"
            return
        }
        pendingHeightPoint = point
        statusMessage = "Trois points réunis — appliquez le repère pour redresser le maillage"
    }

    var hasPendingAxes: Bool {
        pendingOriginPoint != nil && pendingLengthPoint != nil && pendingHeightPoint != nil
    }

    func applyPendingAxes() {
        guard let origin = pendingOriginPoint,
              let length = pendingLengthPoint,
              let height = pendingHeightPoint else { return }
        let basis = MeshAlignment.CustomBasis(
            origin: origin,
            lengthPoint: length,
            heightPoint: height
        )
        guard let frame = basis.basis(), let current = mesh else {
            statusMessage = "Axes inutilisables : la longueur et la hauteur sont confondues"
            return
        }
        // La transformation est cuite dans le maillage courant : le nettoyage
        // manuel est conservé et les points cliqués restent dans le même repère.
        isProcessing = true
        var transformed = current
        transformed.positions = current.positions.map { point in
            let relative = point - frame.origin
            return SIMD3(
                relative.dotProduct(frame.x),
                relative.dotProduct(frame.y),
                relative.dotProduct(frame.z)
            )
        }
        mesh = transformed
        alignment = MeshAlignment()
        pendingOriginPoint = nil
        pendingLengthPoint = nil
        pendingHeightPoint = nil
        lineSet = nil
        fairedStations = nil
        isProcessing = false
        statusMessage = "Repère appliqué au maillage courant : origine (0, 0, 0), "
            + "X = longueur, Z = hauteur. Nettoyage conservé."
    }

    /// Abandonne les points cliqués sans toucher au maillage.
    func clearPendingAxes() {
        pendingOriginPoint = nil
        pendingLengthPoint = nil
        pendingHeightPoint = nil
        statusMessage = "Points du repère effacés"
    }

    /// Enregistre une mesure de deux points : l'échelle s'appliquera à cette distance.
    func setMeasurement(from start: SIMD3<Float>, to end: SIMD3<Float>) {
        let distance = Double((end - start).length)
        measuredPoints = [start, end]
        measuredModelDistance = distance > 0 ? distance : nil
        statusMessage = String(
            format: "Mesure : %.4f unités — saisissez la longueur réelle pour calibrer",
            distance
        )
    }

    func clearMeasurement() {
        measuredPoints = []
        measuredModelDistance = nil
        measuredRealLength = 0
        statusMessage = "Mesure effacée : la calibration revient à la longueur totale"
    }

    /// Réapplique le repère choisi au maillage d'origine et efface le nettoyage
    /// et les courbes, qui dépendent du repère.
    func applyAlignment(applyCleanupAutomatically: Bool = true) {
        guard let importedMesh else { return }
        var aligned = alignment.apply(to: importedMesh)
        if applyCleanupAutomatically {
            aligned = sanitize(aligned)
        }
        mesh = aligned
        lineSet = nil
        fairedStations = nil
        statusMessage = "Repère appliqué : longueur \(format(displayedLength)) \(lengthUnitLabel), "
            + "\(aligned.triangleCount) triangles"
    }

    /// Retire les triangles qui référencent des sommets inexistants : un nettoyage
    /// ou un repère ne doit jamais laisser d'index hors bornes.
    private func sanitize(_ mesh: TriangleMesh) -> TriangleMesh {
        let count = mesh.positions.count
        let valid = mesh.triangles.filter {
            Int($0.x) < count && Int($0.y) < count && Int($0.z) < count
        }
        return valid.count == mesh.triangles.count
            ? mesh
            : TriangleMesh(positions: mesh.positions, triangles: valid)
    }

    func resetMesh() {
        guard let importedMesh else { return }
        mesh = sanitize(alignment.apply(to: importedMesh))
        lineSet = nil
        fairedStations = nil
        statusMessage = "Maillage réinitialisé : \(mesh?.triangleCount ?? 0) triangles"
    }

    func fillHoles() {
        guard let current = mesh else { return }
        isProcessing = true
        let result = HoleFiller.fillHoles(
            in: current,
            maxBoundaryEdges: max(3, repairHoleEdgeLimit)
        )
        mesh = result.mesh
        isProcessing = false
        statusMessage = result.filled > 0
            ? "Trous bouchés : \(result.filled), +\(result.addedTriangles) triangles "
                + "(trous de \(repairHoleEdgeLimit) arêtes maximum)"
            : "Aucun trou de \(repairHoleEdgeLimit) arêtes ou moins à boucher"
    }

    // MARK: Réparations

    /// Recalcule le diagnostic en tâche de fond (0,2 s sur 50 000 triangles en
    /// debug) : la carte Réparations l'appelle à l'affichage, sans figer la vue.
    func refreshMeshDiagnostics() {
        guard let mesh else {
            meshDiagnostics = nil
            return
        }
        let version = meshVersion
        if meshDiagnostics != nil, diagnosticsVersion == version { return }
        diagnosticsVersion = version
        meshDiagnostics = nil
        Task.detached(priority: .utility) { [weak self] in
            let result = MeshRepair.diagnostics(of: mesh)
            await MainActor.run {
                guard let self, self.meshVersion == version else { return }
                self.meshDiagnostics = result
            }
        }
    }

    /// Tolérance de soudure en unités du maillage (pour mille de la longueur).
    /// La référence doit être la longueur du maillage EN UNITÉS MAILLAGE :
    /// displayedLength est en mètres une fois l'échelle calibrée, ce qui
    /// fausse la tolérance d'un facteur metersPerUnit.
    var weldTolerance: Float {
        let reference = max(modelLength, 1e-3)
        return Float(reference * Double(max(1, weldTolerancePermille)) / 1000)
    }

    func weldMeshVertices() {
        guard let current = mesh else { return }
        isProcessing = true
        let result = MeshRepair.weldVertices(in: current, tolerance: weldTolerance)
        mesh = result.mesh
        isProcessing = false
        statusMessage = result.merged > 0
            ? "Soudure : \(result.merged) sommets fusionnés, \(result.mesh.vertexCount) restants"
            : "Soudure : aucun sommet superposé à \(format(Double(weldTolerance))) d'écart"
    }

    func removeDegenerateMeshTriangles() {
        guard let current = mesh else { return }
        isProcessing = true
        let result = MeshRepair.removingDegenerateTriangles(from: current)
        mesh = result.mesh
        isProcessing = false
        statusMessage = result.removed > 0
            ? "Triangles dégénérés retirés : \(result.removed)"
            : "Aucun triangle dégénéré"
    }

    func compactMeshVertices() {
        guard let current = mesh else { return }
        isProcessing = true
        let result = MeshRepair.removingUnusedVertices(from: current)
        mesh = result.mesh
        isProcessing = false
        statusMessage = result.removed > 0
            ? "Sommets inutilisés retirés : \(result.removed)"
            : "Aucun sommet inutilisé"
    }

    func orientMeshFaces() {
        guard let current = mesh else { return }
        isProcessing = true
        let result = MeshRepair.orientingFaces(of: current)
        mesh = result.mesh
        isProcessing = false
        statusMessage = result.flipped > 0
            ? "Faces réorientées : \(result.flipped) triangles retournés"
            : "Orientation des faces déjà cohérente"
    }

    /// Répare tout ce qui peut l'être sans intervention : soudure, triangles
    /// dégénérés, orientation, trous plus petits que la limite, sommets inutilisés.
    func repairMesh() {
        guard let current = mesh else { return }
        isProcessing = true
        let result = MeshRepair.repair(
            current,
            weldTolerance: weldTolerance,
            maxHoleEdges: max(3, repairHoleEdgeLimit)
        )
        mesh = result.mesh
        isProcessing = false
        statusMessage = "Réparation : " + result.report.summary
    }

    func parsePositions(_ text: String) -> [Double]? {
        PositionList.parse(text)
    }

    func extractLines() {
        guard let current = mesh else { return }
        isProcessing = true
        statusMessage = "Extraction des courbes navales…"

        let stationPositions = parsePositions(stationPositionsText)
        let waterlinePositions = parsePositions(waterlinePositionsText)
        let buttockPositions = parsePositions(buttockPositionsText)
        let diagonalPositions = parsePositions(diagonalPositionsText)

        if stationPositions?.isEmpty == true
            || waterlinePositions?.isEmpty == true
            || buttockPositions?.isEmpty == true
            || diagonalPositions?.isEmpty == true {
            isProcessing = false
            statusMessage = "Positions illisibles : utilisez des nombres séparés par des espaces "
                + "ou des points-virgules (virgule = décimale)."
            return
        }

        let extracted = HullLines.extract(
            from: current,
            stationCount: max(0, stationCount),
            waterlineCount: max(0, waterlineCount),
            buttockCount: max(0, buttockCount),
            diagonalCount: max(0, diagonalCount),
            stationPositions: stationPositions.map { PositionList.toModelUnits($0, scale: scale) },
            waterlinePositions: waterlinePositions.map { PositionList.toModelUnits($0, scale: scale) },
            buttockPositions: buttockPositions.map { PositionList.toModelUnits($0, scale: scale) },
            diagonalPositions: diagonalPositions.map { PositionList.toModelUnits($0, scale: scale) }
        )
        lineSet = extracted
        fairedStations = nil
        isProcessing = false
        var message = "Courbes extraites : \(extracted.stations.count) sections, "
            + "\(extracted.waterlines.count) lignes d'eau, \(extracted.buttocks.count) longitudinales, "
            + "\(extracted.diagonals.count) diagonales"
        if !extracted.skippedPositions.isEmpty {
            message += " · position(s) sans intersection ignorée(s) : \(extracted.skippedSummary)"
        }
        statusMessage = message
    }

    func applyFairing(lambda: Double, passes: Int) {
        guard let stations = lineSet?.stations, !stations.isEmpty else { return }
        isProcessing = true
        statusMessage = "Lissage multi-sections…"
        fairedStations = StationFairing.fair(stations, passes: passes, lambda: lambda)
        isProcessing = false
        statusMessage = "Lissage appliqué à \(fairedStations?.count ?? 0) sections"
    }

    // MARK: - Éditions courbe par courbe

    /// Sections de la famille demandée, telles qu'utilisées pour les exports.
    func currentSections(kind: HullSection.Kind) -> [HullSection] {
        switch kind {
        case .station: return fairedStations ?? lineSet?.stations ?? []
        case .waterline: return lineSet?.waterlines ?? []
        case .buttock: return lineSet?.buttocks ?? []
        case .diagonal: return lineSet?.diagonals ?? []
        }
    }

    /// Applique les éditions (points modifiés, exclusions) à une famille.
    func effectiveSections(_ sections: [HullSection]) -> [HullSection] {
        sections.compactMap { section in
            guard let edit = curveEdits[section.id] else { return section }
            if edit.excluded { return nil }
            if let points = edit.points {
                return HullSection(
                    id: section.id, kind: section.kind, position: section.position,
                    points: points, isClosed: section.isClosed
                )
            }
            return section
        }
    }

    func effectiveSections(kind: HullSection.Kind) -> [HullSection] {
        effectiveSections(currentSections(kind: kind))
    }

    func isCurveExcluded(_ id: UUID) -> Bool { curveEdits[id]?.excluded ?? false }
    func isCurveModified(_ id: UUID) -> Bool { curveEdits[id]?.points != nil }

    func setCurveExcluded(_ id: UUID, excluded: Bool) {
        curveEdits[id, default: CurveEdit()].excluded = excluded
    }

    /// Lissage local d'une seule courbe : combinaison convexe [1/4, 1/2, 1/4]
    /// répétée (PolylineMath.smooth). Courbe ouverte : extrémités figées.
    /// Couvre les QUATRE familles, diagonales comprises.
    func smoothCurve(id: UUID, passes: Int) {
        let families = [currentSections(kind: .station), currentSections(kind: .waterline),
                        currentSections(kind: .buttock), currentSections(kind: .diagonal)]
        guard let section = families.flatMap({ $0 }).first(where: { $0.id == id }) else { return }
        let points = curveEdits[id]?.points ?? section.points
        guard points.count >= 3 else { return }
        curveEdits[id, default: CurveEdit()].points = PolylineMath.smooth(
            points, passes: max(passes, 1), force: 1.0, closed: section.isClosed
        )
    }

    func resetCurve(_ id: UUID) { curveEdits[id] = nil }

    // MARK: - Moyennage des courbes

    /// Applique une MOYENNE GLISSANTE à chaque courbe de la famille : adoucit le
    /// bruit de mesure (photogrammétrie) sans déformer la forme générale, là où
    /// un lissage trop fort « dépasse ». Le résultat est stocké dans curveEdits,
    /// donc réversible par « Réinitialiser » et inclus dans les exports.
    func averageFamily(_ kind: HullSection.Kind, window: Int) {
        let sections = effectiveSections(kind: kind)
        guard !sections.isEmpty else { return }
        let window = max(window, 1)
        let averaged = StationFairing.movingAveraged(sections, window: window)
        for section in averaged {
            curveEdits[section.id, default: CurveEdit()].points = section.points
        }
        statusMessage = "Moyenne glissante (fenêtre \(window)) appliquée à \(averaged.count) courbe(s)"
    }

    /// Courbe MOYENNE de toute la famille (toutes les courbes ré-échantillonnées
    /// puis moyennées point par point) : une courbe représentative unique.
    func averagedCurve(of kind: HullSection.Kind, sampleCount: Int = 64) -> HullSection? {
        StationFairing.averagedCurve(effectiveSections(kind: kind), sampleCount: sampleCount)
    }

    /// Réinitialise les éditions de TOUTE une famille (points modifiés + exclusions).
    func resetFamily(_ kind: HullSection.Kind) {
        for section in currentSections(kind: kind) {
            curveEdits[section.id] = nil
        }
    }

    /// Sections stations effectives pour les exports : lissées si présentes,
    /// éditions courbe par courbe appliquées.
    var exportStations: [HullSection] { effectiveSections(currentSections(kind: .station)) }

    /// LineSet effectif pour le tableau de cotes (mêmes règles que le DXF).
    var exportLineSet: HullLineSet? {
        guard let lineSet else { return nil }
        return HullLineSet(
            stations: exportStations,
            waterlines: effectiveSections(lineSet.waterlines),
            buttocks: effectiveSections(lineSet.buttocks),
            diagonals: effectiveSections(lineSet.diagonals),
            skippedPositions: lineSet.skippedPositions
        )
    }

    func exportDXF(to url: URL) throws {
        let sections = exportStations
            + effectiveSections(kind: .waterline)
            + effectiveSections(kind: .buttock)
            + effectiveSections(kind: .diagonal)
        try DXFExporter.write(sections: sections, scale: scale, to: url)
        lastExportURL = url
        statusMessage = "DXF exporté : \(url.lastPathComponent)"
            + (scale.isCalibrated ? " (mètres, échelle réelle)" : " (unités du maillage)")
    }

    func exportCSV(to url: URL) throws {
        guard let effective = exportLineSet else { return }
        let content = OffsetsTable.csv(from: effective, scale: scale)
        try content.write(to: url, atomically: true, encoding: .utf8)
        lastExportURL = url
        statusMessage = "Tableau de cotes exporté : \(url.lastPathComponent)"
            + (scale.isCalibrated ? " (cotes en mètres)" : " (unités du maillage)")
    }

    /// Note d'échelle par défaut pour le cartouche de la planche.
    var defaultScaleNote: String {
        scale.isCalibrated
            ? "Échelle réelle — cotes en mètres (longueur : \(String(format: "%.2f", boatLengthMeters)) m)"
            : "Unités du maillage — échelle non calibrée"
    }

    /// Dimensions de la coque pour le cartouche de la planche : en mètres
    /// quand l'échelle est calibrée, en unités du maillage sinon. En mode
    /// manuel, les cotes saisies remplacent les automatiques (champs vides =
    /// automatiques).
    var sheetDimensions: SheetDimensions? {
        let factor = scale.isCalibrated ? scale.metersPerUnit : 1.0
        let unitLabel = scale.isCalibrated ? "m" : "u"
        let automatic = modelDimensions.map {
            (length: Double($0.x) * factor, width: Double($0.y) * factor, height: Double($0.z) * factor)
        }
        if pageLayout.manualDimensions {
            let length = Self.parseDimension(pageLayout.lengthText) ?? automatic?.length
            let width = Self.parseDimension(pageLayout.widthText) ?? automatic?.width
            let height = Self.parseDimension(pageLayout.heightText) ?? automatic?.height
            guard let length, let width, let height else { return nil }
            return SheetDimensions(length: length, width: width, height: height, unitLabel: unitLabel)
        }
        guard let automatic else { return nil }
        return SheetDimensions(
            length: automatic.length, width: automatic.width, height: automatic.height,
            unitLabel: unitLabel
        )
    }

    /// Parse une cote saisie à la main (virgule ou point décimal) ; nil si vide.
    private static func parseDimension(_ text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty else { return nil }
        return Double(cleaned)
    }

    /// Planche de plans mise en page, exportée en PDF vectoriel.
    func exportPlanSheetPDF(to url: URL) throws {
        let drawing = PlanSheetDrawing.build(
            stations: effectiveSections(kind: .station),
            waterlines: effectiveSections(kind: .waterline),
            buttocks: effectiveSections(kind: .buttock),
            diagonals: effectiveSections(kind: .diagonal),
            layout: pageLayout,
            scaleNote: pageLayout.scaleNote.isEmpty ? defaultScaleNote : pageLayout.scaleNote,
            dimensions: sheetDimensions
        )
        try PlanSheetPDF.write(drawing, to: url)
        lastExportURL = url
        statusMessage = "Planche PDF exportée : \(url.lastPathComponent)"
    }

    func exportOBJ(to url: URL) throws {
        guard let mesh else { return }
        try mesh.writeOBJ(to: url, metersPerUnit: scale.metersPerUnit)
        lastExportURL = url
        statusMessage = "Maillage exporté : \(url.lastPathComponent)"
            + (scale.isCalibrated ? " (à l'échelle réelle)" : " (unités du maillage)")
    }

    func saveProject(to directory: URL) {
        do {
            let imageCount = try writeProject(to: directory)
            lastExportURL = directory
            statusMessage = "Projet enregistré : \(directory.lastPathComponent) (\(imageCount) images)"
        } catch {
            statusMessage = "Échec de l'enregistrement du projet : \(error.localizedDescription)"
        }
    }

    /// Écrit le projet sans modifier `lastExportURL` ni `statusMessage` et
    /// propage toute erreur à l'appelant. Utilisé aussi pour les imports base.
    @discardableResult
    private func writeProject(to directory: URL) throws -> Int {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

            var imageCount = 0
            if let input = inputFolderURL {
                let scoped = input.startAccessingSecurityScopedResource()
                defer { if scoped { input.stopAccessingSecurityScopedResource() } }
                let imagesDirectory = directory.appendingPathComponent("images", isDirectory: true)
                try FileManager.default.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
                let imageExtensions = ["jpg", "jpeg", "png", "heic", "heif", "tiff"]
                let items = (try? FileManager.default.contentsOfDirectory(
                    at: input,
                    includingPropertiesForKeys: nil
                )) ?? []
                for item in items {
                    let destination = imagesDirectory.appendingPathComponent(item.lastPathComponent)
                    try? FileManager.default.removeItem(at: destination)
                    try FileManager.default.copyItem(at: item, to: destination)
                    if imageExtensions.contains(item.pathExtension.lowercased()) {
                        imageCount += 1
                    }
                }
            }

            if let modelURL {
                let destination = directory.appendingPathComponent("modele.usdz")
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: modelURL, to: destination)
            }

            if let mesh {
                try mesh.writeOBJ(
                    to: directory.appendingPathComponent("maillage.obj"),
                    metersPerUnit: scale.metersPerUnit
                )
            }

            let sections = exportStations
                + effectiveSections(kind: .waterline)
                + effectiveSections(kind: .buttock)
                + effectiveSections(kind: .diagonal)
            if !sections.isEmpty {
                try DXFExporter.write(
                    sections: sections,
                    scale: scale,
                    to: directory.appendingPathComponent("plans.dxf")
                )
            }

            if let effective = exportLineSet {
                try OffsetsTable.csv(from: effective, scale: scale).write(
                    to: directory.appendingPathComponent("cotes.csv"),
                    atomically: true,
                    encoding: .utf8
                )
            }

            let metadata = ProjectMetadata(
                createdAt: Date(),
                captureQuality: captureQuality.title,
                imageCount: imageCount,
                triangleCount: mesh?.triangleCount,
                stationCount: lineSet?.stations.count,
                waterlineCount: lineSet?.waterlines.count,
                buttockCount: lineSet?.buttocks.count,
                diagonalCount: lineSet?.diagonals.count,
                fairedSectionCount: fairedStations?.count,
                boatLengthMeters: scale.isCalibrated ? boatLengthMeters : nil,
                metersPerUnit: scale.metersPerUnit,
                manualFrame: alignment.customBasis != nil
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(metadata)
            try data.write(to: directory.appendingPathComponent("projet.json"))

            let readme = """
                Photo2plan — Dossier de projet

                Contenu :
                - images/ : photos ou images clés utilisées pour la photogrammétrie
                - modele.usdz : modèle 3D reconstruit par Object Capture
                - maillage.obj : maillage nettoyé (importable dans Rhino, Blender…)
                - plans.dxf : courbes navales (sections, lignes d'eau) — ouvrable dans toute CAO
                - cotes.csv : tableau de cotes
                - projet.json : métadonnées du projet

                Qualité de reconstruction : \(captureQuality.title)
                """
            try readme.write(
                to: directory.appendingPathComponent("LISEZMOI.txt"),
                atomically: true,
                encoding: .utf8
            )

            return imageCount
    }

    private struct ProjectMetadata: Encodable {
        var createdAt: Date
        var captureQuality: String
        var imageCount: Int
        var triangleCount: Int?
        var stationCount: Int?
        var waterlineCount: Int?
        var buttockCount: Int?
        var diagonalCount: Int?
        var fairedSectionCount: Int?
        var boatLengthMeters: Double?
        var metersPerUnit: Double
        var manualFrame: Bool
    }

    /// Format court pour les messages (2 décimales, sans zéros inutiles).
    private func format(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        return String(format: "%.2f", value)
    }
}
