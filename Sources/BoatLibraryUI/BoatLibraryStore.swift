import Foundation
import Observation
import BoatLibrary

private enum BoatMediaImportResult: Sendable {
    case success([BoatMedia])
    case failure(String)
}

private enum BoatPackageExportResult: Sendable {
    case success(URL)
    case failure(String)
}

private enum BoatPackageImportResult: Sendable {
    case success(BoatRecord)
    case failure(String)
}

private enum BoatStorageMigrationResult: Sendable {
    case success(BoatLibraryMigrationResult)
    case failure(String)
}

private enum BoatLibraryStoreError: LocalizedError {
    case boatNotFound
    case workNotFound
    case mediaNotFound
    case folderNotFound
    case duplicateFolder
    case duplicateBoat

    var errorDescription: String? {
        switch self {
        case .boatNotFound: return "La fiche n'existe plus dans la base."
        case .workNotFound: return "Le travail n'existe plus dans la fiche."
        case .mediaNotFound: return "Le média n'existe plus dans la fiche."
        case .folderNotFound: return "Le dossier de destination n'existe plus dans la fiche."
        case .duplicateFolder: return "Un dossier porte déjà ce nom dans cette fiche."
        case .duplicateBoat: return "Une fiche avec cet identifiant existe déjà."
        }
    }
}

/// État observable de la bibliothèque pour SwiftUI. Les opérations de fichiers
/// sont synchrones et locales ; l'index n'est remplacé qu'après une écriture réussie.
@Observable
@MainActor
public final class BoatLibraryStore {
    private var repository: BoatLibraryRepository
    private let locationManager: BoatLibraryLocationManager

    public private(set) var boats: [BoatRecord] = []
    public private(set) var storageDirectory: URL
    var query = ""
    var mediaFilter: BoatMediaKind?
    var selectedBoatID: UUID?
    var errorMessage: String?
    var noticeMessage: String?
    private(set) var isImportingMedia = false
    private(set) var isImportingWorkMedia = false
    private(set) var isExportingPackage = false
    private(set) var isImportingPackage = false
    private(set) var isMigratingStorage = false

    /// Une seule opération de fichiers à la fois dans ce store. Cela évite
    /// qu'une première fin d'import réactive la migration pendant qu'une
    /// seconde copie utilise encore l'ancien repository.
    private var isFileOperationRunning: Bool {
        isImportingMedia || isImportingWorkMedia || isImportingPackage || isExportingPackage
    }

    public init(
        repository: BoatLibraryRepository? = nil,
        locationManager: BoatLibraryLocationManager = BoatLibraryLocationManager()
    ) {
        self.locationManager = locationManager
        var locationError: String?
        if let repository {
            self.repository = repository
            storageDirectory = repository.directory
        } else {
            do {
                let directory = try locationManager.currentDirectory()
                self.repository = BoatLibraryRepository(directory: directory)
                storageDirectory = directory
            } catch {
                let directory = BoatLibraryLocationManager.defaultDirectory
                self.repository = BoatLibraryRepository(directory: directory)
                storageDirectory = directory
                locationError = "L'emplacement personnalisé est indisponible ; la base par défaut a été ouverte. Choisissez un nouvel emplacement. \(error.localizedDescription)"
            }
        }
        do {
            boats = try self.repository.load()
        } catch {
            errorMessage = "Impossible de lire la bibliothèque : \(error.localizedDescription)"
        }
        if let locationError {
            errorMessage = [locationError, errorMessage].compactMap { $0 }.joined(separator: " ")
        }
    }

