import Foundation

public struct BoatPackageImporter {
    public init() {}

    private struct ValidatedWorkMedia {
        let workID: UUID
        let category: BoatWorkMediaCategory
        let media: BoatMedia
        let source: URL
    }

    /// Lit un dossier `.phototoplan`, son dossier parent ou un ZIP exporté par
    /// Photo2plan. La fiche retournée a un nouvel ID ; l'index reste à enregistrer
    /// par l'appelant afin de garantir une transaction avec la base existante.
    public func importPackage(
        from sourceURL: URL,
        repository: BoatLibraryRepository
    ) throws -> BoatRecord {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory) else {
            throw BoatPackageError.invalidPackage("la source est introuvable.")
        }
        let staging = fileManager.temporaryDirectory.appendingPathComponent(
            "Photo2planImport-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }

        let packageRoot: URL
        if isDirectory.boolValue {
            packageRoot = try BoatPackageFile.packageRoot(in: sourceURL)
        } else {
            guard sourceURL.pathExtension.lowercased() == "zip" else {
                throw BoatPackageError.invalidPackage("choisissez un ZIP ou un dossier .phototoplan.")
            }
            let extraction = staging.appendingPathComponent("Contenu", isDirectory: true)
            try BoatPackageArchive.extractZip(source: sourceURL, destination: extraction)
            packageRoot = try BoatPackageFile.packageRoot(in: extraction)
        }

        let manifest = try BoatPackageFile.readManifest(at: packageRoot)
        var importedBoat = manifest.boat
        importedBoat.id = UUID()
        importedBoat.media = []
        importedBoat.works = manifest.boat.works.map { work in
            var importedWork = work
            importedWork.photos = []
            importedWork.quotes = []
            importedWork.documents = []
            return importedWork
        }

        // Tout est validé avant la première copie : chemins, unicité, présence,
        // type de fichier et absence de liens symboliques.
        var validatedMedia: [(media: BoatMedia, source: URL)] = []
        var validatedWorkMedia: [ValidatedWorkMedia] = []
        var mediaIDs = Set<UUID>()
        var workIDs = Set<UUID>()
        var paths = Set<String>()
        var folderIDs = Set<UUID>()
        for folder in manifest.boat.mediaFolders {
            guard folderIDs.insert(folder.id).inserted else {
                throw BoatPackageError.invalidPackage("deux dossiers partagent le même identifiant.")
            }
            guard !folder.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw BoatPackageError.invalidPackage("un dossier a un nom vide.")
            }
        }

        for media in manifest.boat.media {
            guard mediaIDs.insert(media.id).inserted else {
                throw BoatPackageError.invalidPackage("deux médias partagent le même identifiant.")
            }
            guard paths.insert(media.storageName).inserted else {
                throw BoatPackageError.invalidPackage("deux médias utilisent le même chemin.")
            }
            if let folderID = media.folderID {
                guard folderIDs.contains(folderID) else {
                    throw BoatPackageError.invalidPackage("le dossier associé à un média est introuvable.")
                }
            }
            let components = try BoatPackageFile.validatedComponents(media.storageName)
            guard components.count >= 2, components.first == BoatPackageFile.mediaDirectory else {
                throw BoatPackageError.unsafePath(media.storageName)
            }
            let mediaURL = try BoatPackageFile.resolve(media.storageName, in: packageRoot)
            try validateRegularFile(at: mediaURL, media: media)
            validatedMedia.append((media, mediaURL))
        }

        for work in manifest.boat.works {
            guard workIDs.insert(work.id).inserted else {
                throw BoatPackageError.invalidPackage("deux travaux partagent le même identifiant.")
            }
            var workMediaIDs = Set<UUID>()
            for category in BoatWorkMediaCategory.allCases {
                for media in work[category] {
                    guard workMediaIDs.insert(media.id).inserted else {
                        throw BoatPackageError.invalidPackage("deux fichiers du travail « \(work.title) » partagent le même identifiant.")
                    }
                    guard paths.insert(media.storageName).inserted else {
                        throw BoatPackageError.invalidPackage("deux fichiers utilisent le même chemin.")
                    }
                    let components = try BoatPackageFile.validatedComponents(media.storageName)
                    guard components.count >= 4,
                          components[0] == BoatPackageFile.worksDirectory,
                          components[1] == work.id.uuidString,
                          components[2] == category.rawValue else {
                        throw BoatPackageError.unsafePath(media.storageName)
                    }
                    let mediaURL = try BoatPackageFile.resolve(media.storageName, in: packageRoot)
                    try validateRegularFile(at: mediaURL, media: media)
                    validatedWorkMedia.append(
                        ValidatedWorkMedia(
                            workID: work.id,
                            category: category,
                            media: media,
                            source: mediaURL
                        )
                    )
                }
            }
        }

        do {
            for item in validatedMedia {
                let copied = try repository.importPackageMedia(
                    item.media,
                    from: item.source,
                    boatID: importedBoat.id
                )
                importedBoat.media.append(copied)
            }
            for item in validatedWorkMedia {
                guard let workIndex = importedBoat.works.firstIndex(where: { $0.id == item.workID }) else {
                    throw BoatPackageError.invalidPackage("le travail associé à un fichier est introuvable.")
                }
                let copied = try repository.importPackageWorkMedia(
                    item.media,
                    from: item.source,
                    boatID: importedBoat.id,
                    workID: item.workID
                )
                importedBoat.works[workIndex][item.category].append(copied)
            }
        } catch {
            try? repository.removeBoatMedia(boatID: importedBoat.id)
            throw error
        }
        return importedBoat
    }

    private func validateRegularFile(at url: URL, media: BoatMedia) throws {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            throw BoatPackageError.mediaNotFound(media.fileName)
        }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw BoatPackageError.invalidPackage("le média « \(media.fileName) » n'est pas un fichier régulier.")
        }
    }
}
