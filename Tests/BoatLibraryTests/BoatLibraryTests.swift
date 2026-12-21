import XCTest
import Foundation
@testable import BoatLibrary

final class BoatSearchTests: XCTestCase {
    func testSearchIgnoresCaseAccentsAndRequiresEveryToken() {
        let boat = BoatRecord(
            name: "Pen Duick VI",
            boatType: "Voilier",
            builder: "Chantier de l'Abern",
            location: "Brest",
            description: "Coque en aluminium, restauration complète",
            tags: ["Régate", "Classique"]
        )

        XCTAssertTrue(BoatSearch.matches(boat, query: "pen regate"))
        XCTAssertTrue(BoatSearch.matches(boat, query: "COQUE aluminium"))
        XCTAssertTrue(BoatSearch.matches(boat, query: " abern "))
        XCTAssertFalse(BoatSearch.matches(boat, query: "pen absent"))
    }

    func testSearchIncludesMediaNamesCaptionsAndKindFilter() {
        let plan = BoatMedia(
            kind: .plan,
            fileName: "Formes générales.pdf",
            storageName: "plan.pdf",
            caption: "Échelle 1/20"
        )
        let boat = BoatRecord(name: "Sloop", media: [plan])

        XCTAssertTrue(BoatSearch.matches(boat, query: "generales"))
        XCTAssertTrue(BoatSearch.matches(boat, query: "echelle"))
        XCTAssertTrue(BoatSearch.matches(boat, query: "", mediaKind: .plan))
        XCTAssertFalse(BoatSearch.matches(boat, query: "", mediaKind: .video))
    }

    func testMediaDetectionSupportsExpectedFormatsAndOverrideCase() {
        XCTAssertEqual(BoatMediaKind.detecting(fileExtension: "HEIC"), .photo)
        XCTAssertEqual(BoatMediaKind.detecting(fileExtension: ".mov"), .video)
        XCTAssertEqual(BoatMediaKind.detecting(fileExtension: "usdz"), .model3d)
        XCTAssertEqual(BoatMediaKind.detecting(fileExtension: "DXF"), .plan)
        XCTAssertEqual(BoatMediaKind.detecting(fileExtension: "txt"), .other)
    }
}

final class BoatLibraryRepositoryTests: XCTestCase {
    private var temporaryDirectory: URL!
    private var repository: BoatLibraryRepository!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoatLibraryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        repository = BoatLibraryRepository(directory: temporaryDirectory)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
    }

    func testSaveAndLoadRoundTrip() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let media = BoatMedia(
            id: UUID(),
            kind: .photo,
            fileName: "coque.jpg",
            storageName: "photo.jpg",
            caption: "Tribord",
            byteSize: 128,
            createdAt: date
        )
        let boat = BoatRecord(
            name: "Beluga",
            boatType: "Voilier",
            year: 1978,
            lengthMeters: 9.5,
            description: "À restaurer",
            tags: ["bois"],
            media: [media],
            createdAt: date,
            updatedAt: date
        )

        try repository.save([boat])
        let loaded = try repository.load()

        XCTAssertEqual(loaded, [boat])
        XCTAssertTrue(FileManager.default.fileExists(atPath: repository.databaseURL.path))
    }

    func testImportCopiesFileWithoutModifyingSourceOrStoringAbsolutePath() throws {
        let source = temporaryDirectory.appendingPathComponent("coque.USDZ")
        let content = Data("modele".utf8)
        try content.write(to: source)
        let boatID = UUID()

        let media = try repository.importMedia(from: source, boatID: boatID)
        let copiedURL = repository.mediaURL(for: media, boatID: boatID)

        XCTAssertEqual(media.kind, .model3d)
        XCTAssertEqual(media.fileName, "coque.USDZ")
        XCTAssertEqual(media.byteSize, content.count)
        XCTAssertFalse(media.storageName.contains("/"))
        XCTAssertNotEqual(copiedURL, source)
        XCTAssertEqual(try Data(contentsOf: copiedURL), content)
        XCTAssertEqual(try Data(contentsOf: source), content)

        try repository.save([BoatRecord(id: boatID, name: "Test", media: [media])])
        let json = try String(contentsOf: repository.databaseURL, encoding: .utf8)
        XCTAssertFalse(json.contains(source.path))
        let loaded = try repository.load()
        XCTAssertEqual(loaded.first?.media.first?.id, media.id)
        XCTAssertEqual(loaded.first?.media.first?.storageName, media.storageName)
    }

    func testRemoveMediaAndBoatDirectory() throws {
        let source = temporaryDirectory.appendingPathComponent("photo.jpg")
        try Data("photo".utf8).write(to: source)
        let boatID = UUID()
        let media = try repository.importMedia(from: source, boatID: boatID, kind: .photo)
        let copiedURL = repository.mediaURL(for: media, boatID: boatID)

        try repository.removeMedia(media, boatID: boatID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copiedURL.path))

        let second = try repository.importMedia(from: source, boatID: boatID, kind: .photo)
        let boatDirectory = repository.mediaRootURL.appendingPathComponent(boatID.uuidString)
        XCTAssertTrue(FileManager.default.fileExists(atPath: repository.mediaURL(for: second, boatID: boatID).path))
        try repository.removeBoatMedia(boatID: boatID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: boatDirectory.path))
    }

    func testImportRejectsMissingSourceAndDirectory() throws {
        let boatID = UUID()
        let missing = temporaryDirectory.appendingPathComponent("absent.pdf")
        XCTAssertThrowsError(try repository.importMedia(from: missing, boatID: boatID)) { error in
            guard case BoatLibraryError.sourceNotFound = error else {
                return XCTFail("Erreur inattendue : \(error)")
            }
        }
        XCTAssertThrowsError(try repository.importMedia(from: temporaryDirectory, boatID: boatID)) { error in
            guard case BoatLibraryError.sourceIsDirectory = error else {
                return XCTFail("Erreur inattendue : \(error)")
            }
        }
    }
}
