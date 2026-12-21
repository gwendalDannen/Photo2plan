import Foundation

public struct BoatPackageExporter {
    public init() {}

    public static func suggestedExportName(
        for boat: BoatRecord,
        format: BoatPackageFormat
    ) -> String {
        let packageName = BoatPackageFile.packageName(for: boat)
        return format == .zip ? packageName + ".zip" : packageName
    }

    /// Écrit d'abord un paquet complet dans un dossier temporaire. Une fiche
    /// dont un média manque n'est donc jamais exportée silencieusement incomplète.
    public func export(
        boat: BoatRecord,
        repository: BoatLibraryRepository,
        to destination: URL,
        format: BoatPackageFormat
    ) throws -> URL {
        let scoped = destination.startAccessingSecurityScopedResource()
        defer { if scoped { destination.stopAccessingSecurityScopedResource() } }

        let fileManager = FileManager.default
        let staging = fileManager.temporaryDirectory.appendingPathComponent(
            "Photo2planExport-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }

        let packageName = BoatPackageFile.packageName(for: boat)
        let packageDirectory = staging.appendingPathComponent(packageName, isDirectory: true)
        let mediaDirectory = packageDirectory.appendingPathComponent(
            BoatPackageFile.mediaDirectory,
            isDirectory: true
        )
        try fileManager.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)

        var exportedBoat = boat
        exportedBoat.media = try exportMediaCollection(
            boat.media,
            packageDirectory: packageDirectory,
            source: { media in repository.mediaURL(for: media, boatID: boat.id) },
            relativePath: { index, media in
                BoatPackageFile.safeMediaPath(
                    for: media,
                    index: index,
                    folder: boat.mediaFolders.first { $0.id == media.folderID }
                )
            }
        )
        exportedBoat.works = []
        for work in boat.works {
            var exportedWork = work
            for category in BoatWorkMediaCategory.allCases {
                exportedWork[category] = try exportMediaCollection(
                    work[category],
                    packageDirectory: packageDirectory,
                    source: { media in
                        repository.workMediaURL(for: media, boatID: boat.id, workID: work.id)
                    },
                    relativePath: { index, media in
                        BoatPackageFile.safeWorkMediaPath(
                            for: media,
                            workID: work.id,
                            category: category,
                            index: index
                        )
                    }
                )
            }
            exportedBoat.works.append(exportedWork)
        }

        let manifest = BoatPackageManifest(exportedAt: Date(), boat: exportedBoat)
        try BoatPackageFile.encoder().encode(manifest).write(
            to: packageDirectory.appendingPathComponent(BoatPackageFile.manifestName)
        )
        try BoatPackageHTML.render(manifest: manifest).write(
            to: packageDirectory.appendingPathComponent("index.html"),
            atomically: true,
            encoding: .utf8
        )
        try readMe(for: boat).write(
            to: packageDirectory.appendingPathComponent("LISEZMOI.txt"),
            atomically: true,
            encoding: .utf8
        )

        switch format {
        case .folder:
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: destination.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                throw BoatPackageError.invalidPackage("choisissez un dossier de destination existant.")
            }
            let baseName = BoatPackageFile.packageBaseName(for: boat)
            var finalURL = destination.appendingPathComponent(packageName, isDirectory: true)
            var suffix = 2
            while fileManager.fileExists(atPath: finalURL.path) {
                finalURL = destination.appendingPathComponent(
                    "\(baseName) \(suffix).phototoplan",
                    isDirectory: true
                )
                suffix += 1
            }
            try fileManager.moveItem(at: packageDirectory, to: finalURL)
            return finalURL
        case .zip:
            let zipDestination = destination.pathExtension.lowercased() == "zip"
                ? destination
                : URL(fileURLWithPath: destination.path + ".zip")
            try BoatPackageArchive.createZip(
                packageDirectory: packageDirectory,
                destination: zipDestination
            )
            return zipDestination
        }
    }

    private func exportMediaCollection(
        _ media: [BoatMedia],
        packageDirectory: URL,
        source: (BoatMedia) -> URL,
        relativePath: (Int, BoatMedia) -> String
    ) throws -> [BoatMedia] {
        let fileManager = FileManager.default
        var exported: [BoatMedia] = []
        for (index, item) in media.enumerated() {
            let sourceURL = source(item)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else {
                throw BoatPackageError.mediaNotFound(item.fileName)
            }
            let path = relativePath(index, item)
            let target = try BoatPackageFile.resolve(path, in: packageDirectory)
            try fileManager.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try fileManager.copyItem(at: sourceURL, to: target)

            var exportedMedia = item
            exportedMedia.storageName = path
            if let values = try? target.resourceValues(forKeys: [.fileSizeKey]) {
                exportedMedia.byteSize = values.fileSize
            }
            exported.append(exportedMedia)
        }
        return exported
    }

    private func readMe(for boat: BoatRecord) -> String {
        """
        Photo2plan — Fiche de « \(boat.name) »

        LIRE SANS PHOTO2PLAN
        Ouvrez index.html dans un navigateur. La page et ses styles fonctionnent
        hors ligne. Les médias de la fiche sont dans media, classés par dossier
        lorsque la fiche en contient, et ceux des travaux dans works. Pour un
        modèle 3D ou un plan, utilisez le lien d'ouverture avec un logiciel
        compatible. boat.json contient toutes les données et les dossiers.

        RÉIMPORTER DANS PHOTO2PLAN OU LE PORT
        Dans « Le Port » ou Photo2plan, cliquez sur « Importer une fiche… » et
        choisissez le ZIP ou ce dossier .phototoplan. La fiche est ajoutée sans
        écraser les bateaux déjà présents.

        CONTENU
        - index.html : lecture autonome dans un navigateur
        - boat.json : fiche et manifeste des médias, format version \(BoatPackageManifest.currentVersion)
        - media/ : copies des médias généraux, avec leurs dossiers de classement
        - works/ : photos, devis et documents de chaque travail
        - LISEZMOI.txt : ce fichier
        """
    }
}

