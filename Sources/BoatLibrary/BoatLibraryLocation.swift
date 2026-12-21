import Foundation

public enum BoatLibraryLocationError: LocalizedError {
    case cannotReadPreference(String)
    case cannotSavePreference(String)

    public var errorDescription: String? {
        switch self {
        case .cannotReadPreference(let message):
            return "L'emplacement personnalisé est illisible : \(message)"
        case .cannotSavePreference(let message):
            return "Impossible de mémoriser le nouvel emplacement : \(message)"
        }
    }
}

/// Mémorise le dossier racine de la base dans un signet partagé par les deux
/// applications. Le fichier de préférence reste dans Application Support, même
/// lorsque la base elle-même est déplacée sur un autre volume.
public struct BoatLibraryLocationManager: Sendable {
    public let preferenceFileURL: URL

    public init(preferenceFileURL: URL? = nil) {
        self.preferenceFileURL = preferenceFileURL ?? Self.defaultPreferenceFileURL
    }

    public static var applicationSupportDirectory: URL {
        FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
    }

    /// Chemin historique conservé pour retrouver les bibliothèques existantes.
    public static var defaultDirectory: URL {
        applicationSupportDirectory
            .appendingPathComponent("Phototoplan", isDirectory: true)
            .appendingPathComponent("BoatLibrary", isDirectory: true)
    }

    private static var defaultPreferenceFileURL: URL {
        applicationSupportDirectory
            .appendingPathComponent("Phototoplan", isDirectory: true)
            .appendingPathComponent("BoatLibraryLocation.bookmark")
    }

    public func currentDirectory(fallback: URL? = nil) throws -> URL {
        let fallback = fallback ?? Self.defaultDirectory
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: preferenceFileURL.path) else {
            return fallback
        }
        do {
            let data = try Data(contentsOf: preferenceFileURL)
            var isStale = false
            let directory = try URL(
                resolvingBookmarkData: data,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            if isStale {
                try? saveDirectory(directory)
            }
            return directory
        } catch {
            throw BoatLibraryLocationError.cannotReadPreference(error.localizedDescription)
        }
    }

    public func saveDirectory(_ directory: URL) throws {
        let scoped = directory.startAccessingSecurityScopedResource()
        defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try directory.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            try FileManager.default.createDirectory(
                at: preferenceFileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try bookmark.write(to: preferenceFileURL, options: .atomic)
        } catch {
            throw BoatLibraryLocationError.cannotSavePreference(error.localizedDescription)
        }
    }
}
