import XCTest
import Foundation
@testable import BoatLibrary

final class BoatPackageTests: XCTestCase {
    private var root: URL!
    private var sourceRepository: BoatLibraryRepository!
    private var destinationRepository: BoatLibraryRepository!
    private var exportDirectory: URL!
    private let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoatPackageTests-\(UUID().uuidString)", isDirectory: true)
        sourceRepository = BoatLibraryRepository(
            directory: root.appendingPathComponent("Source", isDirectory: true)
        )
        destinationRepository = BoatLibraryRepository(
            directory: root.appendingPathComponent("Destination", isDirectory: true)
        )
        exportDirectory = root.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    func testFolderExportIsStandaloneAndRoundTrips() throws {
        let boat = try makeBoat()
        let exporter = BoatPackageExporter()
        let packageURL = try exporter.export(
            boat: boat,
            repository: sourceRepository,
            to: exportDirectory,
            format: .folder
        )

        XCTAssertTrue(packageURL.lastPathComponent.hasSuffix(".phototoplan"))
        for name in ["index.html", "boat.json", "LISEZMOI.txt", "media"] {
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: packageURL.appendingPathComponent(name).path),
                "Élément absent : \(name)"
            )
        }
        let html = try String(
            contentsOf: packageURL.appendingPathComponent("index.html"),
            encoding: .utf8
        )
        XCTAssertTrue(html.contains("M &amp; &lt;B&gt;"))
        XCTAssertTrue(html.contains("Ligne &lt;2&gt; &amp; suite"))
        XCTAssertTrue(html.contains("<img"))
        XCTAssertTrue(html.contains("<video"))
        XCTAssertTrue(html.contains("Ouvrir le fichier"))
        XCTAssertFalse(html.contains("M & <B>"))
        XCTAssertFalse(html.contains("https://"))
        XCTAssertFalse(html.contains("http://"))

        let manifest = try BoatPackageFile.decoder().decode(
            BoatPackageManifest.self,
            from: Data(contentsOf: packageURL.appendingPathComponent("boat.json"))
        )
        XCTAssertEqual(manifest.format, BoatPackageManifest.formatIdentifier)
        XCTAssertEqual(manifest.version, BoatPackageManifest.currentVersion)
        XCTAssertEqual(manifest.boat.media.count, 4)
        XCTAssertTrue(manifest.boat.media.allSatisfy { $0.storageName.hasPrefix("media/") })
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(
                at: packageURL.appendingPathComponent("media"),
                includingPropertiesForKeys: nil
            ).count,
            4
        )

        let imported = try BoatPackageImporter().importPackage(
            from: packageURL,
            repository: destinationRepository
        )
        try assertSameUserData(imported: imported, original: boat)

        // Un second export ne remplace jamais le premier dossier.
        let secondURL = try exporter.export(
            boat: boat,
            repository: sourceRepository,
            to: exportDirectory,
            format: .folder
        )
        XCTAssertNotEqual(secondURL, packageURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: packageURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondURL.path))
    }

    func testZIPRoundTripPreservesEveryFieldAndMediaByte() throws {
        let boat = try makeBoat()
        let destination = exportDirectory.appendingPathComponent("bateau.zip")
        let exported = try BoatPackageExporter().export(
            boat: boat,
            repository: sourceRepository,
            to: destination,
            format: .zip
        )
        XCTAssertEqual(exported, destination)
        XCTAssertTrue(FileManager.default.fileExists(atPath: exported.path))

        let imported = try BoatPackageImporter().importPackage(
            from: exported,
            repository: destinationRepository
        )
        try assertSameUserData(imported: imported, original: boat)
    }

    func testZIPRoundTripWithLargeBinaryMedium() throws {
        let boatID = UUID()
        let content = Data((0..<2_000_000).map { UInt8(truncatingIfNeeded: $0) })
        let source = root.appendingPathComponent("grosse-video.mp4")
        try content.write(to: source)
        let media = try sourceRepository.importMedia(
            from: source,
            boatID: boatID,
            kind: .video,
            caption: "Gros fichier binaire"
        )
        let boat = BoatRecord(id: boatID, name: "Gros fichier", media: [media])
        let exported = try BoatPackageExporter().export(
            boat: boat,
            repository: sourceRepository,
            to: exportDirectory.appendingPathComponent("gros-fichier.zip"),
            format: .zip
        )

        let imported = try BoatPackageImporter().importPackage(
            from: exported,
            repository: destinationRepository
        )
        XCTAssertEqual(imported.media.count, 1)
        XCTAssertEqual(imported.media[0].byteSize, content.count)
        let importedData = try Data(
            contentsOf: destinationRepository.mediaURL(
                for: imported.media[0],
                boatID: imported.id
            )
        )
        XCTAssertEqual(importedData, content)
    }

    func testImportRejectsParentPathBeforeCopyingAnything() throws {
        let boat = try makeBoat()
        let packageURL = try BoatPackageExporter().export(
            boat: boat,
            repository: sourceRepository,
            to: exportDirectory,
            format: .folder
        )
        let manifestURL = packageURL.appendingPathComponent("boat.json")
        var manifest = try BoatPackageFile.decoder().decode(
            BoatPackageManifest.self,
            from: Data(contentsOf: manifestURL)
        )
        manifest.boat.media[0].storageName = "../secret.jpg"
        try BoatPackageFile.encoder().encode(manifest).write(to: manifestURL)

        XCTAssertThrowsError(
            try BoatPackageImporter().importPackage(
                from: packageURL,
                repository: destinationRepository
            )
        ) { error in
            guard case BoatPackageError.unsafePath = error else {
                return XCTFail("Erreur inattendue : \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destinationRepository.mediaRootURL.path))
    }

    func testExportFailsInsteadOfOmittingAMissingMedium() throws {
        let boat = try makeBoat()
        let missing = boat.media[0]
        try sourceRepository.removeMedia(missing, boatID: boat.id)
        let destination = exportDirectory.appendingPathComponent("incomplet.zip")

        XCTAssertThrowsError(
            try BoatPackageExporter().export(
                boat: boat,
                repository: sourceRepository,
                to: destination,
                format: .zip
            )
        ) { error in
            guard case BoatPackageError.mediaNotFound = error else {
                return XCTFail("Erreur inattendue : \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testPackageRoundTripIncludesChronologicalWorksAndTheirFiles() throws {
        let boatID = UUID()
        let olderID = UUID()
        let newerID = UUID()
        let oldDate = Date(timeIntervalSince1970: 1_600_000_000)
        let newDate = Date(timeIntervalSince1970: 1_700_000_000)
        let oldPhoto = try makeWorkMedia(
            named: "coque-avant.jpg",
            kind: .photo,
            caption: "Avant travaux",
            boatID: boatID,
            workID: olderID
        )
        let oldQuote = try makeWorkMedia(
            named: "devis-coque.pdf",
            kind: .plan,
            caption: "Devis coque",
            boatID: boatID,
            workID: olderID
        )
        let newPhoto = try makeWorkMedia(
            named: "pont-apres.jpg",
            kind: .photo,
            caption: "Après vernissage",
            boatID: boatID,
            workID: newerID
        )
        let firstQuote = try makeWorkMedia(
            named: "devis-pont-A.pdf",
            kind: .plan,
            caption: "Devis A",
            boatID: boatID,
            workID: newerID
        )
        let secondQuote = try makeWorkMedia(
            named: "devis-pont-B.pdf",
            kind: .plan,
            caption: "Devis B",
            boatID: boatID,
            workID: newerID
        )
        let older = BoatWork(
            id: olderID,
            title: "Restauration coque",
            date: oldDate,
            description: "Sablage et réparation",
            photos: [oldPhoto],
            quotes: [oldQuote],
            createdAt: oldDate,
            updatedAt: oldDate
        )
        let newer = BoatWork(
            id: newerID,
            title: "Réfection pont",
            date: newDate,
            description: "Vernissage complet",
            photos: [newPhoto],
            quotes: [firstQuote, secondQuote],
            createdAt: newDate,
            updatedAt: newDate
        )
        let boat = BoatRecord(
            id: boatID,
            name: "Bateau travaux",
            works: [older, newer],
            createdAt: fixedDate,
            updatedAt: fixedDate
        )

        let exported = try BoatPackageExporter().export(
            boat: boat,
            repository: sourceRepository,
            to: exportDirectory.appendingPathComponent("travaux.zip"),
            format: .zip
        )
        let imported = try BoatPackageImporter().importPackage(
            from: exported,
            repository: destinationRepository
        )

        XCTAssertNotEqual(imported.id, boat.id)
        XCTAssertEqual(imported.works.count, 2)
        for (importedWork, originalWork) in zip(imported.works, boat.works) {
            XCTAssertEqual(importedWork.id, originalWork.id)
            XCTAssertEqual(importedWork.title, originalWork.title)
            XCTAssertEqual(importedWork.date, originalWork.date)
            XCTAssertEqual(importedWork.description, originalWork.description)
            XCTAssertEqual(importedWork.createdAt, originalWork.createdAt)
            XCTAssertEqual(importedWork.updatedAt, originalWork.updatedAt)
            for category in BoatWorkMediaCategory.allCases {
                let importedFiles = importedWork[category]
                let originalFiles = originalWork[category]
                XCTAssertEqual(importedFiles.count, originalFiles.count)
                for (importedFile, originalFile) in zip(importedFiles, originalFiles) {
                    XCTAssertEqual(importedFile.id, originalFile.id)
                    XCTAssertEqual(importedFile.kind, originalFile.kind)
                    XCTAssertEqual(importedFile.fileName, originalFile.fileName)
                    XCTAssertEqual(importedFile.caption, originalFile.caption)
                    XCTAssertEqual(importedFile.createdAt, originalFile.createdAt)
                    XCTAssertEqual(importedFile.byteSize, originalFile.byteSize)
                    let importedData = try Data(
                        contentsOf: destinationRepository.workMediaURL(
                            for: importedFile,
                            boatID: imported.id,
                            workID: importedWork.id
                        )
                    )
                    let originalData = try Data(
                        contentsOf: sourceRepository.workMediaURL(
                            for: originalFile,
                            boatID: boat.id,
                            workID: originalWork.id
                        )
                    )
                    XCTAssertEqual(importedData, originalData)
                }
            }
        }
        XCTAssertEqual(imported.works[1].quotes.count, 2)

        let folder = try BoatPackageExporter().export(
            boat: boat,
            repository: sourceRepository,
            to: exportDirectory,
            format: .folder
        )
        let html = try String(
            contentsOf: folder.appendingPathComponent("index.html"),
            encoding: .utf8
        )
        XCTAssertTrue(html.contains("Vernissage complet"))
        XCTAssertTrue(html.contains("devis-pont-B.pdf"))
        XCTAssertTrue(html.contains("works/\(newerID.uuidString)/quotes/"))
        let newerRange = try XCTUnwrap(html.range(of: "Réfection pont"))
        let olderRange = try XCTUnwrap(html.range(of: "Restauration coque"))
        XCTAssertLessThan(newerRange.lowerBound, olderRange.lowerBound)
    }

    // MARK: - Fixtures et comparaisons

    private func makeBoat() throws -> BoatRecord {
        let boatID = UUID()
        let fixtures: [(name: String, kind: BoatMediaKind, caption: String, content: String)] = [
            ("coque tribord.jpg", .photo, "Vue de tribord", "photo"),
            ("video pont.mp4", .video, "Tour du bateau", "video"),
            ("coque.usdz", .model3d, "Modèle complet", "model"),
            ("plan & formes.pdf", .plan, "Plan <général>", "plan")
        ]
        var media: [BoatMedia] = []
        for fixture in fixtures {
            let source = root.appendingPathComponent(fixture.name)
            try Data(fixture.content.utf8).write(to: source)
            var item = try sourceRepository.importMedia(
                from: source,
                boatID: boatID,
                kind: fixture.kind,
                caption: fixture.caption
            )
            item.createdAt = fixedDate
            media.append(item)
        }
        return BoatRecord(
            id: boatID,
            name: "M & <B> \"Été\"",
            boatType: "Voilier",
            builder: "Chantier & fils",
            year: 1973,
            lengthMeters: 12.5,
            location: "Brest",
            description: "Ligne 1\nLigne <2> & suite",
            tags: ["Régate", "Bois"],
            media: media,
            createdAt: fixedDate,
            updatedAt: fixedDate
        )
    }

    private func makeWorkMedia(
        named name: String,
        kind: BoatMediaKind,
        caption: String,
        boatID: UUID,
        workID: UUID
    ) throws -> BoatMedia {
        let source = root.appendingPathComponent(name)
        try Data(name.utf8).write(to: source)
        var media = try sourceRepository.importWorkMedia(
            from: source,
            boatID: boatID,
            workID: workID,
            kind: kind,
            caption: caption
        )
        media.createdAt = fixedDate
        return media
    }

    private func assertSameUserData(imported: BoatRecord, original: BoatRecord) throws {
        XCTAssertNotEqual(imported.id, original.id)
        XCTAssertEqual(imported.name, original.name)
        XCTAssertEqual(imported.boatType, original.boatType)
        XCTAssertEqual(imported.builder, original.builder)
        XCTAssertEqual(imported.year, original.year)
        XCTAssertEqual(imported.lengthMeters, original.lengthMeters)
        XCTAssertEqual(imported.location, original.location)
        XCTAssertEqual(imported.description, original.description)
        XCTAssertEqual(imported.tags, original.tags)
        XCTAssertEqual(imported.createdAt, original.createdAt)
        XCTAssertEqual(imported.updatedAt, original.updatedAt)
        XCTAssertEqual(imported.media.count, original.media.count)

        for (importedMedia, originalMedia) in zip(imported.media, original.media) {
            XCTAssertEqual(importedMedia.id, originalMedia.id)
            XCTAssertEqual(importedMedia.kind, originalMedia.kind)
            XCTAssertEqual(importedMedia.fileName, originalMedia.fileName)
            XCTAssertEqual(importedMedia.caption, originalMedia.caption)
            XCTAssertEqual(importedMedia.createdAt, originalMedia.createdAt)
            XCTAssertEqual(importedMedia.byteSize, originalMedia.byteSize)
            let importedURL = destinationRepository.mediaURL(
                for: importedMedia,
                boatID: imported.id
            )
            let originalURL = sourceRepository.mediaURL(
                for: originalMedia,
                boatID: original.id
            )
            XCTAssertNotEqual(importedURL, originalURL)
            let importedData = try Data(contentsOf: importedURL)
            let originalData = try Data(contentsOf: originalURL)
            XCTAssertEqual(importedData, originalData)
        }
    }
}
