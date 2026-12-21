import SwiftUI

extension View {
    /// Texte secondaire de petite taille partagé par les deux applications.
    public func captionSecondary() -> some View {
        font(.caption)
            .foregroundStyle(.secondary)
    }

    public func cardBackground() -> some View {
        self
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35))
            )
    }
}
