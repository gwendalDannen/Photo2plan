import SwiftUI
import AppKit
import BoatLibrary

public struct BoatLibraryView: View {
    @Bindable public var store: BoatLibraryStore
    @State private var editorItem: BoatEditorItem?
    @State private var showStorageLocation = false

    public init(store: BoatLibraryStore) {
        self.store = store
    }

    public var body: some View {
        HStack(spacing: 0) {
            listPane
                .frame(width: 340)
            Divider()
            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { store.reload() }
        .sheet(item: $editorItem) { item in
            BoatEditorView(store: store, existingBoat: item.boat)
        }
        .sheet(isPresented: $showStorageLocation) {
            BoatStorageLocationView(store: store)
        }
        .alert("Bibliothèque", isPresented: errorPresentation) {
            Button("OK") { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    private var errorPresentation: Binding<Bool> {
        Binding(
            get: { store.errorMessage != nil && editorItem == nil && !showStorageLocation },
            set: { if !$0 { store.errorMessage = nil } }
        )
    }

    private var listPane: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Le Port")
                        .font(.title2)
                        .bold()
                    Text("\(store.boats.count) fiche(s) locale(s)")
                        .captionSecondary()
                }
                Spacer()
                Button {
                    editorItem = BoatEditorItem(boat: nil)
                } label: {
                    Label("Nouveau", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
            }
            .padding(16)

            importPackageBar
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            searchField
                .padding(.horizontal, 12)
            filterRow
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            Divider()

            List(selection: $store.selectedBoatID) {
                ForEach(store.filteredBoats) { boat in
                    BoatLibraryRow(boat: boat)
                        .tag(boat.id)
                        .listRowInsets(EdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12))
                }
            }
            .listStyle(.plain)
            .overlay {
                if store.filteredBoats.isEmpty {
                    emptyList
                }
            }

            if let notice = store.noticeMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle")
                        .foregroundStyle(.green)
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor))
            }
            Divider()
            storageLocationBar
        }
    }

    private var storageLocationBar: some View {
        Button {
            showStorageLocation = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "externaldrive")
                    .foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Emplacement de la base")
                        .font(.caption)
                        .fontWeight(.medium)
                    Text(store.storageDirectory.path)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                if store.isMigratingStorage {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.isMigratingStorage)
        .help("Choisir ou déplacer le dossier de la base")
    }

    private var importPackageBar: some View {
        HStack(spacing: 8) {
            Button {
                importPackage()
            } label: {
                Label("Importer une fiche…", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.bordered)
            .disabled(store.isImportingPackage)
            .help("Choisir une archive ZIP, un dossier .phototoplan ou un dossier de projet Photo2plan contenant projet.json. Les médias du projet sont classés automatiquement.")
            if store.isImportingPackage {
                ProgressView()
                    .controlSize(.small)
                    .help("Import de la fiche en cours…")
            }
            Spacer()
        }
    }

    private func importPackage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = true
        panel.prompt = "Importer"
        panel.message = "Choisissez une archive .phototoplan.zip, un dossier .phototoplan ou un dossier de projet Photo2plan (projet.json)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { [store] in
            _ = await store.importPackage(from: url)
        }
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Rechercher un bateau, un tag, un média…", text: $store.query)
                .textFieldStyle(.plain)
            if !store.query.isEmpty {
                Button {
                    store.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Effacer la recherche")
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45))
        )
        .padding(.bottom, 8)
    }

    private var filterRow: some View {
        HStack {
            Menu {
                Button("Tous les médias") { store.mediaFilter = nil }
                ForEach(BoatMediaKind.allCases) { kind in
                    Button {
                        store.mediaFilter = store.mediaFilter == kind ? nil : kind
                    } label: {
                        Label(
                            kind.title,
                            systemImage: store.mediaFilter == kind ? "checkmark" : kind.symbol
                        )
                    }
                }
            } label: {
                Label(store.mediaFilter?.title ?? "Tous les médias", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.caption)
            }
            Spacer()
            Text("\(store.filteredBoats.count) résultat(s)")
                .captionSecondary()
        }
    }

    private var emptyList: some View {
        VStack(spacing: 10) {
            Image(systemName: store.boats.isEmpty ? "plus.square.on.square" : "magnifyingglass")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text(store.boats.isEmpty ? "Votre base est vide" : "Aucun résultat")
                .font(.headline)
            Text(
                store.boats.isEmpty
                    ? "Créez une première fiche pour regrouper les photos, vidéos, modèles 3D et plans d'un bateau."
                    : "Essayez un autre mot-clé ou retirez le filtre de média."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            if store.boats.isEmpty {
                Button("Créer une fiche") {
                    editorItem = BoatEditorItem(boat: nil)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var detailPane: some View {
        if let boat = store.selectedBoat {
            BoatDetailView(
                store: store,
                boat: boat,
                onEdit: { editorItem = BoatEditorItem(boat: boat) }
            )
            .id(boat.id)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "text.magnifyingglass")
                    .font(.system(size: 42))
                    .foregroundStyle(.teal)
                Text("Sélectionnez un bateau")
                    .font(.title2)
                    .bold()
                Text("La fiche rassemble sa description et tous ses documents au même endroit.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Créer un bateau") {
                    editorItem = BoatEditorItem(boat: nil)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
            }
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct BoatEditorItem: Identifiable {
    let id = UUID()
    let boat: BoatRecord?
}

struct BoatLibraryRow: View {
    let boat: BoatRecord

    private var subtitle: String {
        let parts = [
            boat.boatType,
            boat.builder,
            boat.year.map { String($0) } ?? "",
            boat.location
        ]
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(boat.name)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if !boat.works.isEmpty {
                    Label("\(boat.works.count)", systemImage: "hammer")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .help("\(boat.works.count) travail(x)")
                }
                Label("\(boat.media.count)", systemImage: "paperclip")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if !boat.description.isEmpty {
                Text(boat.description)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if !boat.tags.isEmpty {
                Text(boat.tags.map { "#\($0)" }.joined(separator: " "))
                    .font(.caption2)
                    .foregroundStyle(.teal)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }
}
