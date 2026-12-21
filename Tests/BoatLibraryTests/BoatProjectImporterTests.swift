import XCTest
import Foundation
@testable import BoatLibrary

final class BoatProjectImporterTests: XCTestCase {
    func testRawProjectImportCreatesAutomaticFoldersAndCopiesEveryFile() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoatProjectImporterTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Export Pen Duick", isDirectory: true)
        let images = project.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        let files: [String: String] = [
            "projet.json": "{\"createdAt\":\"2023-11-14T22:13:20Z\",\"boatLengthMeters\":6.98}",
            "images/coque.jpg": "photo",
            "images/visite.mov": "video",
            "modele.usdz": "usdz",
            "maillage.obj": "obj",
            "plans.dxf": "dxf",
            "cotes.csv": "csv",
            "LISEZMOI.txt": "readme"
        ]
        for (relativePath, content) in files {
            let url = project.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(content.utf8).write(to: url)
        }
        XCTAssertTrue(BoatProjectImporter.isProjectDirectory(at: project))

        let repository = BoatLibraryRepository(
            directory: root.appendingPathComponent("Base", isDirectory: true)
        )
        let boat = try BoatProjectImporter().importProject(from: project, repository: repository)

        XCTAssertEqual(boat.name, "Export Pen Duick")
        XCTAssertEqual(boat.lengthMeters, 6.98)
        XCTAssertEqual(boat.media.count, files.count)
        XCTAssertEqual(boat.createdAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(boat.mediaFolders.count, 5)
        for media in boat.media {
            XCTAssertNotNil(media.folderID)
            XCTAssertTrue(FileManager.default.fileExists(
                atPath: repository.mediaURL(for: media, boatID: boat.id).path
            ))
        }
        XCTAssertEqual(boat.media.filter { $0.kind == .photo }.count, 1)
        XCTAssertEqual(boat.media.filter { $0.kind == .video }.count, 1)
        XCTAssertEqual(boat.media.filter { $0.kind == .model3d }.count, 2)
        XCTAssertEqual(boat.media.filter { $0.kind == .plan }.count, 2)
        XCTAssertEqual(boat.media.filter { $0.kind == .other }.count, 2)
        XCTAssertEqual(
            Set(boat.mediaFolders.map { $0.name }),
            Set([
                BoatMediaProjectClassifier.photogrammetryPhotosFolder,
                BoatMediaProjectClassifier.photogrammetryVideosFolder,
                BoatMediaProjectClassifier.photogrammetryModelsFolder,
                BoatMediaProjectClassifier.photogrammetryPlansFolder,
                BoatMediaProjectClassifier.photogrammetryDocumentsFolder
            ])
        )
    }

    func testArbitraryDirectoryIsNotTreatedAsProject() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoatProjectImporterTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appendingPathComponent("projet.json"))
        XCTAssertFalse(BoatProjectImporter.isProjectDirectory(at: root))
    }
}
