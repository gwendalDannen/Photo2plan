import Foundation
import RealityKit

public struct ObjectCaptureConfiguration: Sendable {
    public enum Quality: String, Sendable {
        case preview
        case reduced
        case medium
        case full
    }

    public var quality: Quality
    public var outputFilename: String
    /// Nombre maximal d'images réellement soumises à Object Capture.
    /// Les images sont réparties uniformément sur le dossier pour garder
    /// toutes les vues du bateau. `nil` transmet tout le dossier.
    public var maximumImageCount: Int?

    public init(
        quality: Quality = .full,
        outputFilename: String = "hull-model.usdz",
        maximumImageCount: Int? = nil
    ) {
        self.quality = quality
        self.outputFilename = outputFilename
        self.maximumImageCount = maximumImageCount
    }
}

public struct ObjectCaptureEvent: Sendable {
    public enum Kind: Sendable {
        case progress(Double)
        case completedModel(URL)
        case failed(String)
        case finished
    }

    public let kind: Kind
    public let message: String

    public init(kind: Kind, message: String = "") {
        self.kind = kind
        self.message = message
    }
}

/// Encapsule RealityKit Object Capture (PhotogrammetrySession).
/// `input` peut être un dossier d'images ou un fichier vidéo.
public actor ObjectCaptureService {
    private let defaultConfiguration: ObjectCaptureConfiguration

    public init(configuration: ObjectCaptureConfiguration = .init()) {
        self.defaultConfiguration = configuration
    }

    public func run(
        input: URL,
        outputDirectory: URL,
        configuration: ObjectCaptureConfiguration = .init()
    ) -> AsyncStream<ObjectCaptureEvent> {
        AsyncStream { continuation in
            let task = Task {
                do {
                    try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

                    guard PhotogrammetrySession.isSupported else {
                        continuation.yield(
                            ObjectCaptureEvent(
                                kind: .failed(
                                    "Object Capture n'est pas disponible sur ce Mac : "
                                        + "puce Apple Silicon requise (ou GPU AMD 4 Go + 16 Go de RAM)."
                                ),
                                message: "Machine non prise en charge"
                            )
                        )
                        continuation.finish()
                        return
                    }

                    let imageExtensions = ["jpg", "jpeg", "png", "heic", "heif", "tiff"]
                    let imageURLs = ((try? FileManager.default.contentsOfDirectory(
                        at: input,
                        includingPropertiesForKeys: nil
                    )) ?? [])
                        .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
                        .sorted { $0.lastPathComponent < $1.lastPathComponent }
                    let imageCount = imageURLs.count
                    guard imageCount > 0 else {
                        continuation.yield(
                            ObjectCaptureEvent(
                                kind: .failed(
                                    "Le dossier sélectionné ne contient aucune image exploitable "
                                        + "(JPG, PNG, HEIC, TIFF)."
                                )
                            )
                        )
                        continuation.finish()
                        return
                    }

                    // Object Capture sature vite la mémoire : on ne transmet que
                    // la quantité demandée, répartie sur tout le dossier.
                    var sessionInput = input
                    var usedImageCount = imageCount
                    if let limit = configuration.maximumImageCount,
                       limit > 0,
                       imageCount > limit {
                        let staged = outputDirectory.appendingPathComponent(
                            "images-utilisees", isDirectory: true
                        )
                        try? FileManager.default.removeItem(at: staged)
                        try FileManager.default.createDirectory(
                            at: staged, withIntermediateDirectories: true
                        )
                        for url in Self.evenlySpaced(imageURLs, limit: limit) {
                            let destination = staged.appendingPathComponent(url.lastPathComponent)
                            do {
                                try FileManager.default.linkItem(at: url, to: destination)
                            } catch {
                                try? FileManager.default.copyItem(at: url, to: destination)
                            }
                        }
                        sessionInput = staged
                        usedImageCount = limit
                    }

                    let sessionConfiguration = PhotogrammetrySession.Configuration()
                    let detail: PhotogrammetrySession.Request.Detail
                    switch configuration.quality {
                    case .preview: detail = .preview
                    case .reduced: detail = .reduced
                    case .medium: detail = .medium
                    case .full: detail = .full
                    }

                    let session = try PhotogrammetrySession(input: sessionInput, configuration: sessionConfiguration)
                    let destination = outputDirectory.appendingPathComponent(configuration.outputFilename)
                    try? FileManager.default.removeItem(at: destination)
                    try session.process(requests: [
                        .modelFile(url: destination, detail: detail, geometry: nil)
                    ])

                    for try await output in session.outputs {
                        switch output {
                        case .requestComplete(_, let result):
                            if case .modelFile = result {
                                continuation.yield(
                                    ObjectCaptureEvent(kind: .completedModel(destination), message: "Modèle reconstruit")
                                )
                            }
                        case .requestProgress(_, let fraction):
                            continuation.yield(
                                ObjectCaptureEvent(kind: .progress(Double(fraction)))
                            )
                        case .requestError(_, let error):
                            let qualityLabel: String
                            switch configuration.quality {
                            case .preview: qualityLabel = "Brouillon"
                            case .reduced: qualityLabel = "Réduite"
                            case .medium: qualityLabel = "Standard"
                            case .full: qualityLabel = "Complète"
                            }
                            let ramGo = Double(ProcessInfo.processInfo.physicalMemory)
                                / 1_073_741_824
                            var hint: String
                            if usedImageCount < 20 {
                                hint = "\(usedImageCount) image(s) seulement : Object Capture en "
                                    + "demande au moins une vingtaine couvrant tout le bateau."
                            } else if configuration.quality == .full
                                        || configuration.quality == .medium {
                                hint = "\(usedImageCount) images en qualité \(qualityLabel) sur un Mac "
                                    + String(format: "de %.0f Go", ramGo)
                                    + " : réduisez le nombre d'images (120–150) ou passez en Brouillon."
                            } else {
                                hint = "\(usedImageCount) images en qualité \(qualityLabel) : essayez "
                                    + "de réduire le nombre d'images ou d'ajouter des vues manquantes."
                            }
                            continuation.yield(
                                ObjectCaptureEvent(
                                    kind: .failed("Session : \(error). \(hint)")
                                )
                            )
                        case .processingComplete:
                            continuation.yield(ObjectCaptureEvent(kind: .finished, message: "Traitement terminé"))
                            continuation.finish()
                        default:
                            break
                        }
                    }
                } catch {
                    continuation.yield(ObjectCaptureEvent(kind: .failed("Initialisation : \(error)")))
                    continuation.finish()
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Sélectionne `limit` images réparties uniformément dans `urls`, pour garder
    /// des vues du bateau sur toute la séquence au lieu des seules premières images.
    static func evenlySpaced(_ urls: [URL], limit: Int) -> [URL] {
        guard limit > 1, urls.count > limit else {
            return Array(urls.prefix(max(limit, 0)))
        }
        let step = Double(urls.count - 1) / Double(limit - 1)
        var selection: [URL] = []
        selection.reserveCapacity(limit)
        for index in 0..<limit {
            let position = Int((Double(index) * step).rounded())
            selection.append(urls[min(position, urls.count - 1)])
        }
        return selection
    }
}
