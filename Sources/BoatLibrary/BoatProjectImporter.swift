import Foundation

/// Importe le dossier brut produit par `AppModel.saveProject` (projet.json,
/// images/, modele.usdz, maillage.obj, plans.dxf…), sans exiger le manifeste
/// d'un paquet .phototoplan. Il est utilisé par la bibliothèque autonome comme
/// par l'application complète.
public struct BoatProjectImporter {
    public init() {}

    /// Évite de transformer un dossier personnel quelconque en fiche : le
    /// marqueur projet et au moins un artefact connu sont obligatoires.
    public static func isProjectDirectory(at url: URL) -> Bool {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue,
              fileManager.fileExists(atPath: url.appendingPathComponent("projet.json").path)
        else { return false }
        let artifacts = [
            "images", "modele.usdz", "maillage.obj", "plans.dxf", "cotes.csv"
        ]
        return artifacts.contains {
            fileManager.fileExists(atPath: url.appendingPathComponent($0).path)
        }
    }

    /// Copie tous les fichiers réguliers du projet dans une nouvelle fiche.
    /// Les dossiers automatiques sont créés à la demande et les métadonnées de
    /// longueur/date sont lues lorsque le JSON les contient.
    public func importProject(
        from sourceURL: URL,
        repository: BoatLibraryRepository
    ) throws -> BoatRecord {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }
        guard Self.isProjectDirectory(at: sourceURL) else {
            throw BoatPackageError.invalidPackage(
                "le dossier ne contient pas un projet Photo2plan reconnaissable (projet.json et ses artefacts)."
            )
        }

        let fileManager = FileManager.default
        let metadata = readMetadata(at: sourceURL.appendingPathComponent("projet.json"))
        var boat = BoatRecord(
            name: sourceURL.lastPathComponent,
            lengthMeters: metadata?.lengthMeters,
            tags: ["photo2plan", "photogrammetrie"],
            createdAt: metadata?.createdAt ?? Date(),
            updatedAt: Date()
        )
        var folders: [BoatMediaFolder] = []
        var importedMedia: [BoatMedia] = []
        let rootPath = sourceURL.standardizedFileURL.resolvingSymlinksInPath().path

        do {
            guard let enumerator = fileManager.enumerator(
                at: sourceURL,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: []
            ) else {
                throw BoatPackageError.invalidPackage("le contenu du projet est illisible.")
            }
            for case let fileURL as URL in enumerator {
                let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                if values.isSymbolicLink == true {
                    throw BoatPackageError.unsafePath("les liens symboliques sont interdits dans un projet")
                }
                guard values.isRegularFile == true else { continue }
                let filePath = fileURL.standardizedFileURL.resolvingSymlinksInPath().path
                guard filePath.hasPrefix(rootPath + "/") else {
                    throw BoatPackageError.unsafePath(fileURL.lastPathComponent)
                }
                let relativePath = String(filePath.dropFirst(rootPath.count + 1))
                let classification = BoatMediaProjectClassifier.classify(relativePath: relativePath)
                let folderID = ensureFolderID(named: classification.folderName, in: &folders)
                let media = try repository.importMedia(
                    from: fileURL,
                    boatID: boat.id,
                    kind: classification.kind,
                    folderID: folderID
                )
                importedMedia.append(media)
            }
            guard !importedMedia.isEmpty else {
                throw BoatPackageError.invalidPackage("le projet ne contient aucun fichier à importer.")
            }
            boat.media = importedMedia
            boat.mediaFolders = folders
            return boat
        } catch {
            // L'identifiant est nouveau : ce nettoyage ne peut pas toucher une
            // fiche existante et évite les copies orphelines après un échec.
            try? repository.removeBoatMedia(boatID: boat.id)
            throw error
        }
    }

    private func ensureFolderID(
        named name: String,
        in folders: inout [BoatMediaFolder]
    ) -> UUID {
        BoatMediaFolderNaming.upsert(named: name, in: &folders)
    }

    private func readMetadata(at url: URL) -> (createdAt: Date?, lengthMeters: Double?)? {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let length = (object["boatLengthMeters"] as? NSNumber)?.doubleValue
        var createdAt: Date?
        if let dateString = object["createdAt"] as? String {
            let formatter = ISO8601DateFormatter()
            createdAt = formatter.date(from: dateString)
        }
        return (createdAt, length)
    }
}
