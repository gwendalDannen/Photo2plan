import XCTest
import Foundation
@testable import BoatLibrary
@testable import BoatLibraryUI

final class BoatMediaStoreTests: XCTestCase {
    @MainActor
    func testFolderCreateMoveRenameDeleteKeepsMediaAndPersists() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoatMediaStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = BoatLibraryRepository(directory: root)
        let boatID = UUID()
        try repository.save([BoatRecord(id: boatID, name: "Bateau")])
        let store = BoatLibraryStore(repository: repository)

        let folderID = try XCTUnwrap(store.createMediaFolder(named: "Photos", boatID: boatID))
        XCTAssertNil(store.createMediaFolder(named: "photos", boatID: boatID))
        let source = root.appendingPathComponent("coque.jpg")
        try Data("photo".utf8).write(to: source)
        let imported = await store.importMedia(from: [source], boatID: boatID, folderID: folderID)
        XCTAssertTrue(imported)
        let mediaID = try XCTUnwrap(store.boats.first?.media.first?.id)
        XCTAssertEqual(store.boats.first?.media.first?.folderID, folderID)

        let secondFolderID = try XCTUnwrap(store.createMediaFolder(named: "À trier", boatID: boatID))
        XCTAssertTrue(store.moveMedia(mediaID: mediaID, boatID: boatID, to: secondFolderID))
        XCTAssertEqual(store.boats.first?.media.first?.folderID, secondFolderID)
        XCTAssertTrue(store.renameMediaFolder(folderID: secondFolderID, named: "Sélection", boatID: boatID))
        XCTAssertEqual(store.boats.first?.mediaFolders.last?.name, "Sélection")

        let mediaURL = store.mediaURL(for: store.boats[0].media[0], boatID: boatID)
        XCTAssertTrue(store.deleteMediaFolder(folderID: secondFolderID, boatID: boatID))
        XCTAssertNil(store.boats.first?.media.first?.folderID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mediaURL.path))

        store.reload()
        XCTAssertNil(store.boats.first?.media.first?.folderID)
        XCTAssertEqual(store.boats.first?.mediaFolders.map { $0.name }, ["Photos"])
    }

    @MainActor
    func testReloadSeesRecordWrittenByAnotherApplication() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoatMediaReloadTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = BoatLibraryRepository(directory: root)
        try repository.save([])
        let store = BoatLibraryStore(repository: repository)
        XCTAssertTrue(store.boats.isEmpty)

        try repository.save([BoatRecord(name: "Ajouté par Photo2plan")])
        store.reload()
        XCTAssertEqual(store.boats.map { $0.name }, ["Ajouté par Photo2plan"])
    }

    @MainActor
    func testEditorSavePreservesConcurrentMediaFoldersAndWorks() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoatMediaStoreMergeTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = BoatLibraryRepository(directory: root)
        let boatID = UUID()
        try repository.save([BoatRecord(id: boatID, name: "Initial")])
        let store = BoatLibraryStore(repository: repository)
        let folder = BoatMediaFolder(name: "Ajouté ailleurs")
        let media = BoatMedia(
            kind: .photo,
            fileName: "externe.jpg",
            storageName: "externe.jpg",
            folderID: folder.id
        )
        let work = BoatWork(title: "Travail concurrent")
        try repository.update { boats in
            boats[0].media.append(media)
            boats[0].mediaFolders.append(folder)
            boats[0].works.append(work)
        }

        var edited = store.boats[0]
        edited.name = "Nom modifié ici"
        edited.description = "Description modifiée ici"
        XCTAssertTrue(store.save(edited), store.errorMessage ?? "Échec sans message")

        let loaded = try repository.load()[0]
        XCTAssertEqual(loaded.name, "Nom modifié ici")
        XCTAssertEqual(loaded.description, "Description modifiée ici")
        XCTAssertEqual(loaded.media.map { $0.id }, [media.id])
        XCTAssertEqual(loaded.mediaFolders.map { $0.id }, [folder.id])
        XCTAssertEqual(loaded.works.map { $0.id }, [work.id])
    }

    @MainActor
    func testStoreImportsRawProjectWithAutomaticFolders() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoatMediaStoreProjectTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Projet", isDirectory: true)
        let images = project.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try Data("{\"boatLengthMeters\":6.98}".utf8)
            .write(to: project.appendingPathComponent("projet.json"))
        try Data("photo".utf8).write(to: images.appendingPathComponent("coque.jpg"))
        try Data("modele".utf8).write(to: project.appendingPathComponent("modele.usdz"))
        try Data("plan".utf8).write(to: project.appendingPathComponent("plans.dxf"))

        let repository = BoatLibraryRepository(
            directory: root.appendingPathComponent("Base", isDirectory: true)
        )
        try repository.save([])
        let store = BoatLibraryStore(repository: repository)
        let imported = await store.importPackage(from: project)

        XCTAssertTrue(imported, store.errorMessage ?? "Échec sans message")
        XCTAssertEqual(store.boats.count, 1)
        XCTAssertEqual(store.boats.first?.media.count, 4)
        XCTAssertEqual(store.boats.first?.mediaFolders.count, 4)
        XCTAssertEqual(store.boats.first?.lengthMeters, 6.98)
        XCTAssertEqual(store.selectedBoatID, store.boats.first?.id)
    }
}
