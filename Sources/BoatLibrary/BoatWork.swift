import Foundation

public enum BoatWorkMediaCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case photos
    case quotes
    case documents

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .photos: return "Photos"
        case .quotes: return "Devis"
        case .documents: return "Documents"
        }
    }

    public var symbol: String {
        switch self {
        case .photos: return "photo"
        case .quotes: return "doc.text"
        case .documents: return "folder"
        }
    }

    /// Type forcé lors de l'import. Les documents utilisent la détection
    /// automatique afin d'accepter PDF, images, tableurs et autres formats.
    public var importedMediaKind: BoatMediaKind? {
        switch self {
        case .photos: return .photo
        case .quotes: return .plan
        case .documents: return nil
        }
    }
}

/// Un travail daté rattaché à un bateau. Chaque catégorie peut contenir un
/// nombre quelconque de fichiers, avec légendes et métadonnées propres.
public struct BoatWork: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var date: Date
    public var description: String
    public var photos: [BoatMedia]
    public var quotes: [BoatMedia]
    public var documents: [BoatMedia]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String = "",
        date: Date = Date(),
        description: String = "",
        photos: [BoatMedia] = [],
        quotes: [BoatMedia] = [],
        documents: [BoatMedia] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.date = date
        self.description = description
        self.photos = photos
        self.quotes = quotes
        self.documents = documents
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var allMedia: [BoatMedia] {
        photos + quotes + documents
    }

    public subscript(category: BoatWorkMediaCategory) -> [BoatMedia] {
        get {
            switch category {
            case .photos: return photos
            case .quotes: return quotes
            case .documents: return documents
            }
        }
        set {
            switch category {
            case .photos: photos = newValue
            case .quotes: quotes = newValue
            case .documents: documents = newValue
            }
        }
    }
}

public enum BoatWorkSortOrder: String, CaseIterable, Identifiable, Sendable {
    case newestFirst
    case oldestFirst

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .newestFirst: return "Plus récents d’abord"
        case .oldestFirst: return "Plus anciens d’abord"
        }
    }
}

public enum BoatWorkChronology {
    public static func sorted(
        _ works: [BoatWork],
        order: BoatWorkSortOrder
    ) -> [BoatWork] {
        works.sorted { left, right in
            if left.date != right.date {
                return order == .newestFirst
                    ? left.date > right.date
                    : left.date < right.date
            }
            if left.createdAt != right.createdAt {
                return order == .newestFirst
                    ? left.createdAt > right.createdAt
                    : left.createdAt < right.createdAt
            }
            return left.title < right.title
        }
    }
}
