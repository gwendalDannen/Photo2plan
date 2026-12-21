import SwiftUI
import AppKit
import UniformTypeIdentifiers
import BoatLibrary

enum BoatMediaImportKind: String, CaseIterable, Identifiable {
    case automatic
    case photo
    case video
    case model3d
    case plan
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "Détection automatique"
        case .photo: return "Photos"
        case .video: return "Vidéos"
        case .model3d: return "Modèles 3D"
        case .plan: return "Plans"
        case .other: return "Autres fichiers"
        }
    }

    var mediaKind: BoatMediaKind? {
        switch self {
        case .automatic: return nil
        case .photo: return .photo
        case .video: return .video
        case .model3d: return .model3d
        case .plan: return .plan
        case .other: return .other
        }
    }
}

struct BoatDetailView: View {
    @Bindable var store: BoatLibraryStore
    let boat: BoatRecord
    let onEdit: () -> Void

    @State private var importKind: BoatMediaImportKind = .automatic
    @State private var showDeleteConfirmation = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                metadata
                descriptionCard
                BoatWorksView(store: store, boat: boat)
                BoatMediaBrowserView(store: store, boat: boat)
            }
            .padding(24)
        }
        .confirmationDialog(
            "Supprimer « \(boat.name) » ?",
            isPresented: $showDeleteConfirmation
        ) {
            Button("Supprimer la fiche et ses fichiers", role: .destructive) {
                _ = store.deleteBoat(id: boat.id)
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Cette action retire la fiche de la base et efface les copies des médias dans Photo2plan. Les fichiers d'origine ne sont pas touchés.")
        }
    }

    private var totalMediaCount: Int {
        boat.media.count + boat.works.reduce(0) { total, work in
            total + work.allMedia.count
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(boat.name)
                    .font(.largeTitle)
                    .bold()
                    .textSelection(.enabled)
                if !boat.tags.isEmpty {
                    Text(boat.tags.map { "#\($0)" }.joined(separator: " "))
                        .font(.subheadline)
                        .foregroundStyle(.teal)
                }
            }
            Spacer()
            Button {
                onEdit()
            } label: {
                Label("Modifier", systemImage: "pencil")
            }
            Menu {
                Text("HTML + JSON + \(totalMediaCount) média(s) · \(boat.works.count) travail(x)")
                Button("Archive ZIP…") { exportPackage(format: .zip) }
                Button("Dossier autonome…") { exportPackage(format: .folder) }
            } label: {
                Label("Exporter", systemImage: "square.and.arrow.up")
            }
            .disabled(store.isExportingPackage)
            if store.isExportingPackage {
                ProgressView()
                    .controlSize(.small)
                    .help("Création du paquet en cours…")
            }
            Button {
                showDeleteConfirmation = true
            } label: {
                Label("Supprimer", systemImage: "trash")
            }
            .foregroundStyle(.red)
        }
    }

    private var metadata: some View {
        HStack(spacing: 24) {
            if !boat.boatType.isEmpty {
                metadataItem("Type", boat.boatType)
            }
            if !boat.builder.isEmpty {
                metadataItem("Constructeur", boat.builder)
            }
            if let year = boat.year {
                metadataItem("Année", String(year))
            }
            if let length = boat.lengthMeters {
                metadataItem("Longueur", String(format: "%.2f m", length))
            }
            if !boat.location.isEmpty {
                metadataItem("Localisation", boat.location)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metadataItem(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline)
                .textSelection(.enabled)
        }
    }

    private var descriptionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Description", systemImage: "text.alignleft")
                .font(.headline)
            if boat.description.isEmpty {
                Text("Aucune description. Utilisez « Modifier » pour documenter l'historique, l'état ou les particularités de ce bateau.")
                    .foregroundStyle(.secondary)
            } else {
                Text(boat.description)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }

    private var importBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Médias de la fiche")
                    .font(.headline)
                Text("Les fichiers sont copiés dans la bibliothèque ; les originaux restent inchangés.")
                    .captionSecondary()
            }
            Spacer()
            Picker("Type à l'import", selection: $importKind) {
                ForEach(BoatMediaImportKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 190)
            if store.isImportingMedia {
                ProgressView()
                    .controlSize(.small)
                    .help("Copie des fichiers en cours…")
            }
            Button {
                importFiles()
            } label: {
                Label("Importer…", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .disabled(store.isImportingMedia)
        }
        .cardBackground()
    }

    private var emptyMedia: some View {
        VStack(spacing: 8) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text("Aucun média pour le moment")
                .font(.headline)
            Text("Importez des photos, une vidéo, un modèle USDZ/OBJ/STL ou un plan PDF/DXF.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
        .cardBackground()
    }

    private var mediaSections: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(BoatMediaKind.allCases) { kind in
                let items = boat.media.filter { $0.kind == kind }
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("\(kind.title) · \(items.count)", systemImage: kind.symbol)
                            .font(.headline)
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 270), spacing: 12)],
                            spacing: 12
                        ) {
                            ForEach(items) { media in
                                BoatMediaCard(store: store, boatID: boat.id, media: media)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func exportPackage(format: BoatPackageFormat) {
        let destination: URL
        switch format {
        case .zip:
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType.zip]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = BoatPackageExporter.suggestedExportName(
                for: boat,
                format: .zip
            )
            panel.prompt = "Exporter"
            panel.message = "Le ZIP contient la page HTML, le JSON et tous les médias."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            destination = url
        case .folder:
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.prompt = "Exporter ici"
            panel.message = "Un nouveau sous-dossier .phototoplan sera créé à cet emplacement."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            destination = url
        }

        let boatID = boat.id
        Task { [store] in
            if let url = await store.exportPackage(
                boatID: boatID,
                format: format,
                destination: destination
            ) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
    }

    private func importFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = true
        panel.prompt = "Importer"
        panel.message = "Choisissez un ou plusieurs fichiers à copier dans cette fiche."
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        let boatID = boat.id
        let kind = importKind.mediaKind
        Task { [store] in
            _ = await store.importMedia(from: urls, boatID: boatID, kind: kind)
        }
    }
}

