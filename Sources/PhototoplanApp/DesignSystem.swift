import SwiftUI

struct StepHeader: View {
    let step: AppModel.Step
    let model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(step.tint.gradient)
                Image(systemName: step.symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 2) {
                Text(step.name)
                    .font(.title2)
                    .bold()
                Text(model.stepSubtitle(step))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
    }
}

struct StatusFooterView: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            if model.isProcessing {
                ProgressView()
                    .controlSize(.small)
            }
            Text(model.statusMessage)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }
}
