import XCTest
import Foundation
@testable import BoatLibrary

final class BoatMediaPackageTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoatMediaPackageTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func testFoldersSurviveFolderAndZIPExportsAndStandaloneHTML() throws {
        let sourceRepository = BoatLibraryRepository(
            directory: root.appendingPathComponent("Source", isDirectory: true)
        )
        let boatID = UUID()
        let folder = BoatMediaFolder(
            name: "Photos — Photogrammétrie",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let source = root.appendingPathComponent("coque.jpg")
        let content = Data("photo-organisee".utf8)
        try content.write(to: source)
        let media = try sourceRepository.importMedia(
            from: source,
            boatID: boatID,
            kind: .photo,
            folderID: folder.id
        )
        var boat = BoatRecord(id: boatID, name: "Bateau classé", media: [media])
        boat.mediaFolders = [folder]

        for format in [BoatPackageFormat.folder, .zip] {
            let destinationRepository = BoatLibraryRepository(
                directory: root.appendingPathComponent("Destination-\(format)", isDirectory: true)
            )
            let destination: URL
            switch format {
            case .folder:
                destination = root.appendingPathComponent("Export-\(format)", isDirectory: true)
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            case .zip:
                destination = root.appendingPathComponent("classe.zip")
            }

            let exportedURL = try BoatPackageExporter().export(
                boat: boat,
                repository: sourceRepository,
                to: destination,
                format: format
            )
            let packageRoot: URL
            if format == .folder {
                packageRoot = exportedURL
            } else {
                let extraction = root.appendingPathComponent("Extraction-\(UUID().uuidString)", isDirectory: true)
                try BoatPackageArchive.extractZip(source: exportedURL, destination: extraction)
                packageRoot = try BoatPackageFile.packageRoot(in: extraction)
            }

            let manifest = try BoatPackageFile.readManifest(at: packageRoot)
            XCTAssertEqual(manifest.boat.mediaFolders, [folder])
            XCTAssertEqual(manifest.boat.media[0].folderID, folder.id)
            XCTAssertTrue(manifest.boat.media[0].storageName.hasPrefix("media/"))
            XCTAssertGreaterThan(manifest.boat.media[0].storageName.split(separator: "/").count, 2)
            let exportedMedia = try BoatPackageFile.resolve(
                manifest.boat.media[0].storageName,
                in: packageRoot
            )
            XCTAssertEqual(try Data(contentsOf: exportedMedia), content)
            let html = try String(
                contentsOf: packageRoot.appendingPathComponent("index.html"),
                encoding: .utf8
            )
            XCTAssertTrue(html.contains(folder.name))

            let imported = try BoatPackageImporter().importPackage(
                from: exportedURL,
                repository: destinationRepository
            )
            XCTAssertEqual(imported.mediaFolders, [folder])
            XCTAssertEqual(imported.media.count, 1)
            XCTAssertEqual(imported.media[0].folderID, folder.id)
            XCTAssertEqual(
                try Data(contentsOf: destinationRepository.mediaURL(for: imported.media[0], boatID: imported.id)),
                content
            )
        }
    }

    func testImportRejectsMediaReferencingMissingFolder() throws {
        let sourceRepository = BoatLibraryRepository(
            directory: root.appendingPathComponent("Source", isDirectory: true)
        )
        let destinationRepository = BoatLibraryRepository(
            directory: root.appendingPathComponent("Destination", isDirectory: true)
        )
        let boatID = UUID()
        let source = root.appendingPathComponent("plan.pdf")
        try Data("plan".utf8).write(to: source)
        var media = try sourceRepository.importMedia(from: source, boatID: boatID, kind: .plan)
        media.folderID = UUID()
        var boat = BoatRecord(id: boatID, name: "Invalide", media: [media])
        boat.mediaFolders = [BoatMediaFolder(name: "Dossier valide")]
        let exportDirectory = root.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let package = try BoatPackageExporter().export(
            boat: boat,
            repository: sourceRepository,
            to: exportDirectory,
            format: .folder
        )
        let html = try String(
            contentsOf: package.appendingPathComponent("index.html"),
            encoding: .utf8
        )
        XCTAssertTrue(html.contains("plan.pdf"))
        XCTAssertTrue(html.contains("Sans dossier"))

        XCTAssertThrowsError(try BoatPackageImporter().importPackage(
            from: package,
            repository: destinationRepository
        )) { error in
            guard case BoatPackageError.invalidPackage = error else {
                return XCTFail("Erreur inattendue : \(error)")
            }
        }
    }
}
