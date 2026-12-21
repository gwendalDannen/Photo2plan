import Foundation

/// Lecture des listes de positions saisies à la main pour les courbes navales.
public enum PositionList {
    /// Lit « 0,5 ; 2 ; 4,2 » ou « 0.5 2 4.2 ».
    ///
    /// Les séparateurs sont l'espace, le point-virgule, la barre verticale, la
    /// tabulation et le retour à la ligne : la virgule reste la marque décimale
    /// française. Renvoie `nil` si le texte est vide, et un tableau vide si un
    /// élément n'est pas un nombre.
    public static func parse(_ text: String) -> [Double]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let separators = CharacterSet(charactersIn: " ;\n\t|")
        var values: [Double] = []
        for token in trimmed.components(separatedBy: separators) where !token.isEmpty {
            let normalized = token.replacingOccurrences(of: ",", with: ".")
            guard let value = Double(normalized), value.isFinite else { return [] }
            values.append(value)
        }
        return values
    }

    /// Convertit des positions exprimées dans l'unité affichée vers les unités
    /// du maillage, puis les trie.
    public static func toModelUnits(_ positions: [Double], scale: HullScale) -> [Double] {
        positions
            .map { scale.isCalibrated ? $0 / scale.metersPerUnit : $0 }
            .sorted()
    }
}
