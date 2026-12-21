import SwiftUI
import AppKit
import BoatLibrary

/// Onglets de familles dans le navigateur de médias d'une fiche.
enum BoatMediaBrowserTab: String, CaseIterable, Identifiable {
    case all, photo, video, model3d, plan, other

    var id: String { rawValue }

    var kind: BoatMediaKind? {
        switch self {
        case .all: return nil
        case .photo: return .photo
        case .video: return .video
        case .model3d: return .model3d
        case .plan: return .plan
        case .other: return .other
        }
    }

    var title: String {
        switch self {
        case .all: return "Tous"
        case .photo: return "Photos"
        case .video: return "Vidéos"
        case .model3d: return "Modèles 3D"
        case .plan: return "Plans"
        case .other: return "Autres"
        }
    }

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .photo: return "photo"
        case .video: return "film"
        case .model3d: return "cube"
        case .plan: return "doc.richtext"
        case .other: return "doc"
        }
    }
}

/// Les trois présentations reprennent les repères familiers du Finder.
enum BoatMediaViewMode: String, CaseIterable, Identifiable {
    case icons, list, gallery

    var id: String { rawValue }

    var title: String {
        switch self {
        case .icons: return "Icônes"
        case .list: return "Liste"
        case .gallery: return "Galerie"
        }
    }

    var symbol: String {
        switch self {
        case .icons: return "square.grid.2x2"
        case .list: return "list.bullet"
        case .gallery: return "rectangle.stack"
        }
    }
}

private enum BoatMediaFolderFilter: Hashable {
    case all
    case unfiled
    case folder(UUID)
}

private struct BoatMediaFolderEditorItem: Identifiable {
    let id = UUID()
    let folder: BoatMediaFolder?
}

/// Navigateur de médias façon Finder, sans dépendre de la photogrammétrie.
/// Les dossiers sont propres à la fiche et les fichiers des travaux restent
/// dans leurs onglets de travaux existants.
struct BoatMediaBrowserView: View {
    @Bindable var store: BoatLibraryStore
    let boat: BoatRecord

    @State private var selectedTab: BoatMediaBrowserTab = .all
    @State private var selectedFolder: BoatMediaFolderFilter = .all
    @State private var searchText = ""
    @State private var sortOrder: BoatMediaSortOrder = .newestFirst
    @State private var importKind: BoatMediaImportKind = .automatic
    @State private var folderEditorItem: BoatMediaFolderEditorItem?
    @State private var folderName = ""
    @State private var folderError: String?
    @State private var folderPendingDelete: BoatMediaFolder?
    @State private var mediaPendingDelete: BoatMedia?
    @AppStorage("Photo2plan.MediaViewMode") private var viewModeRawValue = BoatMediaViewMode.icons.rawValue

    private var viewMode: BoatMediaViewMode {
        BoatMediaViewMode(rawValue: viewModeRawValue) ?? .icons
    }

    private var viewModeBinding: Binding<BoatMediaViewMode> {
        Binding(
            get: { viewMode },
            set: { viewModeRawValue = $0.rawValue }
        )
    }