private enum BoatPackageHTML {
    static func render(manifest: BoatPackageManifest) -> String {
        let boat = manifest.boat
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        let exportDate = formatter.string(from: manifest.exportedAt)
        let metadata = [
            ("Type", boat.boatType),
            ("Constructeur", boat.builder),
            ("Année", boat.year.map { String($0) } ?? ""),
            ("Longueur", boat.lengthMeters.map { String(format: "%.2f m", $0) } ?? ""),
            ("Localisation", boat.location)
        ].filter { !$0.1.isEmpty }
        let metadataHTML = metadata.map { item in
            "<div><dt>\(escape(item.0))</dt><dd>\(escape(item.1))</dd></div>"
        }.joined()
        let tagsHTML = boat.tags.isEmpty ? "" : """
        <p class="tags">\(boat.tags.map { "#\(escape($0))" }.joined(separator: " "))</p>
        """
        let description = boat.description.isEmpty
            ? "Aucune description."
            : boat.description
        let sections = mediaSections(boat: boat)
        let worksHTML = workSections(works: boat.works)
        let totalMediaCount = boat.media.count + boat.works.reduce(0) { $0 + $1.allMedia.count }

        return """
        <!doctype html>
        <html lang="fr">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>\(escape(boat.name)) — Fiche Photo2plan</title>
          <style>
            :root { color-scheme: light dark; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }
            body { max-width: 1180px; margin: 0 auto; padding: 32px; line-height: 1.5; color: #17324d; background: #f5f8fa; }
            header { border-bottom: 3px solid #168c88; padding-bottom: 20px; margin-bottom: 24px; }
            h1 { margin: 0 0 8px; font-size: 2.2rem; } h2 { margin-top: 32px; color: #116d6a; }
            .tags { color: #116d6a; font-weight: 600; } .muted { color: #5d6d79; }
            dl { display: grid; grid-template-columns: repeat(auto-fit, minmax(170px, 1fr)); gap: 14px; padding: 0; }
            dl div { background: white; border-radius: 10px; padding: 14px; }
            dt { color: #5d6d79; font-size: .8rem; text-transform: uppercase; } dd { margin: 4px 0 0; font-weight: 600; }
            .description { white-space: pre-wrap; background: white; padding: 20px; border-radius: 10px; }
            .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(270px, 1fr)); gap: 18px; }
            figure, .file { background: white; border-radius: 12px; padding: 14px; margin: 0; overflow: hidden; }
            img, video { display: block; width: 100%; max-height: 380px; object-fit: contain; background: #e7eef2; border-radius: 8px; }
            figcaption { padding-top: 10px; overflow-wrap: anywhere; } a { color: #087f7a; }
            .file { border: 1px solid #d8e2e8; } .file h3 { margin-top: 0; overflow-wrap: anywhere; }
            .work-tabs { display: flex; flex-wrap: wrap; gap: 8px; margin: 16px 0; }
            .work-tabs a { background: white; border: 1px solid #ccd8df; border-radius: 8px; padding: 8px 12px; text-decoration: none; }
            .work-card { background: white; border-radius: 12px; padding: 20px; margin: 18px 0; }
            .work-card h3 { margin-top: 0; } .work-card h4 { color: #116d6a; margin-bottom: 8px; }
            footer { margin-top: 36px; padding-top: 16px; border-top: 1px solid #ccd8df; font-size: .9rem; }
            @media (prefers-color-scheme: dark) {
              body { color: #e7f0f5; background: #17242d; } dl div, .description, figure, .file, .work-card, .work-tabs a { background: #22343f; }
              img, video { background: #111c23; } a { color: #65d4cb; }
            }
            @media print { body { background: white; color: black; max-width: none; } a { color: black; } }
          </style>
        </head>
        <body>
          <header>
            <h1>\(escape(boat.name))</h1>
            \(tagsHTML)
            <p class="muted">Fiche exportée le \(escape(exportDate)) avec Photo2plan.</p>
          </header>
          <main>
            <dl>\(metadataHTML)</dl>
            <section>
              <h2>Description</h2>
              <div class="description">\(escape(description))</div>
            </section>
            \(worksHTML)
            <section>
              <h2>Médias</h2>
              <p class="muted">Les fichiers sont inclus dans ce paquet. Pour les modèles 3D et les plans, ouvrez le lien avec un logiciel compatible.</p>
              \(sections)
            </section>
          </main>
          <footer>
            <p>Package autonome : aucune connexion ni installation n'est nécessaire pour lire cette page.</p>
            <p><a href="boat.json">Consulter les données JSON</a> · \(totalMediaCount) média(s) · \(boat.works.count) travail(x)</p>
          </footer>
        </body>
        </html>
        """
    }