    /// Copie la base vers `destinationParent/BaseDeBateaux`, puis bascule le
    /// store sur la copie validée. La source n'est jamais supprimée.
    func changeStorageDirectory(to destinationParent: URL) async -> Bool {
        errorMessage = nil
        noticeMessage = nil
        guard !isMigratingStorage else { return false }
        guard !isImportingMedia, !isImportingWorkMedia,
              !isImportingPackage, !isExportingPackage else {
            errorMessage = "Attendez la fin des imports et exports avant de changer l'emplacement de la base."
            return false
        }
        isMigratingStorage = true
        defer { isMigratingStorage = false }

        let sourceDirectory = storageDirectory
        let result = await Task.detached(priority: .userInitiated) { () -> BoatStorageMigrationResult in
            do {
                let migration = try BoatLibraryStorageMigrator().migrate(
                    sourceDirectory: sourceDirectory,
                    destinationParent: destinationParent
                )
                return .success(migration)
            } catch {
                return .failure(error.localizedDescription)
            }
        }.value

        switch result {
        case .failure(let message):
            errorMessage = "Déplacement de la base impossible : \(message)"
            return false
        case .success(let migration):
            do {
                try locationManager.saveDirectory(migration.directory)
                repository = BoatLibraryRepository(directory: migration.directory)
                storageDirectory = migration.directory
                boats = migration.boats
                selectedBoatID = nil
                query = ""
                mediaFilter = nil
                noticeMessage = "Base disponible dans \(migration.directory.path). L'ancien emplacement est conservé comme sauvegarde."
                return true
            } catch {
                errorMessage = "La copie est disponible dans \(migration.directory.path), mais le nouvel emplacement n'a pas pu être mémorisé : \(error.localizedDescription)"
                return false
            }
        }
    }

    var filteredBoats: [BoatRecord] {
        BoatSearch.filtered(boats, query: query, mediaKind: mediaFilter)
    }

    var selectedBoat: BoatRecord? {
        guard let selectedBoatID else { return nil }
        return boats.first { $0.id == selectedBoatID }
    }

    func boat(withID id: UUID) -> BoatRecord? {
        boats.first { $0.id == id }
    }

    /// Recharge l'index après une écriture faite par l'autre application ou par
    /// l'onglet Export de Photo2plan. Les opérations de fichiers en cours sont
    /// respectées pour ne pas remplacer leur état par une version intermédiaire.
    func reload() {
        guard !isMigratingStorage, !isImportingMedia, !isImportingWorkMedia,
              !isImportingPackage, !isExportingPackage else { return }
        do {
            boats = try repository.load()
            if let selectedBoatID, !boats.contains(where: { $0.id == selectedBoatID }) {
                self.selectedBoatID = nil
            }
            errorMessage = nil
        } catch {
            errorMessage = "Impossible de relire la bibliothèque : \(error.localizedDescription)"
        }
    }

    @discardableResult
    func save(_ boat: BoatRecord) -> Bool {
        errorMessage = nil
        noticeMessage = nil
        let name = boat.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            errorMessage = "Donnez un nom au bateau avant d'enregistrer."
            return false
        }

