import SwiftUI
import BoatLibraryUI

struct ContentView: View {
    @State private var model = AppModel()
    @State private var libraryStore = BoatLibraryStore()
    @State private var selection: Workspace?

    private enum Workspace: Hashable {
        case library
        case step(AppModel.Step)
    }

    private var doneCount: Int {
        AppModel.Step.allCases.filter { model.isStepDone($0) }.count
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .tint(.teal)
    }

    private var sidebar: some View {
        List(selection: $selection) {
            Section("Bibliothèque") {
                LibrarySidebarRowView(count: libraryStore.boats.count)
                    .tag(Workspace.library)
            }
            Section("Pipeline") {
                ForEach(AppModel.Step.allCases) { step in
                    SidebarRowView(step: step, model: model)
                        .tag(Workspace.step(step))
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Avancement")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(doneCount)/\(AppModel.Step.allCases.count)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: Double(doneCount), total: Double(AppModel.Step.allCases.count))
                    .tint(.teal)
            }
            .padding(12)
            .background(.bar)
        }
        .navigationTitle("Photo2plan")
        .navigationSubtitle("Plans navals et base de bateaux")
    }

    @ViewBuilder
    private var detail: some View {
        switch selection ?? .step(.capture) {
        case .library:
            BoatLibraryView(store: libraryStore)
        case .step(let step):
            stepDetail(step)
        }
    }

    @ViewBuilder
    private func stepDetail(_ step: AppModel.Step) -> some View {
        switch step {
        case .capture: CaptureStepView(model: model)
        case .photogrammetry: PhotogrammetryStepView(model: model)
        case .mesh: MeshStepView(model: model)
        case .plans: PlansStepView(model: model)
        case .fairing: FairingStepView(model: model)
        case .exportStep: ExportStepView(model: model)
        }
    }
}

struct LibrarySidebarRowView: View {
    let count: Int

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.teal.opacity(0.16))
                Image(systemName: "books.vertical")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.teal)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text("Le Port")
                    .font(.callout)
                    .fontWeight(.medium)
                Text("\(count) fiche(s) · médias et recherche")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }
}

struct SidebarRowView: View {
    let step: AppModel.Step
    let model: AppModel

    private var isDone: Bool { model.isStepDone(step) }

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(step.tint.opacity(isDone ? 0.28 : 0.16))
                Image(systemName: step.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(step.tint)
            }
            .frame(width: 28, height: 28)
            .overlay(alignment: .topTrailing) {
                if isDone {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.green)
                        .background(Circle().fill(Color(nsColor: .controlBackgroundColor)))
                        .offset(x: 6, y: -5)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                    .font(.callout)
                    .fontWeight(.medium)
                Text(model.stepSubtitle(step))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }
}