    private var folders: [BoatMediaFolder] {
        boat.mediaFolders.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// Si un dossier a été supprimé dans une autre vue, on reviens à Tous
    /// plutôt que d'afficher un dossier fantôme.
    private var effectiveFolderFilter: BoatMediaFolderFilter {
        if case .folder(let id) = selectedFolder,
           !boat.mediaFolders.contains(where: { $0.id == id }) {
            return .all
        }
        return selectedFolder
    }

    private var visibleMedia: [BoatMedia] {
        let tokens = BoatSearch.normalized(searchText).split(separator: " ").map(String.init)
        let filtered = boat.media.filter { media in
            guard matchesFolder(media), matchesTab(media) else { return false }
            guard !tokens.isEmpty else { return true }
            let folderName = boat.mediaFolderName(for: media) ?? "Sans dossier"
            let haystack = BoatSearch.normalized(
                [media.fileName, media.caption, media.kind.title, folderName].joined(separator: " ")
            )
            return tokens.allSatisfy { haystack.range(of: $0) != nil }
        }
        return BoatMediaSorting.sorted(filtered, order: sortOrder)
    }

    private var importDestinationName: String {
        switch effectiveFolderFilter {
        case .all, .unfiled:
            return "Sans dossier"
        case .folder(let id):
            return boat.mediaFolder(withID: id)?.name ?? "Sans dossier"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            importBar
            tabs
            controls
            HStack(alignment: .top, spacing: 12) {
                folderPane
                Divider()
                mediaPane
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .cardBackground()
        .sheet(item: $folderEditorItem) { item in
            folderEditor(item)
        }
        .confirmationDialog(
            "Supprimer le dossier « \(folderPendingDelete?.name ?? "") » ?",
            isPresented: folderDeletePresentation
        ) {
            Button("Supprimer le dossier", role: .destructive) {
                if let folder = folderPendingDelete {
                    if store.deleteMediaFolder(folderID: folder.id, boatID: boat.id) {
                        selectedFolder = .all
                    }
                }
                folderPendingDelete = nil
            }
            Button("Annuler", role: .cancel) { folderPendingDelete = nil }
        } message: {
            Text("Les fichiers ne sont pas supprimés : ils seront conservés dans « Sans dossier ».")
        }
        .confirmationDialog(
            "Supprimer « \(mediaPendingDelete?.fileName ?? "") » ?",
            isPresented: mediaDeletePresentation
        ) {
            Button("Supprimer", role: .destructive) {
                if let media = mediaPendingDelete {
                    _ = store.removeMedia(mediaID: media.id, boatID: boat.id)
                }
                mediaPendingDelete = nil
            }
            Button("Annuler", role: .cancel) { mediaPendingDelete = nil }
        } message: {
            Text("La copie importée dans Photo2plan sera effacée. Le fichier d'origine reste sur votre Mac.")
        }
    }

    // MARK: - En-tête et import

    private var header: some View {
        HStack(spacing: 10) {
            Label("Médias de la fiche", systemImage: "folder")
                .font(.headline)
            Text("\(boat.media.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                openFolderEditor(nil)
            } label: {
                Label("Nouveau dossier", systemImage: "folder.badge.plus")
            }
            .buttonStyle(.bordered)
            Button {
                importFiles()
            } label: {
                Label("Importer…", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .disabled(store.isImportingMedia)
        }
    }

    private var importBar: some View {
        HStack(spacing: 10) {
            Picker("Type à l'import", selection: $importKind) {
                ForEach(BoatMediaImportKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 190)
            Text("Destination : \(importDestinationName)")
                .captionSecondary()
                .lineLimit(1)
            Spacer()
            if store.isImportingMedia {
                ProgressView()
                    .controlSize(.small)
                    .help("Copie des fichiers en cours…")
            }
            Text("Sélectionnez un dossier dans la colonne pour y importer directement.")
                .captionSecondary()
                .lineLimit(1)
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }

    // MARK: - Onglets, recherche et présentation

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(BoatMediaBrowserTab.allCases) { tab in
                    let selected = selectedTab == tab
                    Button {
                        selectedTab = tab
                    } label: {
                        Label("\(tab.title) · \(count(for: tab))", systemImage: tab.symbol)
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(selected ? Color.teal.opacity(0.18) : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(selected ? Color.teal : Color(nsColor: .separatorColor).opacity(0.35))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Rechercher dans les médias…", text: $searchText)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(7)
            .frame(maxWidth: 330)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )

            Menu {
                ForEach(BoatMediaSortOrder.allCases) { order in
                    Button {
                        sortOrder = order
                    } label: {
                        Label(order.title, systemImage: sortOrder == order ? "checkmark" : "arrow.up.arrow.down")
                    }
                }
            } label: {
                Label("Trier : \(sortOrder.title)", systemImage: "arrow.up.arrow.down")
                    .font(.caption)
            }

            Spacer()
            Picker("Affichage", selection: viewModeBinding) {
                ForEach(BoatMediaViewMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 245)
            .help("Choisir l'affichage Icônes, Liste ou Galerie")
        }
    }

    // MARK: - Dossiers

    private var folderPane: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Dossiers")
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
                .padding(.bottom, 3)
            folderRow(
                title: "Tous les médias",
                symbol: "square.grid.2x2",
                count: boat.media.count,
                filter: .all,
                folder: nil
            )
            folderRow(
                title: "Sans dossier",
                symbol: "tray",
                count: unfiledCount,
                filter: .unfiled,
                folder: nil
            )
            ForEach(folders) { folder in
                folderRow(
                    title: folder.name,
                    symbol: "folder",
                    count: count(in: folder.id),
                    filter: .folder(folder.id),
                    folder: folder
                )
            }
            Button {
                openFolderEditor(nil)
            } label: {
                Label("Créer un dossier…", systemImage: "plus")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .padding(.top, 5)
        }
        .padding(9)
        .frame(width: 205, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        )
    }

    private func folderRow(
        title: String,
        symbol: String,
        count: Int,
        filter: BoatMediaFolderFilter,
        folder: BoatMediaFolder?
    ) -> some View {
        let selected = effectiveFolderFilter == filter
        return HStack(spacing: 5) {
            Button {
                selectedFolder = filter
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                        .foregroundStyle(selected ? Color.teal : Color.secondary)
                    Text(title)
                        .font(.caption)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text("\(count)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(selected ? Color.teal.opacity(0.16) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let folder {
                Menu {
                    Button("Renommer…") { openFolderEditor(folder) }
                    Button("Supprimer le dossier…", role: .destructive) {
                        folderPendingDelete = folder
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .help("Options du dossier")
            }
        }
    }

    private var unfiledCount: Int {
        boat.media.filter { media in
            media.folderID == nil || boat.mediaFolder(withID: media.folderID) == nil
        }.count
    }

    private func count(in folderID: UUID) -> Int {
        boat.media.filter { $0.folderID == folderID }.count
    }

    private func count(for tab: BoatMediaBrowserTab) -> Int {
        boat.media.filter { media in
            matchesFolder(media) && (tab.kind == nil || media.kind == tab.kind)
        }.count
    }

    private func matchesFolder(_ media: BoatMedia) -> Bool {
        switch effectiveFolderFilter {
        case .all:
            return true
        case .unfiled:
            return media.folderID == nil || boat.mediaFolder(withID: media.folderID) == nil
        case .folder(let id):
            return media.folderID == id
        }
    }

    private func matchesTab(_ media: BoatMedia) -> Bool {
        guard let kind = selectedTab.kind else { return true }
        return media.kind == kind
    }

    // MARK: - Contenu

    private var mediaPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(currentPaneTitle)
                    .font(.subheadline)
                    .fontWeight(.medium)
                Text("\(visibleMedia.count) fichier(s)")
                    .captionSecondary()
                Spacer()
                if !searchText.isEmpty || effectiveFolderFilter != .all || selectedTab != .all {
                    Button("Réinitialiser les filtres") {
                        searchText = ""
                        selectedFolder = .all
                        selectedTab = .all
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                }
            }
            if visibleMedia.isEmpty {
                emptyState
            } else {
                switch viewMode {
                case .icons:
                    mediaGrid(minimumWidth: 250, previewHeight: 145)
                case .gallery:
                    mediaGrid(minimumWidth: 330, previewHeight: 260)
                case .list:
                    LazyVStack(spacing: 7) {
                        ForEach(visibleMedia) { media in
                            listRow(for: media)
                        }
                    }
                }
            }
        }
    }

    private var currentPaneTitle: String {
        switch effectiveFolderFilter {
        case .all: return selectedTab == .all ? "Tous les médias" : selectedTab.title
        case .unfiled: return "Sans dossier"
        case .folder(let id): return boat.mediaFolder(withID: id)?.name ?? "Dossier"
        }
    }

    private func mediaGrid(minimumWidth: CGFloat, previewHeight: CGFloat) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: minimumWidth), spacing: 12)],
            spacing: 12
        ) {
            ForEach(visibleMedia) { media in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Text(boat.mediaFolderName(for: media) ?? "Sans dossier")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        moveMenu(for: media)
                    }
                    BoatMediaCard(
                        store: store,
                        boatID: boat.id,
                        media: media,
                        previewHeight: previewHeight
                    )
                    .contextMenu { moveButtons(for: media) }
                }
            }
        }
    }

    private func listRow(for media: BoatMedia) -> some View {
        HStack(spacing: 12) {
            BoatMediaPreview(
                media: media,
                url: store.mediaURL(for: media, boatID: boat.id)
            )
            .frame(width: 78, height: 58)
            .clipped()
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(media.fileName)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .textSelection(.enabled)
                if !media.caption.isEmpty {
                    Text(media.caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(listMetadata(for: media))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                open(media)
            } label: {
                Label("Ouvrir", systemImage: "arrow.up.right.square")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            moveMenu(for: media)
            Button {
                mediaPendingDelete = media
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.borderless)
            .help("Supprimer ce média")
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.3))
        )
        .contextMenu { moveButtons(for: media) }
    }

    private func listMetadata(for media: BoatMedia) -> String {
        let folder = boat.mediaFolderName(for: media) ?? "Sans dossier"
        let size: String
        if let byteSize = media.byteSize {
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            size = formatter.string(fromByteCount: Int64(byteSize))
        } else {
            size = "taille inconnue"
        }
        return "\(media.kind.title) · \(folder) · \(size) · \(workDateLabel(media.createdAt))"
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: boat.media.isEmpty ? "photo.on.rectangle.angled" : "magnifyingglass")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
            Text(boat.media.isEmpty ? "Aucun média pour le moment" : "Aucun média ne correspond")
                .font(.headline)
            Text(
                boat.media.isEmpty
                    ? "Importez des photos, vidéos, modèles 3D ou plans, puis classez-les dans des dossiers."
                    : "Changez d'onglet, de dossier ou de recherche pour retrouver vos fichiers."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            if boat.media.isEmpty {
                Button("Importer des fichiers…") { importFiles() }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }

    // MARK: - Actions

    private func moveMenu(for media: BoatMedia) -> some View {
        Menu {
            moveButtons(for: media)
        } label: {
            Image(systemName: "folder")
                .foregroundStyle(.teal)
        }
        .menuStyle(.borderlessButton)
        .help("Déplacer vers un dossier")
    }

    @ViewBuilder
    private func moveButtons(for media: BoatMedia) -> some View {
        Button {
            move(media, to: nil)
        } label: {
            Label("Sans dossier", systemImage: media.folderID == nil ? "checkmark" : "tray")
        }
        ForEach(folders) { folder in
            Button {
                move(media, to: folder.id)
            } label: {
                Label(folder.name, systemImage: media.folderID == folder.id ? "checkmark" : "folder")
            }
        }
    }

    private func move(_ media: BoatMedia, to folderID: UUID?) {
        _ = store.moveMedia(mediaID: media.id, boatID: boat.id, to: folderID)
    }

    private func open(_ media: BoatMedia) {
        let url = store.mediaURL(for: media, boatID: boat.id)
        if !NSWorkspace.shared.open(url) {
            store.errorMessage = "Impossible d'ouvrir « \(media.fileName) ». Vérifiez que le fichier existe encore."
        }
    }

    private func importFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = true
        panel.prompt = "Importer"
        panel.message = "Choisissez un ou plusieurs fichiers à copier dans « \(importDestinationName) »."
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        let boatID = boat.id
        let kind = importKind.mediaKind
        let folderID: UUID?
        if case .folder(let id) = effectiveFolderFilter {
            folderID = id
        } else {
            folderID = nil
        }
        Task { [store] in
            _ = await store.importMedia(
                from: urls,
                boatID: boatID,
                kind: kind,
                folderID: folderID
            )
        }
    }

    private func openFolderEditor(_ folder: BoatMediaFolder?) {
        folderError = nil
        folderName = folder?.name ?? ""
        folderEditorItem = BoatMediaFolderEditorItem(folder: folder)
    }

    private func folderEditor(_ item: BoatMediaFolderEditorItem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(item.folder == nil ? "Nouveau dossier" : "Renommer le dossier")
                .font(.title2)
                .bold()
            Text("Ce dossier organise les médias de « \(boat.name) ».")
                .captionSecondary()
            TextField("Nom du dossier", text: $folderName)
                .textFieldStyle(.roundedBorder)
                .onSubmit { saveFolder(item) }
            if let folderError {
                Text(folderError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Annuler") { folderEditorItem = nil }
                    .keyboardShortcut(.cancelAction)
                Button(item.folder == nil ? "Créer" : "Enregistrer") {
                    saveFolder(item)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 410)
    }

    private func saveFolder(_ item: BoatMediaFolderEditorItem) {
        folderError = nil
        if let folder = item.folder {
            if store.renameMediaFolder(folderID: folder.id, named: folderName, boatID: boat.id) {
                folderEditorItem = nil
            } else {
                folderError = store.errorMessage
                store.errorMessage = nil
            }
        } else if let id = store.createMediaFolder(named: folderName, boatID: boat.id) {
            selectedFolder = .folder(id)
            folderEditorItem = nil
        } else {
            folderError = store.errorMessage
            store.errorMessage = nil
        }
    }

    private var folderDeletePresentation: Binding<Bool> {
        Binding(
            get: { folderPendingDelete != nil },
            set: { if !$0 { folderPendingDelete = nil } }
        )
    }

    private var mediaDeletePresentation: Binding<Bool> {
        Binding(
            get: { mediaPendingDelete != nil },
            set: { if !$0 { mediaPendingDelete = nil } }
        )
    }
}
