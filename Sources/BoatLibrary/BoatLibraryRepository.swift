import Foundation
import Darwin

public enum BoatLibraryError: LocalizedError {
    case sourceNotFound(URL)
    case sourceIsDirectory(URL)
    case lockFailed(String)
    case unsafeStoragePath(String)

    public var errorDescription: String? {
        switch self {
        case .sourceNotFound(let url):
            return "Le fichier « \(url.lastPathComponent) » est introuvable."
        case .sourceIsDirectory(let url):
            return "« \(url.lastPathComponent) » est un dossier ; choisissez un fichier."
        case .lockFailed(let message):
            return "Impossible de verrouiller la base : \(message)"
        case .unsafeStoragePath(let path):
            return "Chemin de média refusé dans la base : \(path)"
        }
    }
}

/// Stockage local de la bibliothèque : un index JSON et un dossier de médias.
/// Le repository est injectable pour permettre des tests dans un dossier temporaire.
public final class BoatLibraryRepository {
    public let directory: URL
    private let fileManager: FileManager
    private let accessesSecurityScope: Bool

    public init(directory: URL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
        self.accessesSecurityScope = directory.startAccessingSecurityScopedResource()
    }

    deinit {
        if accessesSecurityScope {
            directory.stopAccessingSecurityScopedResource()
        }
    }

    public static var `default`: BoatLibraryRepository {
        BoatLibraryRepository(directory: BoatLibraryLocationManager.defaultDirectory)
    }

    public var databaseURL: URL {
        directory.appendingPathComponent("boats.json")
    }

    public var mediaRootURL: URL {
        directory.appendingPathComponent("Media", isDirectory: true)
    }

    public func load() throws -> [BoatRecord] {
        try withExclusiveLock { try loadUnlocked() }
    }

    public func save(_ boats: [BoatRecord]) throws {
        try withExclusiveLock { try saveUnlocked(boats) }
    }

    /// Transaction locale et inter-processus : relit l'index sous le verrou,
    /// applique uniquement la modification demandée puis écrit atomiquement.
    /// Les appelants ne doivent pas rappeler `load` ou `save` dans la closure.
    @discardableResult
    public func update(
        _ transform: (inout [BoatRecord]) throws -> Void
    ) throws -> [BoatRecord] {
        try withExclusiveLock {
            var boats = try loadUnlocked()
            try transform(&boats)
            try saveUnlocked(boats)
            return boats
        }
    }

    private func loadUnlocked() throws -> [BoatRecord] {
        guard fileManager.fileExists(atPath: databaseURL.path) else { return [] }
        let data = try Data(contentsOf: databaseURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([BoatRecord].self, from: data)
    }

    private func saveUnlocked(_ boats: [BoatRecord]) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(boats)
        try data.write(to: databaseURL, options: .atomic)
    }