    private static func workSections(works: [BoatWork]) -> String {
        guard !works.isEmpty else { return "" }
        let sorted = BoatWorkChronology.sorted(works, order: .newestFirst)
        let tabs = sorted.map { work in
            "<a href=\"#work-\(work.id.uuidString)\">\(escape(formatWorkDate(work.date))) — \(escape(work.title))</a>"
        }.joined()
        let content = sorted.map { work in
            let categories = BoatWorkMediaCategory.allCases.map { category in
                workMediaSection(category: category, work: work)
            }.joined()
            let description = work.description.isEmpty ? "Aucune description." : work.description
            return """
            <article class="work-card" id="work-\(work.id.uuidString)">
              <h3>\(escape(work.title))</h3>
              <p class="muted">\(escape(formatWorkDate(work.date)))</p>
              <div class="description">\(escape(description))</div>
              \(categories)
            </article>
            """
        }.joined()
        return """
        <section>
          <h2>Chantiers réalisés</h2>
          <nav class="work-tabs">\(tabs)</nav>
          \(content)
        </section>
        """
    }

    private static func workMediaSection(
        category: BoatWorkMediaCategory,
        work: BoatWork
    ) -> String {
        let files = work[category]
        guard !files.isEmpty else { return "" }
        let content = files.map { renderMedia($0, title: category.title) }.joined()
        return """
        <h4>\(escape(category.title)) · \(files.count)</h4>
        <div class="grid">\(content)</div>
        """
    }

    private static func formatWorkDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    /// Dans le HTML autonome, les dossiers sont des sections visibles et les
    /// familles de médias restent des sous-sections. Sans dossier, le rendu
    /// historique par famille est conservé à l'identique.
    private static func mediaSections(boat: BoatRecord) -> String {
        guard !boat.mediaFolders.isEmpty else {
            return BoatMediaKind.allCases.map { kind in
                mediaSection(kind: kind, media: boat.media)
            }.joined()
        }

        var result = ""
        for folder in boat.mediaFolders {
            let items = boat.media.filter { $0.folderID == folder.id }
            result += "<section class=\"media-folder\"><h3>\(escape(folder.name)) · \(items.count)</h3>"
            if items.isEmpty {
                result += "<p class=\"muted\">Dossier vide.</p>"
            } else {
                result += BoatMediaKind.allCases.map { kind in
                    mediaSection(kind: kind, media: items)
                }.joined()
            }
            result += "</section>"
        }
        let unfiled = boat.media.filter { media in
            media.folderID == nil || !boat.mediaFolders.contains { $0.id == media.folderID }
        }
        if !unfiled.isEmpty {
            result += "<section class=\"media-folder\"><h3>Sans dossier · \(unfiled.count)</h3>"
            result += BoatMediaKind.allCases.map { kind in
                mediaSection(kind: kind, media: unfiled)
            }.joined()
            result += "</section>"
        }
        return result
    }

    private static func mediaSection(kind: BoatMediaKind, media: [BoatMedia]) -> String {
        let items = media.filter { $0.kind == kind }
        guard !items.isEmpty else { return "" }
        let content = items.map { renderMedia($0) }.joined()
        return """
        <h3>\(escape(kind.title)) · \(items.count)</h3>
        <div class="grid">\(content)</div>
        """
    }

    private static func renderMedia(_ media: BoatMedia, title: String? = nil) -> String {
        let url = link(for: media.storageName)
        let name = escape(media.fileName)
        let caption = media.caption.isEmpty
            ? ""
            : "<p>\(escape(media.caption))</p>"
        let size = media.byteSize.map { formattedSize($0) } ?? ""
        switch media.kind {
        case .photo:
            return """
            <figure><a href="\(url)"><img src="\(url)" alt="\(name)" loading="lazy"></a>
            <figcaption><strong>\(name)</strong>\(caption)<span class="muted">\(size)</span> · <a href="\(url)">Ouvrir</a></figcaption></figure>
            """
        case .video:
            return """
            <figure><video controls preload="metadata" src="\(url)"></video>
            <figcaption><strong>\(name)</strong>\(caption)<span class="muted">\(size)</span> · <a href="\(url)">Ouvrir la vidéo</a></figcaption></figure>
            """
        case .model3d, .plan, .other:
            return """
            <article class="file"><h3>\(name)</h3>\(caption)
            <p class="muted">\(escape(title ?? media.kind.title)) · \(size)</p>
            <p><a href="\(url)">Ouvrir le fichier</a></p></article>
            """
        }
    }

    private static func formattedSize(_ byteSize: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(byteSize))
    }

    private static func link(for path: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~/"))
        let encoded = path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
        return escape(encoded)
    }

    private static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