        var candidate = boat
        candidate.name = name
        candidate.boatType = boat.boatType.trimmingCharacters(in: .whitespacesAndNewlines)
        candidate.builder = boat.builder.trimmingCharacters(in: .whitespacesAndNewlines)
        candidate.location = boat.location.trimmingCharacters(in: .whitespacesAndNewlines)
        candidate.description = boat.description.trimmingCharacters(in: .whitespacesAndNewlines)
        candidate.tags = boat.tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let now = Date()
        guard persistUpdating({ current in
            if let index = current.firstIndex(where: { $0.id == candidate.id }) {
                var latest = current[index]
                // Seuls les champs du formulaire sont modifiés. Les médias,
                // dossiers et travaux lus sous le verrou sont préservés.
                latest.name = candidate.name
                latest.boatType = candidate.boatType
                latest.builder = candidate.builder
                latest.year = candidate.year
                latest.lengthMeters = candidate.lengthMeters
                latest.location = candidate.location
                latest.description = candidate.description
                latest.tags = candidate.tags
                latest.updatedAt = now
                current[index] = latest
            } else {
                var newRecord = candidate
                newRecord.createdAt = now
                newRecord.updatedAt = now
                current.append(newRecord)
            }
        }) else { return false }
        selectedBoatID = candidate.id
        noticeMessage = "Fiche « \(candidate.name) » enregistrée."
        return true
    }

    @discardableResult
    func deleteBoat(id: UUID) -> Bool {
        errorMessage = nil
        noticeMessage = nil
        guard boats.contains(where: { $0.id == id }) else { return false }
        var removedName = ""
        guard persistUpdating({ current in
            guard let index = current.firstIndex(where: { $0.id == id }) else {
                throw BoatLibraryStoreError.boatNotFound
            }
            removedName = current[index].name
            current.remove(at: index)
        }) else { return false }
        if selectedBoatID == id { selectedBoatID = nil }
        do {
            try repository.removeBoatMedia(boatID: id)
        } catch {
            errorMessage = "La fiche a été supprimée, mais ses fichiers n'ont pas pu être effacés : \(error.localizedDescription)"
        }
        noticeMessage = "Fiche « \(removedName) » supprimée."
        return true
    }

    @discardableResult
    func saveWork(_ work: BoatWork, boatID: UUID) -> Bool {
        errorMessage = nil
        noticeMessage = nil
        let title = work.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            errorMessage = "Donnez un titre au travail avant d'enregistrer."
            return false
        }
        guard boats.contains(where: { $0.id == boatID }) else { return false }

        var candidate = work
        candidate.title = title
        candidate.description = work.description.trimmingCharacters(in: .whitespacesAndNewlines)
        candidate.date = Calendar.current.startOfDay(for: work.date)
        let now = Date()
        guard persistUpdating({ current in
            guard let boatIndex = current.firstIndex(where: { $0.id == boatID }) else {
                throw BoatLibraryStoreError.boatNotFound
            }
            if let workIndex = current[boatIndex].works.firstIndex(where: { $0.id == candidate.id }) {
                var latest = current[boatIndex].works[workIndex]
                // Conserver les photos, devis et documents déjà présents.
                latest.title = candidate.title
                latest.description = candidate.description
                latest.date = candidate.date
                latest.updatedAt = now
                current[boatIndex].works[workIndex] = latest
            } else {
                var newWork = candidate
                newWork.createdAt = now
                newWork.updatedAt = now
                current[boatIndex].works.append(newWork)
            }
            current[boatIndex].updatedAt = now
        }) else { return false }
        noticeMessage = "Travail « \(candidate.title) » enregistré."
        return true
    }

    @discardableResult
    func deleteWork(workID: UUID, boatID: UUID) -> Bool {
        errorMessage = nil
        noticeMessage = nil
        guard boats.contains(where: { boat in
            boat.id == boatID && boat.works.contains { $0.id == workID }
        }) else { return false }
        var removedTitle = ""
        let now = Date()
        guard persistUpdating({ current in
            guard let boatIndex = current.firstIndex(where: { $0.id == boatID }) else {
                throw BoatLibraryStoreError.boatNotFound
            }
            guard let workIndex = current[boatIndex].works.firstIndex(where: { $0.id == workID }) else {
                throw BoatLibraryStoreError.workNotFound
            }
            removedTitle = current[boatIndex].works[workIndex].title
            current[boatIndex].works.remove(at: workIndex)
            current[boatIndex].updatedAt = now
        }) else { return false }
        do {
            try repository.removeWorkMediaDirectory(boatID: boatID, workID: workID)
        } catch {
            errorMessage = "Le travail a été supprimé, mais ses fichiers n'ont pas pu être effacés : \(error.localizedDescription)"
        }
        noticeMessage = "Travail « \(removedTitle) » supprimé."
        return true
    }

    /// Importe plusieurs fichiers dans une fiche existante. La copie tourne hors
    /// du thread principal ; l'index est ensuite mis à jour sur le MainActor.
    /// Si une copie ou l'écriture échoue, les fichiers de cette opération sont
    /// nettoyés et la fiche précédente reste active.
    @discardableResult
    func importMedia(
        from urls: [URL],
        boatID: UUID,
        kind: BoatMediaKind? = nil,
        folderID: UUID? = nil
    ) async -> Bool {
        errorMessage = nil
        noticeMessage = nil
        guard !isMigratingStorage, !urls.isEmpty,
              let boatIndex = boats.firstIndex(where: { $0.id == boatID }) else {
            return false
        }
        guard !isFileOperationRunning else {
            errorMessage = "Attendez la fin de l'opération de fichiers en cours avant de lancer un autre import."
            return false
        }
        if let folderID, !boats[boatIndex].mediaFolders.contains(where: { $0.id == folderID }) {
            errorMessage = "Le dossier de destination n'existe plus. Choisissez un autre dossier."
            return false
        }
        isImportingMedia = true
        defer { isImportingMedia = false }

        let directory = repository.directory
        let result = await Task.detached(priority: .userInitiated) { () -> BoatMediaImportResult in
            let worker = BoatLibraryRepository(directory: directory)
            var copied: [BoatMedia] = []
            do {
                for url in urls {
                    let media = try worker.importMedia(
                        from: url,
                        boatID: boatID,
                        kind: kind,
                        folderID: folderID
                    )
                    copied.append(media)
                }
                return .success(copied)
            } catch {
                for media in copied {
                    try? worker.removeMedia(media, boatID: boatID)
                }
                return .failure(error.localizedDescription)
            }
        }.value

        switch result {
        case .failure(let message):
            errorMessage = "Import impossible : \(message)"
            return false
        case .success(let copied):
            var boatName = ""
            do {
                let updated = try repository.update { current in
                    guard let index = current.firstIndex(where: { $0.id == boatID }) else {
                        throw BoatLibraryStoreError.boatNotFound
                    }
                    if let folderID,
                       !current[index].mediaFolders.contains(where: { $0.id == folderID }) {
                        throw BoatLibraryStoreError.folderNotFound
                    }
                    current[index].media.append(contentsOf: copied)
                    current[index].updatedAt = Date()
                    boatName = current[index].name
                }
                boats = updated
                noticeMessage = "\(copied.count) fichier(s) ajouté(s) à « \(boatName) »."
                return true
            } catch {
                // Ne nettoie que ce lot : une autre opération a pu ajouter des
                // médias dans la fiche pendant la copie.
                for media in copied {
                    try? repository.removeMedia(media, boatID: boatID)
                }
                errorMessage = "Import impossible : \(error.localizedDescription)"
                return false
            }
        }
    }

    @discardableResult
    func importWorkMedia(
        from urls: [URL],
        boatID: UUID,
        workID: UUID,
        category: BoatWorkMediaCategory
    ) async -> Bool {
        errorMessage = nil
        noticeMessage = nil
        guard !isMigratingStorage, !isImportingWorkMedia, !urls.isEmpty,
              let boatIndex = boats.firstIndex(where: { $0.id == boatID }),
              boats[boatIndex].works.contains(where: { $0.id == workID }) else {
            return false
        }
        guard !isFileOperationRunning else {
            errorMessage = "Attendez la fin de l'opération de fichiers en cours avant de lancer un autre import."
            return false
        }
        isImportingWorkMedia = true
        defer { isImportingWorkMedia = false }

        let directory = repository.directory
        let kind = category.importedMediaKind
        let result = await Task.detached(priority: .userInitiated) { () -> BoatMediaImportResult in
            let worker = BoatLibraryRepository(directory: directory)
            var copied: [BoatMedia] = []
            do {
                for url in urls {
                    let media = try worker.importWorkMedia(
                        from: url,
                        boatID: boatID,
                        workID: workID,
                        kind: kind
                    )
                    copied.append(media)
                }
                return .success(copied)
            } catch {
                for media in copied {
                    try? worker.removeWorkMedia(media, boatID: boatID, workID: workID)
                }
                return .failure(error.localizedDescription)
            }
        }.value

        switch result {
        case .failure(let message):
            errorMessage = "Import des fichiers du travail impossible : \(message)"
            return false
        case .success(let copied):
            var workTitle = ""
            do {
                let updated = try repository.update { current in
                    guard let boatIndex = current.firstIndex(where: { $0.id == boatID }) else {
                        throw BoatLibraryStoreError.boatNotFound
                    }
                    guard let workIndex = current[boatIndex].works.firstIndex(where: { $0.id == workID }) else {
                        throw BoatLibraryStoreError.workNotFound
                    }
                    current[boatIndex].works[workIndex][category].append(contentsOf: copied)
                    current[boatIndex].works[workIndex].updatedAt = Date()
                    current[boatIndex].updatedAt = Date()
                    workTitle = current[boatIndex].works[workIndex].title
                }
                boats = updated
                noticeMessage = "\(copied.count) fichier(s) ajouté(s) à « \(workTitle) »."
                return true
            } catch {
                for media in copied {
                    try? repository.removeWorkMedia(media, boatID: boatID, workID: workID)
                }
                errorMessage = "Import des fichiers du travail impossible : \(error.localizedDescription)"
                return false
            }
        }
    }

    /// Exporte une fiche complète sans bloquer l'interface. L'URL retournée est
    /// celle du ZIP ou du dossier .phototoplan réellement créé.
    func exportPackage(
        boatID: UUID,
        format: BoatPackageFormat,
        destination: URL
    ) async -> URL? {
        errorMessage = nil
        noticeMessage = nil
        guard !isMigratingStorage, !isExportingPackage, let boat = boat(withID: boatID) else { return nil }
        guard !isFileOperationRunning else {
            errorMessage = "Attendez la fin de l'opération de fichiers en cours avant de lancer un export."
            return nil
        }
        isExportingPackage = true
        defer { isExportingPackage = false }

        let directory = repository.directory
        let result = await Task.detached(priority: .userInitiated) { () -> BoatPackageExportResult in
            do {
                let worker = BoatLibraryRepository(directory: directory)
                let url = try BoatPackageExporter().export(
                    boat: boat,
                    repository: worker,
                    to: destination,
                    format: format
                )
                return .success(url)
            } catch {
                return .failure(error.localizedDescription)
            }
        }.value

        switch result {
        case .success(let url):
            noticeMessage = "Export créé : \(url.lastPathComponent)"
            return url
        case .failure(let message):
            errorMessage = "Export impossible : \(message)"
            return nil
        }
    }

    /// Ajoute une fiche exportée ou un dossier de projet brut sans jamais
    /// remplacer un bateau existant. Les deux formats passent par la même
    /// transaction d'index et le même nettoyage en cas d'échec.
    func importPackage(from sourceURL: URL) async -> Bool {
        errorMessage = nil
        noticeMessage = nil
        guard !isMigratingStorage, !isImportingPackage else { return false }
        guard !isFileOperationRunning else {
            errorMessage = "Attendez la fin de l'opération de fichiers en cours avant de lancer un autre import."
            return false
        }
        isImportingPackage = true
        defer { isImportingPackage = false }

        let directory = repository.directory
        let result = await Task.detached(priority: .userInitiated) { () -> BoatPackageImportResult in
            do {
                let worker = BoatLibraryRepository(directory: directory)
                let boat: BoatRecord
                if BoatProjectImporter.isProjectDirectory(at: sourceURL) {
                    boat = try BoatProjectImporter().importProject(
                        from: sourceURL,
                        repository: worker
                    )
                } else {
                    boat = try BoatPackageImporter().importPackage(
                        from: sourceURL,
                        repository: worker
                    )
                }
                return .success(boat)
            } catch {
                return .failure(error.localizedDescription)
            }
        }.value

        switch result {
        case .failure(let message):
            errorMessage = "Import de la fiche impossible : \(message)"
            return false
        case .success(let imported):
            do {
                let updated = try repository.update { current in
                    guard !current.contains(where: { $0.id == imported.id }) else {
                        throw BoatLibraryStoreError.duplicateBoat
                    }
                    current.append(imported)
                }
                boats = updated
                selectedBoatID = imported.id
                query = ""
                mediaFilter = nil
                let mediaCount = imported.media.count + imported.works.reduce(0) { total, work in
                    total + work.allMedia.count
                }
                noticeMessage = "Fiche « \(imported.name) » importée avec \(mediaCount) média(s), \(imported.mediaFolders.count) dossier(s) et \(imported.works.count) travail(x)."
                return true
            } catch {
                if case BoatLibraryStoreError.duplicateBoat = error {
                    // Les copies peuvent partager un identifiant avec la fiche
                    // existante : ne jamais effacer son dossier dans ce cas.
                    errorMessage = "Import impossible : \(error.localizedDescription)"
                } else {
                    try? repository.removeBoatMedia(boatID: imported.id)
                    errorMessage = "Import de la fiche impossible : \(error.localizedDescription)"
                }
                return false
            }
        }
    }

    /// Crée un dossier de classement dans une fiche. Le nom est unique dans
    /// la fiche, sans tenir compte de la casse ou des accents.
    @discardableResult
    func createMediaFolder(named name: String, boatID: UUID) -> UUID? {
        errorMessage = nil
        noticeMessage = nil
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Donnez un nom au dossier."
            return nil
        }
        var createdID: UUID?
        guard persistUpdating({ current in
            guard let boatIndex = current.firstIndex(where: { $0.id == boatID }) else {
                throw BoatLibraryStoreError.boatNotFound
            }
            guard !current[boatIndex].mediaFolders.contains(where: {
                Self.foldedFolderName($0.name) == Self.foldedFolderName(trimmed)
            }) else {
                throw BoatLibraryStoreError.duplicateFolder
            }
            let folder = BoatMediaFolder(name: trimmed)
            current[boatIndex].mediaFolders.append(folder)
            current[boatIndex].updatedAt = Date()
            createdID = folder.id
        }) else { return nil }
        noticeMessage = "Dossier « \(trimmed) » créé."
        return createdID
    }

    @discardableResult
    func renameMediaFolder(folderID: UUID, named name: String, boatID: UUID) -> Bool {
        errorMessage = nil
        noticeMessage = nil
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Donnez un nom au dossier."
            return false
        }
        guard persistUpdating({ current in
            guard let boatIndex = current.firstIndex(where: { $0.id == boatID }) else {
                throw BoatLibraryStoreError.boatNotFound
            }
            guard let folderIndex = current[boatIndex].mediaFolders.firstIndex(where: { $0.id == folderID }) else {
                throw BoatLibraryStoreError.folderNotFound
            }
            guard !current[boatIndex].mediaFolders.contains(where: {
                $0.id != folderID && Self.foldedFolderName($0.name) == Self.foldedFolderName(trimmed)
            }) else {
                throw BoatLibraryStoreError.duplicateFolder
            }
            current[boatIndex].mediaFolders[folderIndex].name = trimmed
            current[boatIndex].updatedAt = Date()
        }) else { return false }
        noticeMessage = "Dossier renommé en « \(trimmed) »."
        return true
    }

    /// Supprime uniquement le classement : les médias qu'il contenait sont
    /// conservés et replacés dans « Sans dossier ».
    @discardableResult
    func deleteMediaFolder(folderID: UUID, boatID: UUID) -> Bool {
        errorMessage = nil
        noticeMessage = nil
        var folderName = ""
        var movedCount = 0
        guard persistUpdating({ current in
            guard let boatIndex = current.firstIndex(where: { $0.id == boatID }) else {
                throw BoatLibraryStoreError.boatNotFound
            }
            guard let folderIndex = current[boatIndex].mediaFolders.firstIndex(where: { $0.id == folderID }) else {
                throw BoatLibraryStoreError.folderNotFound
            }
            folderName = current[boatIndex].mediaFolders[folderIndex].name
            current[boatIndex].mediaFolders.remove(at: folderIndex)
            for mediaIndex in current[boatIndex].media.indices {
                if current[boatIndex].media[mediaIndex].folderID == folderID {
                    current[boatIndex].media[mediaIndex].folderID = nil
                    movedCount += 1
                }
            }
            current[boatIndex].updatedAt = Date()
        }) else { return false }
        noticeMessage = "Dossier « \(folderName) » supprimé ; \(movedCount) média(s) conservé(s) dans Sans dossier."
        return true
    }

    /// Déplace un média vers un dossier de la même fiche, ou vers `nil` pour
    /// « Sans dossier ». Aucun fichier n'est copié ou supprimé.
    @discardableResult
    func moveMedia(mediaID: UUID, boatID: UUID, to folderID: UUID?) -> Bool {
        errorMessage = nil
        noticeMessage = nil
        var destination = "Sans dossier"
        guard persistUpdating({ current in
            guard let boatIndex = current.firstIndex(where: { $0.id == boatID }) else {
                throw BoatLibraryStoreError.boatNotFound
            }
            guard let mediaIndex = current[boatIndex].media.firstIndex(where: { $0.id == mediaID }) else {
                throw BoatLibraryStoreError.mediaNotFound
            }
            if let folderID,
               !current[boatIndex].mediaFolders.contains(where: { $0.id == folderID }) {
                throw BoatLibraryStoreError.folderNotFound
            }
            current[boatIndex].media[mediaIndex].folderID = folderID
            current[boatIndex].updatedAt = Date()
            destination = current[boatIndex].mediaFolder(withID: folderID)?.name ?? "Sans dossier"
        }) else { return false }
        noticeMessage = "Média déplacé dans « \(destination) »."
        return true
    }

    private static func foldedFolderName(_ name: String) -> String {
        BoatMediaFolderNaming.normalized(name)
    }

    @discardableResult
    func removeMedia(mediaID: UUID, boatID: UUID) -> Bool {
        errorMessage = nil
        noticeMessage = nil
        var removedMedia: BoatMedia?
        guard persistUpdating({ current in
            guard let boatIndex = current.firstIndex(where: { $0.id == boatID }) else {
                throw BoatLibraryStoreError.boatNotFound
            }
            guard let mediaIndex = current[boatIndex].media.firstIndex(where: { $0.id == mediaID }) else {
                throw BoatLibraryStoreError.mediaNotFound
            }
            removedMedia = current[boatIndex].media[mediaIndex]
            current[boatIndex].media.remove(at: mediaIndex)
            current[boatIndex].updatedAt = Date()
        }) else { return false }
        guard let media = removedMedia else { return false }
        do {
            try repository.removeMedia(media, boatID: boatID)
        } catch {
            errorMessage = "Le média a été retiré de la fiche, mais le fichier n'a pas pu être effacé : \(error.localizedDescription)"
        }
        noticeMessage = "Média « \(media.fileName) » supprimé."
        return true
    }

    @discardableResult
    func updateMedia(_ media: BoatMedia, boatID: UUID) -> Bool {
        errorMessage = nil
        guard persistUpdating({ current in
            guard let boatIndex = current.firstIndex(where: { $0.id == boatID }) else {
                throw BoatLibraryStoreError.boatNotFound
            }
            guard let mediaIndex = current[boatIndex].media.firstIndex(where: { $0.id == media.id }) else {
                throw BoatLibraryStoreError.mediaNotFound
            }
            // L'éditeur de carte modifie la légende ; ne pas écraser le
            // dossier ou les métadonnées modifiés par une autre opération.
            current[boatIndex].media[mediaIndex].caption = media.caption
            current[boatIndex].updatedAt = Date()
        }) else { return false }
        noticeMessage = "Légende du média enregistrée."
        return true
    }

    @discardableResult
    func removeWorkMedia(mediaID: UUID, boatID: UUID, workID: UUID) -> Bool {
        errorMessage = nil
        noticeMessage = nil
        var removedMedia: BoatMedia?
        let now = Date()
        guard persistUpdating({ current in
            guard let boatIndex = current.firstIndex(where: { $0.id == boatID }) else {
                throw BoatLibraryStoreError.boatNotFound
            }
            guard let workIndex = current[boatIndex].works.firstIndex(where: { $0.id == workID }) else {
                throw BoatLibraryStoreError.workNotFound
            }
            for category in BoatWorkMediaCategory.allCases {
                if let mediaIndex = current[boatIndex].works[workIndex][category]
                    .firstIndex(where: { $0.id == mediaID }) {
                    removedMedia = current[boatIndex].works[workIndex][category][mediaIndex]
                    current[boatIndex].works[workIndex][category].remove(at: mediaIndex)
                    current[boatIndex].works[workIndex].updatedAt = now
                    current[boatIndex].updatedAt = now
                    return
                }
            }
            throw BoatLibraryStoreError.mediaNotFound
        }) else { return false }
        guard let media = removedMedia else { return false }
        do {
            try repository.removeWorkMedia(media, boatID: boatID, workID: workID)
        } catch {
            errorMessage = "Le fichier a été retiré du travail, mais sa copie n'a pas pu être effacée : \(error.localizedDescription)"
        }
        noticeMessage = "Fichier « \(media.fileName) » supprimé."
        return true
    }

    @discardableResult
    func updateWorkMedia(_ media: BoatMedia, boatID: UUID, workID: UUID) -> Bool {
        errorMessage = nil
        let now = Date()
        guard persistUpdating({ current in
            guard let boatIndex = current.firstIndex(where: { $0.id == boatID }) else {
                throw BoatLibraryStoreError.boatNotFound
            }
            guard let workIndex = current[boatIndex].works.firstIndex(where: { $0.id == workID }) else {
                throw BoatLibraryStoreError.workNotFound
            }
            for category in BoatWorkMediaCategory.allCases {
                if let mediaIndex = current[boatIndex].works[workIndex][category]
                    .firstIndex(where: { $0.id == media.id }) {
                    current[boatIndex].works[workIndex][category][mediaIndex].caption = media.caption
                    current[boatIndex].works[workIndex].updatedAt = now
                    current[boatIndex].updatedAt = now
                    return
                }
            }
            throw BoatLibraryStoreError.mediaNotFound
        }) else { return false }
        noticeMessage = "Légende du fichier enregistrée."
        return true
    }

    func mediaURL(for media: BoatMedia, boatID: UUID) -> URL {
        repository.mediaURL(for: media, boatID: boatID)
    }

    func workMediaURL(for media: BoatMedia, boatID: UUID, workID: UUID) -> URL {
        repository.workMediaURL(for: media, boatID: boatID, workID: workID)
    }

    private func workMediaLocation(
        mediaID: UUID,
        boatID: UUID,
        workID: UUID
    ) -> (boatIndex: Int, workIndex: Int, category: BoatWorkMediaCategory, mediaIndex: Int)? {
        guard let boatIndex = boats.firstIndex(where: { $0.id == boatID }),
              let workIndex = boats[boatIndex].works.firstIndex(where: { $0.id == workID }) else {
            return nil
        }
        for category in BoatWorkMediaCategory.allCases {
            if let mediaIndex = boats[boatIndex].works[workIndex][category]
                .firstIndex(where: { $0.id == mediaID }) {
                return (boatIndex, workIndex, category, mediaIndex)
            }
        }
        return nil
    }

    /// Commit synchrone d'une modification ciblée, relue sous le verrou du
    /// repository. Les opérations asynchrones utilisent directement `update`
    /// après leur copie, car leur propre garde est encore active à ce moment.
    private func persistUpdating(
        _ transform: (inout [BoatRecord]) throws -> Void
    ) -> Bool {
        guard !isFileOperationRunning else {
            errorMessage = "Attendez la fin de l'opération de fichiers en cours avant de modifier la base."
            return false
        }
        guard !isMigratingStorage else {
            errorMessage = "Attendez la fin du déplacement avant de modifier la base."
            return false
        }
        do {
            boats = try repository.update(transform)
            return true
        } catch {
            errorMessage = "Enregistrement impossible : \(error.localizedDescription)"
            return false
        }
    }

    /// Ancienne signature conservée pour ne pas supprimer de code sans
    /// confirmation. Aucun appelant ne l'utilise plus ; les modifications
    /// passent par `persistUpdating` et une transaction ciblée.
    private func persist(_ next: [BoatRecord]) -> Bool {
        persistUpdating { current in
            current = next
        }
    }
}
