import Foundation

public enum BoatPackageFormat: String, Sendable {
    case zip
    case folder
}

/// Manifeste portable d'une fiche. Les `storageName` des médias sont des
/// chemins relatifs au dossier du paquet, jamais des chemins absolus.
public struct BoatPackageManifest: Codable, Sendable {
    public static let formatIdentifier = "org.phototoplan.boat-package"
    public static let currentVersion = 2

    public var format: String
    public var version: Int
    public var exportedAt: Date
    public var boat: BoatRecord

    public init(exportedAt: Date, boat: BoatRecord) {
        self.format = Self.formatIdentifier
        self.version = Self.currentVersion
        self.exportedAt = exportedAt
        self.boat = boat
    }
}

public enum BoatPackageError: LocalizedError {
    case invalidPackage(String)
    case unsupportedVersion(Int)
    case mediaNotFound(String)
    case unsafePath(String)
    case archiveFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPackage(let message):
            return "Paquet invalide : \(message)"
        case .unsupportedVersion(let version):
            return "Ce paquet utilise une version non prise en charge (\(version))."
        case .mediaNotFound(let name):
            return "Le média « \(name) » est introuvable ; l'opération est annulée."
        case .unsafePath(let path):
            return "Chemin refusé dans le paquet : \(path)"
        case .archiveFailed(let message):
            return "Erreur d'archivage : \(message)"
        }
    }
}

enum BoatPackageFile {
    static let manifestName = "boat.json"
    static let mediaDirectory = "media"
    static let worksDirectory = "works"

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    static func packageBaseName(for boat: BoatRecord) -> String {
        let folded = boat.name.folding(
            options: [.diacriticInsensitive, .caseInsensitive],
            locale: Locale(identifier: "fr_FR")
        )
        var slug = ""
        var previousWasSeparator = false
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                slug.unicodeScalars.append(scalar)
                previousWasSeparator = false
            } else if !previousWasSeparator {
                slug.append("-")
                previousWasSeparator = true
            }
        }
        let trimmed = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "Bateau" : trimmed
    }

    static func packageName(for boat: BoatRecord) -> String {
        "\(packageBaseName(for: boat)).phototoplan"
    }

    static func safeMediaPath(
        for media: BoatMedia,
        index: Int,
        folder: BoatMediaFolder? = nil
    ) -> String {
        let fileName = "\(index + 1)-\(safeFileName(for: media))"
        guard let folder else { return "\(mediaDirectory)/\(fileName)" }
        // Le suffixe d'identifiant évite les collisions entre deux dossiers
        // dont les noms nettoyés seraient identiques dans une archive.
        let folderName = "\(safeFolderName(for: folder))-\(folder.id.uuidString.prefix(8))"
        return "\(mediaDirectory)/\(folderName)/\(fileName)"
    }

    private static func safeFolderName(for folder: BoatMediaFolder) -> String {
        let invalid = CharacterSet.controlCharacters.union(
            CharacterSet(charactersIn: "<>:\\\\\"/\\|?*")
        )
        let cleaned = folder.name
            .components(separatedBy: invalid)
            .joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "dossier" : cleaned
    }

    static func safeWorkMediaPath(
        for media: BoatMedia,
        workID: UUID,
        category: BoatWorkMediaCategory,
        index: Int
    ) -> String {
        "\(worksDirectory)/\(workID.uuidString)/\(category.rawValue)/\(index + 1)-\(safeFileName(for: media))"
    }

    private static func safeFileName(for media: BoatMedia) -> String {
        let invalid = CharacterSet.controlCharacters.union(
            CharacterSet(charactersIn: "<>:\\\"/\\|?*")
        )
        let cleaned = media.fileName
            .components(separatedBy: invalid)
            .joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "fichier" : cleaned
    }

    /// Valide un chemin relatif portable et refuse toute sortie du paquet.
    static func validatedComponents(_ path: String) throws -> [String] {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else {
            throw BoatPackageError.unsafePath(path)
        }
        let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw BoatPackageError.unsafePath(path)
        }
        return components
    }

    static func resolve(_ relativePath: String, in root: URL) throws -> URL {
        let components = try validatedComponents(relativePath)
        var candidate = root
        for component in components {
            candidate.appendPathComponent(component)
        }
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let resolvedCandidate = candidate.standardizedFileURL.resolvingSymlinksInPath()
        let rootPath = resolvedRoot.path == "/" ? "/" : resolvedRoot.path + "/"
        guard resolvedCandidate.path.hasPrefix(rootPath) else {
            throw BoatPackageError.unsafePath(relativePath)
        }
        return resolvedCandidate
    }

    static func readManifest(at packageRoot: URL) throws -> BoatPackageManifest {
        let url = packageRoot.appendingPathComponent(manifestName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw BoatPackageError.invalidPackage("le fichier \(manifestName) est absent.")
        }
        let manifest: BoatPackageManifest
        do {
            manifest = try decoder().decode(
                BoatPackageManifest.self,
                from: Data(contentsOf: url)
            )
        } catch {
            throw BoatPackageError.invalidPackage("le manifeste JSON est illisible (\(error.localizedDescription)).")
        }
        guard manifest.format == BoatPackageManifest.formatIdentifier else {
            throw BoatPackageError.invalidPackage("le format du manifeste est inconnu.")
        }
        guard (1...BoatPackageManifest.currentVersion).contains(manifest.version) else {
            throw BoatPackageError.unsupportedVersion(manifest.version)
        }
        guard !manifest.boat.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BoatPackageError.invalidPackage("le nom du bateau est vide.")
        }
        return manifest
    }

    /// Accepte aussi bien le dossier `.phototoplan` que son dossier parent ou
    /// un ZIP contenant un unique dossier racine.
    static func packageRoot(in directory: URL) throws -> URL {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: directory.appendingPathComponent(manifestName).path) {
            return directory
        }
        let children = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        let candidates = children.filter { child in
            guard let values = try? child.resourceValues(forKeys: [.isDirectoryKey]),
                  values.isDirectory == true else { return false }
            return fileManager.fileExists(atPath: child.appendingPathComponent(manifestName).path)
        }
        guard candidates.count == 1 else {
            throw BoatPackageError.invalidPackage(
                "un seul dossier contenant \(manifestName) est attendu à la racine."
            )
        }
        return candidates[0]
    }
}

