import XCTest
import Foundation
@testable import BoatLibrary

final class BoatMediaOrganizationTests: XCTestCase {
    func testProjectClassifierSeparatesPhotosModelsPlansAndDocuments() {
        let photo = BoatMediaProjectClassifier.classify(relativePath: "images/coque-01.JPG")
        XCTAssertEqual(photo.kind, .photo)
        XCTAssertEqual(photo.folderName, BoatMediaProjectClassifier.photogrammetryPhotosFolder)

        let video = BoatMediaProjectClassifier.classify(relativePath: "images/visite.mov")
        XCTAssertEqual(video.kind, .video)
        XCTAssertEqual(video.folderName, BoatMediaProjectClassifier.photogrammetryVideosFolder)

        let model = BoatMediaProjectClassifier.classify(relativePath: "modele.usdz")
        XCTAssertEqual(model.kind, .model3d)
        XCTAssertEqual(model.folderName, BoatMediaProjectClassifier.photogrammetryModelsFolder)

        let mesh = BoatMediaProjectClassifier.classify(relativePath: "maillage.obj")
        XCTAssertEqual(mesh.kind, .model3d)
        XCTAssertEqual(mesh.folderName, BoatMediaProjectClassifier.photogrammetryModelsFolder)

        let plan = BoatMediaProjectClassifier.classify(relativePath: "plans.dxf")
        XCTAssertEqual(plan.kind, .plan)
        XCTAssertEqual(plan.folderName, BoatMediaProjectClassifier.photogrammetryPlansFolder)

        let offsets = BoatMediaProjectClassifier.classify(relativePath: "cotes.csv")
        XCTAssertEqual(offsets.kind, .plan)
        XCTAssertEqual(offsets.folderName, BoatMediaProjectClassifier.photogrammetryPlansFolder)

        let metadata = BoatMediaProjectClassifier.classify(relativePath: "projet.json")
        XCTAssertEqual(metadata.kind, .other)
        XCTAssertEqual(metadata.folderName, BoatMediaProjectClassifier.photogrammetryDocumentsFolder)
    }

    func testLegacyMediaWithoutFolderRemainsReadable() throws {
        let id = UUID()
        let json = """
        {
          "id": "\(id.uuidString)",
          "kind": "photo",
          "fileName": "coque.jpg",
          "storageName": "coque.jpg",
          "caption": "Tribord",
          "byteSize": 12,
          "createdAt": "2023-11-14T22:13:20Z"
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let media = try decoder.decode(BoatMedia.self, from: Data(json.utf8))
        XCTAssertEqual(media.id, id)
        XCTAssertNil(media.folderID)
        XCTAssertEqual(media.fileName, "coque.jpg")
    }

    func testRecordFolderMetadataRoundTripsAndOldRecordDefaultsToEmpty() throws {
        let folder = BoatMediaFolder(
            name: "Photos — Photogrammétrie",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        var media = BoatMedia(
            kind: .photo,
            fileName: "coque.jpg",
            storageName: "coque.jpg",
            folderID: folder.id
        )
        media.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        var boat = BoatRecord(name: "Beluga", media: [media])
        boat.mediaFolders = [folder]

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(boat)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let loaded = try decoder.decode(BoatRecord.self, from: data)
        XCTAssertEqual(loaded.mediaFolders, [folder])
        XCTAssertEqual(loaded.media[0].folderID, folder.id)
        XCTAssertEqual(loaded.mediaFolderName(for: loaded.media[0]), folder.name)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "mediaFolders")
        var mediaObject = try XCTUnwrap(object["media"] as? [[String: Any]])
        mediaObject[0].removeValue(forKey: "folderID")
        object["media"] = mediaObject
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let legacy = try decoder.decode(BoatRecord.self, from: legacyData)
        XCTAssertTrue(legacy.mediaFolders.isEmpty)
        XCTAssertNil(legacy.media[0].folderID)
    }

    func testAutomaticFolderUpsertUsesNormalizedNames() {
        let existing = BoatMediaFolder(name: "photos — photogrammétrie")
        var folders = [existing]
        let reusedID = BoatMediaFolderNaming.upsert(
            named: "Photos — Photogrammétrie",
            in: &folders
        )
        XCTAssertEqual(reusedID, existing.id)
        XCTAssertEqual(folders.count, 1)

        let newID = BoatMediaFolderNaming.upsert(named: "Plans", in: &folders)
        XCTAssertNotEqual(newID, existing.id)
        XCTAssertEqual(folders.count, 2)
    }

    func testSortingOffersDateNameKindAndSize() {
        let older = BoatMedia(
            kind: .photo,
            fileName: "b.jpg",
            storageName: "b",
            byteSize: 10,
            createdAt: Date(timeIntervalSince1970: 100)
        )
        let newer = BoatMedia(
            kind: .model3d,
            fileName: "a.usdz",
            storageName: "a",
            byteSize: 30,
            createdAt: Date(timeIntervalSince1970: 200)
        )
        let media = [older, newer]
        XCTAssertEqual(BoatMediaSorting.sorted(media, order: .newestFirst).first?.id, newer.id)
        XCTAssertEqual(BoatMediaSorting.sorted(media, order: .oldestFirst).first?.id, older.id)
        XCTAssertEqual(BoatMediaSorting.sorted(media, order: .name).first?.id, newer.id)
        XCTAssertEqual(BoatMediaSorting.sorted(media, order: .kind).first?.id, newer.id)
        XCTAssertEqual(BoatMediaSorting.sorted(media, order: .largestFirst).first?.id, newer.id)
    }
}
