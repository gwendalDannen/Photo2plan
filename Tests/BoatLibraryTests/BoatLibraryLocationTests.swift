import XCTest
import Foundation
@testable import BoatLibrary

final class BoatLibraryLocationTests: XCTestCase {
    private var root: URL!
    private let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoatLibraryLocationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    func testLocationPreferenceRoundTripAndFallback() throws {
        let preference = root.appendingPathComponent("Preferences/location.bookmark")
        let manager = BoatLibraryLocationManager(preferenceFileURL: preference)
        let fallback = root.appendingPathComponent("Fallback", isDirectory: true)
        try FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)

        XCTAssertEqual(
            try manager.currentDirectory(fallback: fallback).standardizedFileURL,
            fallback.standardizedFileURL
        )

        let custom = root.appendingPathComponent("Disque externe/Mes bateaux", isDirectory: true)
        try FileManager.default.createDirectory(at: custom, withIntermediateDirectories: true)
        try manager.saveDirectory(custom)
        let resolved = try manager.currentDirectory(fallback: fallback)

        XCTAssertEqual(
            resolved.resolvingSymlinksInPath().standardizedFileURL,
            custom.resolvingSymlinksInPath().standardizedFileURL
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: preference.path))
    }

    func testCorruptedPreferenceIsReported() throws {
        let preference = root.appendingPathComponent("location.bookmark")
        try Data("invalide".utf8).write(to: preference)
        let manager = BoatLibraryLocationManager(preferenceFileURL: preference)

        XCTAssertThrowsError(try manager.currentDirectory(fallback: root)) { error in
            guard case BoatLibraryLocationError.cannotReadPreference = error else {
                return XCTFail("Erreur inattendue : \(error)")
            }
        }
    }

    func testMigrationCopiesCompleteDatabaseAndPreservesSource() throws {
        let sourceDirectory = root.appendingPathComponent("Source", isDirectory: true)
        let sourceRepository = BoatLibraryRepository(directory: sourceDirectory)
        let destinationParent = root.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationParent, withIntermediateDirectories: true)
        let boatID = UUID()
        let workID = UUID()

        let generalSource = root.appendingPathComponent("general.jpg")
        let quoteSource = root.appendingPathComponent("devis.pdf")
        try Data("general".utf8).write(to: generalSource)
        try Data("devis".utf8).write(to: quoteSource)
        var general = try sourceRepository.importMedia(
            from: generalSource,
            boatID: boatID,
            kind: .photo,
            caption: "Coque"
        )
        general.createdAt = fixedDate
        var quote = try sourceRepository.importWorkMedia(
            from: quoteSource,
            boatID: boatID,
            workID: workID,
            kind: .plan,
            caption: "Devis carénage"
        )
        quote.createdAt = fixedDate
        let work = BoatWork(
            id: workID,
            title: "Carénage",
            date: fixedDate,
            description: "Travaux sur la coque",
            quotes: [quote],
            createdAt: fixedDate,
            updatedAt: fixedDate
        )
        let boat = BoatRecord(
            id: boatID,
            name: "Bateau test",
            media: [general],
            works: [work],
            createdAt: fixedDate,
            updatedAt: fixedDate
        )
        try sourceRepository.save([boat])

        let result = try BoatLibraryStorageMigrator().migrate(
            sourceDirectory: sourceDirectory,
            destinationParent: destinationParent
        )
        let expectedDestination = BoatLibraryStorageMigrator.destinationDirectory(in: destinationParent)
        XCTAssertEqual(result.directory.standardizedFileURL, expectedDestination.standardizedFileURL)
        XCTAssertEqual(result.boats, [boat])

        let destinationRepository = BoatLibraryRepository(directory: result.directory)
        XCTAssertEqual(try destinationRepository.load(), [boat])
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceRepository.databaseURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destinationRepository.databaseURL.path))

        let sourceGeneralURL = sourceRepository.mediaURL(for: general, boatID: boatID)
        let destinationGeneralURL = destinationRepository.mediaURL(for: general, boatID: boatID)
        XCTAssertEqual(try Data(contentsOf: sourceGeneralURL), try Data(contentsOf: destinationGeneralURL))
        let sourceQuoteURL = sourceRepository.workMediaURL(for: quote, boatID: boatID, workID: workID)
        let destinationQuoteURL = destinationRepository.workMediaURL(for: quote, boatID: boatID, workID: workID)
        XCTAssertEqual(try Data(contentsOf: sourceQuoteURL), try Data(contentsOf: destinationQuoteURL))
    }

    func testMigrationRefusesToOverwriteNonEmptyDestination() throws {
        let sourceDirectory = root.appendingPathComponent("Source", isDirectory: true)
        let sourceRepository = BoatLibraryRepository(directory: sourceDirectory)
        try sourceRepository.save([])
        let destinationParent = root.appendingPathComponent("Destination", isDirectory: true)
        let destination = BoatLibraryStorageMigrator.destinationDirectory(in: destinationParent)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let keptFile = destination.appendingPathComponent("keep.txt")
        try Data("conserver".utf8).write(to: keptFile)

        XCTAssertThrowsError(
            try BoatLibraryStorageMigrator().migrate(
                sourceDirectory: sourceDirectory,
                destinationParent: destinationParent
            )
        ) { error in
            guard case BoatLibraryStorageError.destinationNotEmpty = error else {
                return XCTFail("Erreur inattendue : \(error)")
            }
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: keptFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceRepository.databaseURL.path))
    }

    func testMigrationFailsWhenMediaIsMissingWithoutCreatingDestination() throws {
        let sourceDirectory = root.appendingPathComponent("Source", isDirectory: true)
        let sourceRepository = BoatLibraryRepository(directory: sourceDirectory)
        let destinationParent = root.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationParent, withIntermediateDirectories: true)
        let boatID = UUID()
        let source = root.appendingPathComponent("photo.jpg")
        try Data("photo".utf8).write(to: source)
        var media = try sourceRepository.importMedia(from: source, boatID: boatID, kind: .photo)
        media.createdAt = fixedDate
        let boat = BoatRecord(
            id: boatID,
            name: "Média absent",
            media: [media],
            createdAt: fixedDate,
            updatedAt: fixedDate
        )
        try sourceRepository.save([boat])
        try sourceRepository.removeMedia(media, boatID: boatID)

        XCTAssertThrowsError(
            try BoatLibraryStorageMigrator().migrate(
                sourceDirectory: sourceDirectory,
                destinationParent: destinationParent
            )
        ) { error in
            guard case BoatLibraryStorageError.mediaNotFound = error else {
                return XCTFail("Erreur inattendue : \(error)")
            }
        }
        let destination = BoatLibraryStorageMigrator.destinationDirectory(in: destinationParent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testEmptySourceCreatesValidEmptyDatabase() throws {
        let sourceDirectory = root.appendingPathComponent("Source vide", isDirectory: true)
        let destinationParent = root.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destinationParent, withIntermediateDirectories: true)

        let result = try BoatLibraryStorageMigrator().migrate(
            sourceDirectory: sourceDirectory,
            destinationParent: destinationParent
        )
        XCTAssertTrue(result.boats.isEmpty)
        let repository = BoatLibraryRepository(directory: result.directory)
        XCTAssertTrue(try repository.load().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: repository.databaseURL.path))
    }
}