enum BoatPackageArchive {
    @discardableResult
    private static func runProcess(
        _ executable: URL,
        arguments: [String],
        currentDirectory: URL? = nil
    ) throws -> String {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        do {
            try process.run()
        } catch {
            throw BoatPackageError.archiveFailed(error.localizedDescription)
        }
        // Ferme stdin pour qu'un ZIP chiffré échoue au lieu d'attendre un mot de passe.
        input.fileHandleForWriting.closeFile()
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let outputText = String(data: outputData, encoding: .utf8) ?? ""
        let errorText = String(data: errorData, encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            let message = errorText.trimmingCharacters(in: .whitespacesAndNewlines)
            throw BoatPackageError.archiveFailed(message.isEmpty ? "code \(process.terminationStatus)" : message)
        }
        return outputText
    }

    static func createZip(packageDirectory: URL, destination: URL) throws {
        let fileManager = FileManager.default
        let parent = destination.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: destination.path) {
            var isDirectory: ObjCBool = false
            fileManager.fileExists(atPath: destination.path, isDirectory: &isDirectory)
            guard !isDirectory.boolValue else {
                throw BoatPackageError.invalidPackage("la destination ZIP est un dossier.")
            }
        }
        let temporary = parent.appendingPathComponent(
            ".\(destination.lastPathComponent).\(UUID().uuidString).tmp"
        )
        defer { try? fileManager.removeItem(at: temporary) }
        try runProcess(
            URL(fileURLWithPath: "/usr/bin/zip"),
            arguments: [
                "-q", "-r", "-X", temporary.path, packageDirectory.lastPathComponent
            ],
            currentDirectory: packageDirectory.deletingLastPathComponent()
        )
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: temporary, to: destination)
    }

    static func extractZip(source: URL, destination: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        let unzip = URL(fileURLWithPath: "/usr/bin/unzip")
        let listing = try runProcess(unzip, arguments: ["-Z", "-1", source.path])
        for entry in listing.split(separator: "\n").map(String.init) {
            let path = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { continue }
            // Les entrées de dossier peuvent se terminer par `/`.
            let normalized = path.hasSuffix("/") ? String(path.dropLast()) : path
            _ = try BoatPackageFile.validatedComponents(normalized)
        }
        let longListing = try runProcess(unzip, arguments: ["-Z", "-l", source.path])
        if longListing.split(separator: "\n").contains(where: { $0.first == "l" }) {
            throw BoatPackageError.unsafePath("les liens symboliques sont interdits dans un ZIP")
        }
        try runProcess(
            unzip,
            arguments: ["-qq", source.path, "-d", destination.path]
        )
    }
}