    /// `flock` est consultatif mais partagé par les deux applications via ce
    /// repository. Le fichier de verrou reste à côté de boats.json et n'est
    /// pas inclus dans les paquets exportés.
    private func withExclusiveLock<T>(_ body: () throws -> T) throws -> T {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let lockURL = directory.appendingPathComponent(".boats.lock")
        // O_CREAT atomique : deux processus qui ouvrent une base nouvelle ne
        // doivent pas se disputer la création du fichier de verrou.
        let descriptor = Darwin.open(lockURL.path, O_RDWR | O_CREAT, 0o600)
        guard descriptor >= 0 else {
            throw BoatLibraryError.lockFailed("ouverture de \(lockURL.path)")
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard flock(handle.fileDescriptor, LOCK_EX) == 0 else {
            try? handle.close()
            throw BoatLibraryError.lockFailed("verrouillage de \(lockURL.path)")
        }
        defer {
            flock(handle.fileDescriptor, LOCK_UN)
            try? handle.close()
        }
        return try body()
    }

    /// Copie un fichier dans le dossier du bateau et retourne sa référence à
    /// ajouter à la fiche. Le fichier source n'est jamais modifié.
    public func importMedia(
        from sourceURL: URL,
        boatID: UUID,
        kind: BoatMediaKind? = nil,
        caption: String = "",
        folderID: UUID? = nil
    ) throws -> BoatMedia {
        let media = BoatMedia(
            kind: kind ?? BoatMediaKind.detecting(fileExtension: sourceURL.pathExtension),
            fileName: sourceURL.lastPathComponent,
            storageName: "",
            caption: caption,
            folderID: folderID
        )
        return try copyMedia(media, from: sourceURL, to: boatDirectory(boatID: boatID))
    }

    /// Réimporte un média de paquet en conservant ses métadonnées et son ID.
    /// Son chemin de stockage est rattaché au nouvel identifiant de la fiche.
    public func importPackageMedia(
        _ media: BoatMedia,
        from sourceURL: URL,
        boatID: UUID
    ) throws -> BoatMedia {
        try copyMedia(media, from: sourceURL, to: boatDirectory(boatID: boatID))
    }

    public func importWorkMedia(
        from sourceURL: URL,
        boatID: UUID,
        workID: UUID,
        kind: BoatMediaKind? = nil,
        caption: String = ""
    ) throws -> BoatMedia {
        let media = BoatMedia(
            kind: kind ?? BoatMediaKind.detecting(fileExtension: sourceURL.pathExtension),
            fileName: sourceURL.lastPathComponent,
            storageName: "",
            caption: caption
        )
        return try copyMedia(
            media,
            from: sourceURL,
            to: workDirectory(boatID: boatID, workID: workID)
        )
    }

    public func importPackageWorkMedia(
        _ media: BoatMedia,
        from sourceURL: URL,
        boatID: UUID,
        workID: UUID
    ) throws -> BoatMedia {
        try copyMedia(
            media,
            from: sourceURL,
            to: workDirectory(boatID: boatID, workID: workID)
        )
    }

    private func copyMedia(
        _ media: BoatMedia,
        from sourceURL: URL,
        to directory: URL
    ) throws -> BoatMedia {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory) else {
            throw BoatLibraryError.sourceNotFound(sourceURL)
        }
        guard !isDirectory.boolValue else {
            throw BoatLibraryError.sourceIsDirectory(sourceURL)
        }

        var copied = media
        let originalExtension = (media.fileName as NSString).pathExtension.lowercased()
        let pathExtension = originalExtension.isEmpty
            ? sourceURL.pathExtension.lowercased()
            : originalExtension
        copied.storageName = media.id.uuidString
            + (pathExtension.isEmpty ? "" : ".\(pathExtension)")
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(copied.storageName)
        try fileManager.copyItem(at: sourceURL, to: destination)

        if let values = try? destination.resourceValues(forKeys: [.fileSizeKey]) {
            copied.byteSize = values.fileSize
        }
        return copied
    }

    private func boatDirectory(boatID: UUID) -> URL {
        mediaRootURL.appendingPathComponent(boatID.uuidString, isDirectory: true)
    }

    private func workDirectory(boatID: UUID, workID: UUID) -> URL {
        boatDirectory(boatID: boatID)
            .appendingPathComponent("Works", isDirectory: true)
            .appendingPathComponent(workID.uuidString, isDirectory: true)
    }

    public func mediaURL(for media: BoatMedia, boatID: UUID) -> URL {
        boatDirectory(boatID: boatID).appendingPathComponent(media.storageName)
    }

    public func workMediaURL(for media: BoatMedia, boatID: UUID, workID: UUID) -> URL {
        workDirectory(boatID: boatID, workID: workID)
            .appendingPathComponent(media.storageName)
    }

    public func removeMedia(_ media: BoatMedia, boatID: UUID) throws {
        let url = mediaURL(for: media, boatID: boatID)
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }

    public func removeWorkMedia(_ media: BoatMedia, boatID: UUID, workID: UUID) throws {
        let url = workMediaURL(for: media, boatID: boatID, workID: workID)
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }

    public func removeWorkMediaDirectory(boatID: UUID, workID: UUID) throws {
        let url = workDirectory(boatID: boatID, workID: workID)
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }

    /// Supprime aussi le sous-dossier Works et donc tous les fichiers des travaux.
    public func removeBoatMedia(boatID: UUID) throws {
        let url = boatDirectory(boatID: boatID)
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }
}