struct BoatMediaCard: View {
    @Bindable var store: BoatLibraryStore
    let boatID: UUID
    let media: BoatMedia
    let workID: UUID?
    let previewHeight: CGFloat

    @State private var caption: String
    @State private var showDeleteConfirmation = false

    init(
        store: BoatLibraryStore,
        boatID: UUID,
        media: BoatMedia,
        workID: UUID? = nil,
        previewHeight: CGFloat = 145
    ) {
        self.store = store
        self.boatID = boatID
        self.media = media
        self.workID = workID
        self.previewHeight = previewHeight
        _caption = State(initialValue: media.caption)
    }

    private var url: URL {
        if let workID {
            return store.workMediaURL(for: media, boatID: boatID, workID: workID)
        }
        return store.mediaURL(for: media, boatID: boatID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            BoatMediaPreview(media: media, url: url)
                .frame(height: previewHeight)
                .frame(maxWidth: .infinity)
                .clipped()
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )

            Text(media.fileName)
                .font(.subheadline)
                .fontWeight(.medium)
                .lineLimit(2)
                .textSelection(.enabled)

            TextField("Légende (facultatif)", text: $caption)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .onSubmit(saveCaption)

            HStack(spacing: 8) {
                Text(sizeLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    saveCaption()
                } label: {
                    Image(systemName: "checkmark")
                }
                .buttonStyle(.borderless)
                .help("Enregistrer la légende")
                Button {
                    if !NSWorkspace.shared.open(url) {
                        store.errorMessage = "Impossible d'ouvrir « \(media.fileName) ». Vérifiez que le fichier existe encore."
                    }
                } label: {
                    Label("Ouvrir", systemImage: "arrow.up.right.square")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button {
                    showDeleteConfirmation = true
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .help("Supprimer ce média")
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35))
        )
        .confirmationDialog("Supprimer « \(media.fileName) » ?", isPresented: $showDeleteConfirmation) {
            Button("Supprimer", role: .destructive) {
                if let workID {
                    _ = store.removeWorkMedia(mediaID: media.id, boatID: boatID, workID: workID)
                } else {
                    _ = store.removeMedia(mediaID: media.id, boatID: boatID)
                }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("La copie importée dans Photo2plan sera effacée. Le fichier d'origine reste sur votre Mac.")
        }
    }

    private var sizeLabel: String {
        guard let byteSize = media.byteSize else { return media.kind.title }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(byteSize))
    }

    private func saveCaption() {
        var updated = media
        updated.caption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        if let workID {
            _ = store.updateWorkMedia(updated, boatID: boatID, workID: workID)
        } else {
            _ = store.updateMedia(updated, boatID: boatID)
        }
    }
}

struct BoatMediaPreview: View {
    let media: BoatMedia
    let url: URL

    var body: some View {
        ZStack {
            if media.kind == .photo, let image = NSImage(contentsOf: url) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                VStack(spacing: 8) {
                    Image(systemName: media.kind.symbol)
                        .font(.system(size: 34))
                        .foregroundStyle(.teal)
                    Text(media.kind == .photo ? "Aperçu indisponible" : media.kind.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            _ = NSWorkspace.shared.open(url)
        }
    }
}
