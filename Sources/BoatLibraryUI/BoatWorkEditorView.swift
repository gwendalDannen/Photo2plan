import SwiftUI
import BoatLibrary

struct BoatWorkEditorView: View {
    @Bindable var store: BoatLibraryStore
    let boatID: UUID
    let existingWork: BoatWork?
    let onSaved: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var date: Date
    @State private var description: String
    @State private var validationMessage: String?

    init(
        store: BoatLibraryStore,
        boatID: UUID,
        existingWork: BoatWork?,
        onSaved: @escaping (UUID) -> Void
    ) {
        self.store = store
        self.boatID = boatID
        self.existingWork = existingWork
        self.onSaved = onSaved
        _title = State(initialValue: existingWork?.title ?? "")
        _date = State(initialValue: existingWork?.date ?? Date())
        _description = State(initialValue: existingWork?.description ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(existingWork == nil ? "Nouveau travail" : "Modifier le travail")
                    .font(.title2)
                    .bold()
                Text("Date, description, devis, photos et documents seront rattachés à cette fiche.")
                    .captionSecondary()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Titre du travail *")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Ex. : Restauration de la coque", text: $title)
                            .textFieldStyle(.roundedBorder)
                    }

                    DatePicker(
                        "Date des travaux",
                        selection: $date,
                        displayedComponents: .date
                    )
                    .datePickerStyle(.compact)

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Description des travaux exécutés")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextEditor(text: $description)
                            .frame(minHeight: 190)
                            .padding(6)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color(nsColor: .textBackgroundColor))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5))
                            )
                    }

                    Text("Après l'enregistrement, utilisez les onglets Photos, Devis et Documents pour ajouter autant de fichiers que nécessaire.")
                        .captionSecondary()
                }
                .padding(24)
            }

            Divider()
            HStack(spacing: 12) {
                if let validationMessage {
                    Text(validationMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(3)
                }
                Spacer()
                Button("Annuler") {
                    store.errorMessage = nil
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(existingWork == nil ? "Créer le travail" : "Enregistrer") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 570, height: 540)
    }

    private func save() {
        validationMessage = nil
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            validationMessage = "Le titre du travail est obligatoire."
            return
        }

        var work = existingWork ?? BoatWork()
        work.title = trimmedTitle
        work.date = date
        work.description = description
        let savedID = work.id
        if store.saveWork(work, boatID: boatID) {
            onSaved(savedID)
            dismiss()
        } else {
            validationMessage = store.errorMessage
        }
    }
}
