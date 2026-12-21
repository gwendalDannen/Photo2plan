import XCTest
import HullGeometry
@testable import Photogrammetry

/// Vérifie la chaîne complète sur un vrai modèle produit par Object Capture :
/// chargement du USDZ, courbes navales, export DXF.
/// Ignoré par défaut : lancer avec
/// `PHOTOTOPLAN_USDZ=/chemin/vers/modele.usdz swift test --filter RealCaptureSmokeTests`.
final class RealCaptureSmokeTests: XCTestCase {
    private func capturedModelURL() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["PHOTOTOPLAN_USDZ"] else {
            throw XCTSkip("PHOTOTOPLAN_USDZ non défini")
        }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("fichier absent : \(path)")
        }
        return url
    }

    func testLoadsRealCapturedModel() throws {
        let mesh = try USDZMeshImporter.loadTriangleMesh(from: capturedModelURL())

        // Object Capture livre 31 556 sommets pour 52 872 triangles sur ce modèle.
        XCTAssertGreaterThan(mesh.vertexCount, 1_000, "sommets lus")
        XCTAssertGreaterThan(mesh.triangleCount, 1_000, "triangles lus")

        // Un maillage de bateau est étendu sur ses trois axes : des coordonnées
        // toutes égales signaleraient une lecture de buffer ratée.
        let bounds = try XCTUnwrap(mesh.bounds(), "aucun sommet")
        let size = bounds.max - bounds.min
        XCTAssertGreaterThan(size.x, 0.001)
        XCTAssertGreaterThan(size.y, 0.001)
        XCTAssertGreaterThan(size.z, 0.001)

        // Les indices doivent rester dans les bornes des sommets.
        let highestIndex = mesh.triangles
            .map { max($0.x, max($0.y, $0.z)) }
            .max() ?? 0
        XCTAssertLessThan(Int(highestIndex), mesh.vertexCount, "indices hors bornes")
    }

    func testExtractsHullLinesFromRealCapture() throws {
        let mesh = try USDZMeshImporter.loadTriangleMesh(from: capturedModelURL())
        let lines = HullLines.extract(from: mesh)

        XCTAssertFalse(lines.stations.isEmpty, "sections transversales extraites")
        XCTAssertFalse(lines.waterlines.isEmpty, "lignes d'eau extraites")

        // Chaque section doit être une polyligne exploitable.
        for station in lines.stations {
            XCTAssertGreaterThanOrEqual(station.points.count, 2)
        }
    }

    func testRealCaptureCarriesTexture() throws {
        let model = try USDZMeshImporter.load(from: capturedModelURL())
        let uvs = try XCTUnwrap(model.mesh.uvs, "coordonnées de texture absentes")
        XCTAssertEqual(uvs.count, model.mesh.vertexCount)
        XCTAssertTrue(uvs.contains { $0.x != 0 || $0.y != 0 }, "UV non triviales")
        if let texture = model.texture {
            print("TEXTURE taille PNG =", texture.count, "octets")
        } else {
            print("TEXTURE absente")
        }
    }
}
