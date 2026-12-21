import Foundation

/// Les familles de fichiers que peut contenir la fiche d'un bateau.
public enum BoatMediaKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case photo
    case video
    case model3d
    case plan
    case other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .photo: return "Photos"
        case .video: return "Vidéos"
        case .model3d: return "Modèles 3D"
        case .plan: return "Plans"
        case .other: return "Autres fichiers"
        }
    }

    /// Nom SF Symbol, conservé dans le modèle pour partager la même iconographie.
    public var symbol: String {
        switch self {
        case .photo: return "photo"
        case .video: return "film"
        case .model3d: return "cube"
        case .plan: return "doc.richtext"
        case .other: return "doc"
        }
    }

    /// Déduit la famille depuis l'extension. L'utilisateur peut toujours
    /// forcer une autre famille lors de l'import (une image peut être un plan).
    public static func detecting(fileExtension: String) -> BoatMediaKind {
        let ext = fileExtension
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        switch ext {
        case "jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "webp", "gif", "bmp":
            return .photo
        case "mov", "mp4", "m4v", "avi", "mkv", "wmv", "mpg", "mpeg":
            return .video
        case "usdz", "usd", "usda", "usdc", "obj", "stl", "ply", "dae", "fbx", "glb", "gltf":
            return .model3d
        case "pdf", "dxf", "dwg", "svg", "ai", "eps", "dwfx":
            return .plan
        default:
            return .other
        }
    }
}

/// Un fichier copie dans la bibliothèque. `storageName` est un nom interne
/// unique ; `fileName` conserve le nom d'origine pour l'affichage et la recherche.
public struct BoatMedia: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var kind: BoatMediaKind
    /// Dossier de classement dans la fiche ; `nil` signifie « Sans dossier ».
    public var folderID: UUID?
    public var fileName: String
    public var storageName: String
    public var caption: String
    public var byteSize: Int?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        kind: BoatMediaKind,
        fileName: String,
        storageName: String,
        caption: String = "",
        byteSize: Int? = nil,
        createdAt: Date = Date(),
        folderID: UUID? = nil
    ) {
        self.id = id
        self.kind = kind
        self.folderID = folderID
        self.fileName = fileName
        self.storageName = storageName
        self.caption = caption
        self.byteSize = byteSize
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, folderID, fileName, storageName, caption, byteSize, createdAt
    }

    /// Les anciennes fiches ne contiennent pas `folderID` : elles restent
    /// lisibles et leurs médias sont simplement affichés dans « Sans dossier ».
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decode(BoatMediaKind.self, forKey: .kind)
        folderID = try container.decodeIfPresent(UUID.self, forKey: .folderID)
        fileName = try container.decode(String.self, forKey: .fileName)
        storageName = try container.decode(String.self, forKey: .storageName)
        caption = try container.decode(String.self, forKey: .caption)
        byteSize = try container.decodeIfPresent(Int.self, forKey: .byteSize)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encodeIfPresent(folderID, forKey: .folderID)
        try container.encode(fileName, forKey: .fileName)
        try container.encode(storageName, forKey: .storageName)
        try container.encode(caption, forKey: .caption)
        try container.encodeIfPresent(byteSize, forKey: .byteSize)
        try container.encode(createdAt, forKey: .createdAt)
    }
}

/// Fiche persistante d'un bateau. Les chemins absolus ne sont jamais stockés :
/// les médias restent rattachés à la fiche même si le dossier de l'app est déplacé.
public struct BoatRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var boatType: String
    public var builder: String
    public var year: Int?
    public var lengthMeters: Double?
    public var location: String
    public var description: String
    public var tags: [String]
    public var media: [BoatMedia]
    /// Dossiers de classement, y compris les dossiers vides.
    public var mediaFolders: [BoatMediaFolder]
    public var works: [BoatWork]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String = "",
        boatType: String = "",
        builder: String = "",
        year: Int? = nil,
        lengthMeters: Double? = nil,
        location: String = "",
        description: String = "",
        tags: [String] = [],
        media: [BoatMedia] = [],
        works: [BoatWork] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        mediaFolders: [BoatMediaFolder] = []
    ) {
        self.id = id
        self.name = name
        self.boatType = boatType
        self.builder = builder
        self.year = year
        self.lengthMeters = lengthMeters
        self.location = location
        self.description = description
        self.tags = tags
        self.media = media
        self.mediaFolders = mediaFolders
        self.works = works
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, boatType, builder, year, lengthMeters
        case location, description, tags, media, mediaFolders, works, createdAt, updatedAt
    }

    /// `works` est facultatif à la lecture pour ouvrir les bases et les paquets
    /// créés avant l'ajout des travaux.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        boatType = try container.decode(String.self, forKey: .boatType)
        builder = try container.decode(String.self, forKey: .builder)
        year = try container.decodeIfPresent(Int.self, forKey: .year)
        lengthMeters = try container.decodeIfPresent(Double.self, forKey: .lengthMeters)
        location = try container.decode(String.self, forKey: .location)
        description = try container.decode(String.self, forKey: .description)
        tags = try container.decode([String].self, forKey: .tags)
        media = try container.decode([BoatMedia].self, forKey: .media)
        mediaFolders = try container.decodeIfPresent([BoatMediaFolder].self, forKey: .mediaFolders) ?? []
        works = try container.decodeIfPresent([BoatWork].self, forKey: .works) ?? []
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(boatType, forKey: .boatType)
        try container.encode(builder, forKey: .builder)
        try container.encodeIfPresent(year, forKey: .year)
        try container.encodeIfPresent(lengthMeters, forKey: .lengthMeters)
        try container.encode(location, forKey: .location)
        try container.encode(description, forKey: .description)
        try container.encode(tags, forKey: .tags)
        try container.encode(media, forKey: .media)
        try container.encode(mediaFolders, forKey: .mediaFolders)
        try container.encode(works, forKey: .works)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
    }
}
