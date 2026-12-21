import SwiftUI
import AppKit
import BoatLibrary

struct BoatStorageLocationView: View {
    @Bindable var store: BoatLibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var pendingParent: URL?
    @State private var showConfirmation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "externaldrive")
                    .font(.system(size: 28))
                    .foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Emplacement de la base")
                        .font(.title2)
                        .bold()
                    Text("Choisissez où sont stockés les fiches et leurs fichiers sur ce Mac.")
                        .captionSecondary()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("EMPLACEMENT ACTIF")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(store.storageDirectory.path)
                    .font(.callout)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
            }

            Text("Le dossier choisi contiendra un sous-dossier « BaseDeBateaux (nom technique historique) » avec boats.json et Media. La base actuelle y sera copiée avant la bascule. L'ancien emplacement sera conservé comme sauvegarde et aucune base existante ne sera écrasée.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if store.isMigratingStorage {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Copie et validation de la base en cours… Les gros médias peuvent prendre du temps.")
                        .captionSecondary()
                }
            }

            if let notice = store.noticeMessage {
                Text(notice)
                    .font(.callout)
                    .foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = store.errorMessage {
                ScrollView {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 90)
            }

            Text("Par défaut : \(BoatLibraryLocationManager.defaultDirectory.path)")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)

            Spacer()
            HStack {
                Button("Fermer") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(store.isMigratingStorage)
                Spacer()
                Button {
                    chooseParentDirectory()
                } label: {
                    Label("Choisir un dossier…", systemImage: "folder")
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .disabled(store.isMigratingStorage)
            }
        }
        .padding(24)
        .frame(width: 650, height: 430)
        .confirmationDialog(
            "Copier la base dans ce dossier ?",
            isPresented: $showConfirmation,
            presenting: pendingParent
        ) { parent in
            Button("Copier et utiliser ce dossier") {
                migrate(to: parent)
            }
            Button("Annuler", role: .cancel) {
                pendingParent = nil
            }
        } message: { parent in
            Text("Destination : \(BoatLibraryStorageMigrator.destinationDirectory(in: parent).path)\n\nLa base active restera dans son dossier actuel pendant la copie. La bascule aura lieu seulement après validation de tous les fichiers.")
        }
    }

    private func chooseParentDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = true
        panel.prompt = "Choisir ce dossier parent"
        panel.message = "La base sera placée dans le sous-dossier BaseDeBateaux (nom technique historique) de ce dossier."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pendingParent = url
        showConfirmation = true
    }

    private func migrate(to parent: URL) {
        Task { [store] in
            _ = await store.changeStorageDirectory(to: parent)
        }
    }
}
