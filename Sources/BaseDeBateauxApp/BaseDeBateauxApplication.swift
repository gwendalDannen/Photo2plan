import SwiftUI
import BoatLibraryUI

struct LePortContentView: View {
    @State private var store = BoatLibraryStore()

    var body: some View {
        BoatLibraryView(store: store)
            .frame(minWidth: 900, minHeight: 650)
            .navigationTitle("Le Port")
    }
}

/// Point d'entrée autonome : aucune capture, photogrammétrie ou vue 3D n'est
/// initialisée. Seules la bibliothèque, les travaux et les exports sont chargés.
@main
struct LePortApplication: App {
    var body: some Scene {
        WindowGroup {
            LePortContentView()
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1240, height: 800)
    }
}
