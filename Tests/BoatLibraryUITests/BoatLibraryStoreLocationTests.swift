import XCTest
import Foundation
@testable import BoatLibrary
@testable import BoatLibraryUI

final class BoatLibraryStoreLocationTests: XCTestCase {
    @MainActor
    func testStoreSwitchesDirectoryAndReloadsPersistedLocation() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoatLibraryStoreLocationTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceRepository = BoatLibraryRepository(
            directory: root.appendingPathComponent("Source", isDirectory: true)
        )
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try sourceRepository.save([
            BoatRecord(name: "Bateau déplacement", createdAt: date, updatedAt: date)
        ])
        let preference = root.appendingPathComponent("Preferences/location.bookmark")
        let locationManager = BoatLibraryLocationManager(preferenceFileURL: preference)
        let store = BoatLibraryStore(
            repository: sourceRepository,
            locationManager: locationManager
        )
        XCTAssertEqual(store.boats.count, 1)

        let destinationParent = root.appendingPathComponent("Choisi", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationParent, withIntermediateDirectories: true)
        let success = await store.changeStorageDirectory(to: destinationParent)
        XCTAssertTrue(success, store.errorMessage ?? "Échec sans message")

        let expected = BoatLibraryStorageMigrator.destinationDirectory(in: destinationParent)
        XCTAssertEqual(store.storageDirectory.standardizedFileURL, expected.standardizedFileURL)
        XCTAssertEqual(store.boats.count, 1)
        XCTAssertEqual(store.boats.first?.name, "Bateau déplacement")
        XCTAssertEqual(
            try locationManager.currentDirectory(fallback: root).resolvingSymlinksInPath().standardizedFileURL,
            expected.resolvingSymlinksInPath().standardizedFileURL
        )

        let reloaded = BoatLibraryStore(locationManager: locationManager)
        XCTAssertEqual(
            reloaded.storageDirectory.resolvingSymlinksInPath().standardizedFileURL,
            expected.resolvingSymlinksInPath().standardizedFileURL
        )
        XCTAssertEqual(reloaded.boats.count, 1)
        XCTAssertEqual(reloaded.boats.first?.name, "Bateau déplacement")
    }
}
