import XCTest
import Foundation
import Dispatch
@testable import BoatLibrary

final class BoatLibraryTransactionTests: XCTestCase {
    func testConcurrentIndependentRepositoriesDoNotLoseUpdates() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoatLibraryTransactionTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = BoatLibraryRepository(directory: root)
        let second = BoatLibraryRepository(directory: root)
        try first.save([])

        DispatchQueue.concurrentPerform(iterations: 16) { index in
            let repository = index.isMultiple(of: 2) ? first : second
            _ = try? repository.update { boats in
                boats.append(BoatRecord(name: "Bateau \(index)"))
            }
        }

        let loaded = try first.load()
        XCTAssertEqual(loaded.count, 16)
        XCTAssertEqual(Set(loaded.map { $0.name }).count, 16)
    }

    func testUpdateReadsLatestRecordBeforeApplyingPatch() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoatLibraryTransactionTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = BoatLibraryRepository(directory: root)
        let second = BoatLibraryRepository(directory: root)
        let boatID = UUID()
        try first.save([BoatRecord(id: boatID, name: "Initial")])
        try second.update { boats in
            boats[0].description = "Description ajoutée par une autre app"
        }

        try first.update { boats in
            boats[0].name = "Nom modifié"
        }
        let loaded = try second.load()
        XCTAssertEqual(loaded[0].name, "Nom modifié")
        XCTAssertEqual(loaded[0].description, "Description ajoutée par une autre app")
    }
}
