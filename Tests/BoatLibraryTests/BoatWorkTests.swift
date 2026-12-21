import XCTest
import Foundation
@testable import BoatLibrary

final class BoatWorkTests: XCTestCase {
    private var root: URL!
    private var repository: BoatLibraryRepository!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoatWorkTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        repository = BoatLibraryRepository(directory: root.appendingPathComponent("Library", isDirectory: true))
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    func testChronologySortsNewestAndOldestFirst() {
        let oldDate = Date(timeIntervalSince1970: 1_600_000_000)
        let newDate = Date(timeIntervalSince1970: 1_700_000_000)
        let older = BoatWork(title: "Coque", date: oldDate, createdAt: oldDate)
        let newer = BoatWork(title: "Pont", date: newDate, createdAt: newDate)
        let works = [older, newer]

        XCTAssertEqual(
            BoatWorkChronology.sorted(works, order: .newestFirst).map(\.title),
            ["Pont", "Coque"]
        )
        XCTAssertEqual(
            BoatWorkChronology.sorted(works, order: .oldestFirst).map(\.title),
            ["Coque", "Pont"]
        )
    }

    func testBoatRecordDecodingWithoutWorksIsBackwardCompatible() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let original = BoatRecord(name: "Ancienne fiche", createdAt: date, updatedAt: date)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(original)
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return XCTFail("Objet JSON inattendu")
        }
        object.removeValue(forKey: "works")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let decoded = try decoder.decode(BoatRecord.self, from: legacyData)
        XCTAssertEqual(decoded.name, "Ancienne fiche")
        XCTAssertTrue(decoded.works.isEmpty)
        XCTAssertEqual(decoded.createdAt, date)
    }

    func testPackageVersionOneRemainsReadableAndFutureVersionIsRejected() throws {
        let package = root.appendingPathComponent("Package", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let manifestURL = package.appendingPathComponent("boat.json")
        var manifest = BoatPackageManifest(
            exportedAt: Date(timeIntervalSince1970: 1_700_000_000),
            boat: BoatRecord(name: "Version 1")
        )
        manifest.version = 1
        try BoatPackageFile.encoder().encode(manifest).write(to: manifestURL)
        XCTAssertEqual(try BoatPackageFile.readManifest(at: package).version, 1)

        manifest.version = BoatPackageManifest.currentVersion + 1
        try BoatPackageFile.encoder().encode(manifest).write(to: manifestURL)
        XCTAssertThrowsError(try BoatPackageFile.readManifest(at: package)) { error in
            guard case BoatPackageError.unsupportedVersion = error else {
                return XCTFail("Erreur inattendue : \(error)")
            }
        }
    }

    func testSearchIncludesWorkDescriptionsAndWorkFiles() {
        let photo = BoatMedia(
            kind: .photo,
            fileName: "pont-avant.jpg",
            storageName: "photo.jpg",
            caption: "État initial"
        )
        let work = BoatWork(
            title: "Réfection du pont",
            description: "Ponçage et vernissage",
            photos: [photo]
        )
        let boat = BoatRecord(name: "Bateau", works: [work])

        XCTAssertTrue(BoatSearch.matches(boat, query: "vernissage"))
        XCTAssertTrue(BoatSearch.matches(boat, query: "pont-avant"))
        XCTAssertTrue(BoatSearch.matches(boat, query: "", mediaKind: .photo))
    }

    func testDeletingOneWorkKeepsBoatAndOtherWorkFiles() throws {
        let boatID = UUID()
        let firstWorkID = UUID()
        let secondWorkID = UUID()
        let generalSource = root.appendingPathComponent("general.txt")
        let firstSource = root.appendingPathComponent("first.pdf")
        let secondSource = root.appendingPathComponent("second.jpg")
        try Data("general".utf8).write(to: generalSource)
        try Data("first".utf8).write(to: firstSource)
        try Data("second".utf8).write(to: secondSource)

        let general = try repository.importMedia(from: generalSource, boatID: boatID)
        let first = try repository.importWorkMedia(
            from: firstSource,
            boatID: boatID,
            workID: firstWorkID,
            kind: .plan
        )
        let second = try repository.importWorkMedia(
            from: secondSource,
            boatID: boatID,
            workID: secondWorkID,
            kind: .photo
        )
        let generalURL = repository.mediaURL(for: general, boatID: boatID)
        let firstURL = repository.workMediaURL(for: first, boatID: boatID, workID: firstWorkID)
        let secondURL = repository.workMediaURL(for: second, boatID: boatID, workID: secondWorkID)
        XCTAssertNotEqual(firstURL, secondURL)

        try repository.removeWorkMediaDirectory(boatID: boatID, workID: firstWorkID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: generalURL.path))
    }
}
