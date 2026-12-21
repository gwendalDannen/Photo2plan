import Foundation

/// Recherche locale, sans service réseau. Tous les mots saisis doivent être
/// présents ; la casse, les accents et la ponctuation sont ignorés.
public enum BoatSearch {
    public static func normalized(_ text: String) -> String {
        let folded = text.folding(
            options: [.diacriticInsensitive, .caseInsensitive],
            locale: Locale(identifier: "fr_FR")
        )
        return folded
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    public static func matches(
        _ boat: BoatRecord,
        query: String,
        mediaKind: BoatMediaKind? = nil
    ) -> Bool {
        let allMedia = boat.media + boat.works.flatMap { $0.allMedia }
        if let mediaKind, !allMedia.contains(where: { $0.kind == mediaKind }) {
            return false
        }

        let tokens = normalized(query).split(separator: " ")
        guard !tokens.isEmpty else { return true }

        let mediaText = allMedia.flatMap { media in
            [media.fileName, media.caption, media.kind.title, boat.mediaFolderName(for: media) ?? ""]
        }
        let workText = boat.works.flatMap { work in
            [work.title, work.description]
        }
        let fields = [
            boat.name,
            boat.boatType,
            boat.builder,
            boat.year.map { String($0) } ?? "",
            boat.lengthMeters.map { String($0) } ?? "",
            boat.location,
            boat.description,
            boat.tags.joined(separator: " "),
            boat.mediaFolders.map { $0.name }.joined(separator: " "),
            mediaText.joined(separator: " "),
            workText.joined(separator: " ")
        ]
        let haystack = normalized(fields.joined(separator: " "))
        return tokens.allSatisfy { token in
            haystack.range(of: String(token)) != nil
        }
    }

    public static func filtered(
        _ boats: [BoatRecord],
        query: String,
        mediaKind: BoatMediaKind? = nil
    ) -> [BoatRecord] {
        boats
            .filter { matches($0, query: query, mediaKind: mediaKind) }
            .sorted { left, right in
                if left.updatedAt == right.updatedAt {
                    return left.name < right.name
                }
                return left.updatedAt > right.updatedAt
            }
    }
}
