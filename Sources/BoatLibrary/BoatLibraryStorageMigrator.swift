import Foundation

public struct BoatLibraryMigrationResult: Sendable {
    public let directory: URL
    public let boats: [BoatRecord]

    public init(directory: URL, boats: [BoatRecord]) {
        self.directory = directory
        self.boats = boats
    }
}

public enum BoatLibraryStorageError: LocalizedError {
    case invalidSource(String)
    case invalidDestination(String)
    case sameDirectory
    case destinationNotEmpty(URL)
    case mediaNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSource(let message):
            return "La base source est invalide : \(message)"
        case .invalidDestination(let message):
            return "La destination est invalide : \(message)"
        case .sameDirectory:
            return "Ce dossier contient déjà la base active. Choisissez un autre dossier parent."
        case .destinationNotEmpty(let url):
            return "Le dossier « \(url.path) » n'est pas vide. Choisissez un autre dossier parent pour ne rien écraser."
        case .mediaNotFound(let name):
            return "Le média « \(name) » est absent de la copie ; la bascule est annulée."
        }
    }
}

/// Copie une base complète sans modifier la source. La destination n'est créée
/// qu'après validation du JSON et de tous les médias dans un dossier temporaire.
public struct BoatLibraryStorageMigrator: Sendable {
    public init() {}

    public static func destinationDirectory(in parent: URL) -> URL {
        // Nom historique conservé pour retrouver les bases existantes.
        parent.appendingPathComponent("BaseDeBateaux", isDirectory: true)
    }

    public func migrate(
        sourceDirectory: URL,
        destinationParent: URL
    ) throws -> BoatLibraryMigrationResult {
        let sourceScoped = sourceDirectory.startAccessingSecurityScopedResource()
        let destinationScoped = destinationParent.startAccessingSecurityScopedResource()
        defer {
            if sourceScoped { sourceDirectory.stopAccessingSecurityScopedResource() }
            if destinationScoped { destinationParent.stopAccessingSecurityScopedResource() }
        }

        let fileManager = FileManager.default
        var sourceIsDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceDirectory.path, isDirectory: &sourceIsDirectory),
              sourceIsDirectory.boolValue else {
            throw BoatLibraryStorageError.invalidSource("le dossier source est introuvable.")
        }
        var parentIsDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: destinationParent.path, isDirectory: &parentIsDirectory),
              parentIsDirectory.boolValue else {
            throw BoatLibraryStorageError.invalidDestination("choisissez un dossier parent existant.")
        }

        let destination = Self.destinationDirectory(in: destinationParent)
        let standardizedSource = sourceDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let standardizedDestination = destination.standardizedFileURL.resolvingSymlinksInPath()
        guard standardizedSource != standardizedDestination else {
            throw BoatLibraryStorageError.sameDirectory
        }
        if fileManager.fileExists(atPath: destination.path) {
            let existing = try fileManager.contentsOfDirectory(
                at: destination,
                includingPropertiesForKeys: nil
            )
            guard existing.isEmpty else {
                throw BoatLibraryStorageError.destinationNotEmpty(destination)
            }
        }

        let staging = destinationParent.appendingPathComponent(
            ".BaseDeBateaux.migration-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }

        let sourceDatabase = sourceDirectory.appendingPathComponent("boats.json")
        if fileManager.fileExists(atPath: sourceDatabase.path) {
            try fileManager.copyItem(
                at: sourceDatabase,
                to: staging.appendingPathComponent("boats.json")
            )
            let sourceMedia = sourceDirectory.appendingPathComponent("Media", isDirectory: true)
            if fileManager.fileExists(atPath: sourceMedia.path) {
                try fileManager.copyItem(
                    at: sourceMedia,
                    to: staging.appendingPathComponent("Media", isDirectory: true)
                )
            }
        } else {
            // Une installation nouvelle sans index devient une base vide valide.
            try BoatLibraryRepository(directory: staging).save([])
        }

        let stagingRepository = BoatLibraryRepository(directory: staging)
        let stagedBoats = try stagingRepository.load()
        try validateMediaPresence(for: stagedBoats, repository: stagingRepository)

        if fileManager.fileExists(atPath: destination.path) {
            // Ne supprime que si le dossier est toujours vide après la copie.
            let existing = try fileManager.contentsOfDirectory(
                at: destination,
                includingPropertiesForKeys: nil
            )
            guard existing.isEmpty else {
                throw BoatLibraryStorageError.destinationNotEmpty(destination)
            }
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: staging, to: destination)

        do {
            let finalRepository = BoatLibraryRepository(directory: destination)
            let finalBoats = try finalRepository.load()
            try validateMediaPresence(for: finalBoats, repository: finalRepository)
            return BoatLibraryMigrationResult(directory: destination, boats: finalBoats)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
    }

    private func validateMediaPresence(
        for boats: [BoatRecord],
        repository: BoatLibraryRepository
    ) throws {
        let fileManager = FileManager.default
        for boat in boats {
            for media in boat.media {
                let url = repository.mediaURL(for: media, boatID: boat.id)
                guard fileManager.fileExists(atPath: url.path) else {
                    throw BoatLibraryStorageError.mediaNotFound(media.fileName)
                }
            }
            for work in boat.works {
                for media in work.allMedia {
                    let url = repository.workMediaURL(
                        for: media,
                        boatID: boat.id,
                        workID: work.id
                    )
                    guard fileManager.fileExists(atPath: url.path) else {
                        throw BoatLibraryStorageError.mediaNotFound(media.fileName)
                    }
                }
            }
        }
    }
}
