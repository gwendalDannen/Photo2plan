import SwiftUI
import BoatLibrary

struct BoatEditorView: View {
    @Bindable var store: BoatLibraryStore
    let existingBoat: BoatRecord?
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var boatType: String
    @State private var builder: String
    @State private var year: String
    @State private var length: String
    @State private var location: String
    @State private var description: String
    @State private var tags: String
    @State private var validationMessage: String?

    init(store: BoatLibraryStore, existingBoat: BoatRecord?) {
        self.store = store
        self.existingBoat = existingBoat
        _name = State(initialValue: existingBoat?.name ?? "")
        _boatType = State(initialValue: existingBoat?.boatType ?? "")
        _builder = State(initialValue: existingBoat?.builder ?? "")
        _year = State(initialValue: existingBoat?.year.map { String($0) } ?? "")
        _length = State(initialValue: existingBoat?.lengthMeters.map { String($0) } ?? "")
        _location = State(initialValue: existingBoat?.location ?? "")
        _description = State(initialValue: existingBoat?.description ?? "")
        _tags = State(initialValue: existingBoat?.tags.joined(separator: ", ") ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(existingBoat == nil ? "Nouveau bateau" : "Modifier le bateau")
                        .font(.title2)
                        .bold()
                    Text("Les informations seront conservées localement sur ce Mac.")
                        .captionSecondary()
                }
                Spacer()
            }
            .padding(20)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    sectionTitle("Identification")
                    field("Nom du bateau *", text: $name, placeholder: "Ex. : Pen Duick VI")
                    field("Type / modèle", text: $boatType, placeholder: "Voilier, vedette, coque à restaurer…")
                    field("Constructeur", text: $builder, placeholder: "Chantier ou architecte")
                    HStack(spacing: 12) {
                        field("Année", text: $year, placeholder: "1973")
                        field("Longueur (mètres)", text: $length, placeholder: "17,50")
                    }
                    field("Port / localisation", text: $location, placeholder: "Ex. : Brest")

                    sectionTitle("Description")
                    TextEditor(text: $description)
                        .frame(minHeight: 150)
                        .padding(6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color(nsColor: .textBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5))
                        )

                    sectionTitle("Classement")
                    field("Tags", text: $tags, placeholder: "restauration, régate, coque bois")
                    Text("Séparez les tags par des virgules. Ils sont inclus dans la recherche.")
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
                Button(existingBoat == nil ? "Créer la fiche" : "Enregistrer") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 620, height: 720)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(.teal)
            .padding(.top, 4)
    }

    private func field(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func save() {
        validationMessage = nil
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            validationMessage = "Le nom du bateau est obligatoire."
            return
        }

        var parsedYear: Int?
        let yearText = year.trimmingCharacters(in: .whitespacesAndNewlines)
        if !yearText.isEmpty {
            guard let value = Int(yearText), value > 0 else {
                validationMessage = "L'année doit être un nombre entier positif."
                return
            }
            parsedYear = value
        }

        var parsedLength: Double?
        let lengthText = length
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        if !lengthText.isEmpty {
            guard let value = Double(lengthText), value.isFinite, value > 0 else {
                validationMessage = "La longueur doit être un nombre positif, en mètres."
                return
            }
            parsedLength = value
        }

        var boat = existingBoat ?? BoatRecord()
        boat.name = trimmedName
        boat.boatType = boatType
        boat.builder = builder
        boat.year = parsedYear
        boat.lengthMeters = parsedLength
        boat.location = location
        boat.description = description
        boat.tags = tags
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if store.save(boat) {
            dismiss()
        } else {
            validationMessage = store.errorMessage
        }
    }
}
