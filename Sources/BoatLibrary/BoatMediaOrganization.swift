import Foundation

/// Un dossier de classement propre à une fiche. Les fichiers restent dans le
/// stockage interne existant ; ce dossier est une métadonnée portable, comme
/// les tags, et ne déplace donc jamais le fichier d'origine.
public struct BoatMediaFolder: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

/// Règle commune de nommage pour éviter les doublons qui ne diffèrent que par
/// la casse ou les accents, que l'ajout vienne de l'UI ou d'un import projet.
public enum BoatMediaFolderNaming {
    public static func normalized(_ name: String) -> String {
        name.folding(
            options: [.diacriticInsensitive, .caseInsensitive],
            locale: Locale(identifier: "fr_FR")
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Retourne l'identifiant du dossier existant ou en crée un à la demande.
    @discardableResult
    public static func upsert(
        named name: String,
        in folders: inout [BoatMediaFolder]
    ) -> UUID {
        let foldedName = normalized(name)
        if let existing = folders.first(where: { normalized($0.name) == foldedName }) {
            return existing.id
        }
        let folder = BoatMediaFolder(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        folders.append(folder)
        return folder.id
    }
}

/// Ordres de tri proposés dans le navigateur de médias.
public enum BoatMediaSortOrder: String, CaseIterable, Identifiable, Sendable {
    case newestFirst
    case oldestFirst
    case name
    case kind
    case largestFirst

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .newestFirst: return "Plus récents"
        case .oldestFirst: return "Plus anciens"
        case .name: return "Nom"
        case .kind: return "Type"
        case .largestFirst: return "Taille"
        }
    }
}

public enum BoatMediaSorting {
    public static func sorted(
        _ media: [BoatMedia],
        order: BoatMediaSortOrder
    ) -> [BoatMedia] {
        media.sorted { left, right in
            switch order {
            case .newestFirst:
                if left.createdAt != right.createdAt { return left.createdAt > right.createdAt }
            case .oldestFirst:
                if left.createdAt != right.createdAt { return left.createdAt < right.createdAt }
            case .name:
                let comparison = left.fileName.localizedStandardCompare(right.fileName)
                if comparison != .orderedSame { return comparison == .orderedAscending }
            case .kind:
                if left.kind != right.kind { return left.kind.rawValue < right.kind.rawValue }
                let comparison = left.fileName.localizedStandardCompare(right.fileName)
                if comparison != .orderedSame { return comparison == .orderedAscending }
            case .largestFirst:
                let leftSize = left.byteSize ?? -1
                let rightSize = right.byteSize ?? -1
                if leftSize != rightSize { return leftSize > rightSize }
            }
            if left.createdAt != right.createdAt { return left.createdAt > right.createdAt }
            return left.fileName.localizedStandardCompare(right.fileName) == .orderedAscending
        }
    }
}

/// Résultat du classement automatique d'un fichier issu du dossier de projet
/// Photo2plan. Le dossier est créé à la demande dans la fiche destinataire.
public struct BoatMediaClassification: Equatable, Sendable {
    public let kind: BoatMediaKind
    public let folderName: String

    public init(kind: BoatMediaKind, folderName: String) {
        self.kind = kind
        self.folderName = folderName
    }
}

public enum BoatMediaProjectClassifier {
    public static let photogrammetryPhotosFolder = "Photos — Photogrammétrie"
    public static let photogrammetryVideosFolder = "Vidéos — Photogrammétrie"
    public static let photogrammetryModelsFolder = "Modèles 3D — Photogrammétrie"
    public static let photogrammetryPlansFolder = "Plans — Photogrammétrie"
    public static let photogrammetryDocumentsFolder = "Documents — Photogrammétrie"

    /// Classe les fichiers produits par `AppModel.saveProject` : images/, USDZ,
    /// OBJ, DXF, CSV de cotes et métadonnées. Les extensions restent la source
    /// principale, afin que le classement fonctionne aussi pour un dossier
    /// projet déplacé ou renommé.
    public static func classify(relativePath: String) -> BoatMediaClassification {
        let path = relativePath.replacingOccurrences(of: "\\", with: "/")
        let fileName = path.split(separator: "/").last.map(String.init) ?? path
        let detected = BoatMediaKind.detecting(
            fileExtension: (fileName as NSString).pathExtension
        )
        let lowerName = fileName.lowercased()

        if detected == .model3d {
            return BoatMediaClassification(
                kind: .model3d,
                folderName: photogrammetryModelsFolder
            )
        }
        if detected == .plan || lowerName == "plans.dxf" || lowerName == "cotes.csv" {
            // Le CSV de cotes accompagne les plans dans le même dossier et le
            // même onglet, tout en restant un fichier CSV ouvert dans un tableur.
            return BoatMediaClassification(
                kind: detected == .other ? .plan : detected,
                folderName: photogrammetryPlansFolder
            )
        }
        if detected == .video {
            return BoatMediaClassification(
                kind: .video,
                folderName: photogrammetryVideosFolder
            )
        }
        if detected == .photo {
            return BoatMediaClassification(
                kind: .photo,
                folderName: photogrammetryPhotosFolder
            )
        }
        return BoatMediaClassification(
            kind: detected,
            folderName: photogrammetryDocumentsFolder
        )
    }
}

public extension BoatRecord {
    /// Nom du dossier d'un média, ou `nil` pour les fichiers sans dossier.
    func mediaFolderName(for media: BoatMedia) -> String? {
        guard let folderID = media.folderID else { return nil }
        return mediaFolders.first { $0.id == folderID }?.name
    }

    func mediaFolder(withID folderID: UUID?) -> BoatMediaFolder? {
        guard let folderID else { return nil }
        return mediaFolders.first { $0.id == folderID }
    }
}
