import SwiftUI
import AppKit
import BoatLibrary

struct BoatWorksView: View {
    @Bindable var store: BoatLibraryStore
    let boat: BoatRecord

    @State private var selectedWorkID: UUID?
    @State private var sortOrder: BoatWorkSortOrder = .newestFirst
    @State private var editorItem: BoatWorkEditorItem?

    private var works: [BoatWork] {
        BoatWorkChronology.sorted(boat.works, order: sortOrder)
    }

    private var selectedWork: BoatWork? {
        if let selectedWorkID, let selected = works.first(where: { $0.id == selectedWorkID }) {
            return selected
        }
        return works.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if works.isEmpty {
                emptyState
            } else {
                workTabs
                if let selectedWork {
                    BoatWorkDetailView(
                        store: store,
                        boatID: boat.id,
                        work: selectedWork,
                        onEdit: { editorItem = BoatWorkEditorItem(work: selectedWork) }
                    )
                }
            }
        }
        .cardBackground()
        .sheet(item: $editorItem) { item in
            BoatWorkEditorView(
                store: store,
                boatID: boat.id,
                existingWork: item.work,
                onSaved: { selectedWorkID = $0 }
            )
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Label("Chantiers réalisés", systemImage: "hammer")
                .font(.headline)
            Text("\(works.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if !works.isEmpty {
                Picker("Ordre chronologique", selection: $sortOrder) {
                    ForEach(BoatWorkSortOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 175)
            }
            Button {
                editorItem = BoatWorkEditorItem(work: nil)
            } label: {
                Label("Ajouter", systemImage: "plus")
            }
            .buttonStyle(.bordered)
        }
    }

    private var workTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(works) { work in
                    let isSelected = selectedWork?.id == work.id
                    Button {
                        selectedWorkID = work.id
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(work.title)
                                .font(.subheadline)
                                .fontWeight(isSelected ? .semibold : .regular)
                                .lineLimit(1)
                            Text(workDateLabel(work.date))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .frame(width: 185, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(isSelected
                                    ? Color.teal.opacity(0.17)
                                    : Color(nsColor: .controlBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(isSelected
                                    ? Color.teal
                                    : Color(nsColor: .separatorColor).opacity(0.35))
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(work.title)
                }
            }
            .padding(.bottom, 3)
        }
    }

    private var emptyState: some View {
        HStack(spacing: 12) {
            Image(systemName: "hammer")
                .font(.system(size: 25))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text("Aucun travail enregistré")
                    .font(.subheadline)
                    .fontWeight(.medium)
                Text("Créez un onglet daté pour documenter les interventions, leurs devis et leurs photos.")
                    .captionSecondary()
            }
            Spacer()
            Button("Créer un travail") {
                editorItem = BoatWorkEditorItem(work: nil)
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
        }
        .padding(.vertical, 8)
    }
}

struct BoatWorkDetailView: View {
    @Bindable var store: BoatLibraryStore
    let boatID: UUID
    let work: BoatWork
    let onEdit: () -> Void

    @State private var importCategory: BoatWorkMediaCategory = .photos
    @State private var showDeleteConfirmation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(work.title)
                        .font(.title3)
                        .bold()
                    Text(workDateLabel(work.date))
                        .captionSecondary()
                }
                Spacer()
                Button {
                    onEdit()
                } label: {
                    Label("Modifier", systemImage: "pencil")
                }
                Button {
                    showDeleteConfirmation = true
                } label: {
                    Label("Supprimer", systemImage: "trash")
                }
                .foregroundStyle(.red)
            }

            Text(work.description.isEmpty ? "Aucune description pour ce travail." : work.description)
                .foregroundStyle(work.description.isEmpty ? .secondary : .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            importBar

            if work.allMedia.isEmpty {
                Text("Ajoutez autant de devis, photos ou documents que nécessaire avec le sélecteur ci-dessus.")
                    .captionSecondary()
                    .padding(.vertical, 8)
            } else {
                ForEach(BoatWorkMediaCategory.allCases) { category in
                    let files = work[category]
                    if !files.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            Label("\(category.title) · \(files.count)", systemImage: category.symbol)
                                .font(.headline)
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 270), spacing: 12)],
                                spacing: 12
                            ) {
                                ForEach(files) { media in
                                    BoatMediaCard(
                                        store: store,
                                        boatID: boatID,
                                        media: media,
                                        workID: work.id
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35))
        )
        .confirmationDialog("Supprimer « \(work.title) » ?", isPresented: $showDeleteConfirmation) {
            Button("Supprimer le travail et ses fichiers", role: .destructive) {
                _ = store.deleteWork(workID: work.id, boatID: boatID)
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Le travail, sa description et les copies de ses devis, photos et documents seront supprimés. Les fichiers d'origine restent sur votre Mac.")
        }
    }

    private var importBar: some View {
        HStack(spacing: 10) {
            Picker("Catégorie de fichiers", selection: $importCategory) {
                ForEach(BoatWorkMediaCategory.allCases) { category in
                    Text("\(category.title) (\(work[category].count))").tag(category)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 145)
            Button {
                importFiles()
            } label: {
                Label("Ajouter des fichiers…", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .disabled(store.isImportingWorkMedia)
            if store.isImportingWorkMedia {
                ProgressView()
                    .controlSize(.small)
                    .help("Copie des fichiers du travail en cours…")
            }
            Spacer()
        }
    }

    private func importFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = true
        panel.prompt = "Ajouter"
        panel.message = "Choisissez un ou plusieurs fichiers pour « \(importCategory.title) »."
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        let category = importCategory
        Task { [store] in
            _ = await store.importWorkMedia(
                from: urls,
                boatID: boatID,
                workID: work.id,
                category: category
            )
        }
    }
}

private struct BoatWorkEditorItem: Identifiable {
    let id = UUID()
    let work: BoatWork?
}

func workDateLabel(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "fr_FR")
    formatter.dateStyle = .long
    formatter.timeStyle = .none
    return formatter.string(from: date)
}
