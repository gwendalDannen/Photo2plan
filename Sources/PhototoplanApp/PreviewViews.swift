import SwiftUI
import RealityKit
import HullGeometry

/// Dessin 2D des courbes navales, auto-ajusté à la vue, avec courbes de
/// référence en surimpression (comparaison avant/après lissage).
struct PlanCanvasView: View {
    let sections: [HullSection]
    var overlaySections: [HullSection] = []
    var overlayColor: Color = .gray

    var body: some View {
        Canvas { context, size in
            let allPoints = (sections + overlaySections).flatMap { $0.points }
            guard !allPoints.isEmpty else { return }

            let minX = allPoints.map { $0.x }.min() ?? 0
            let maxX = allPoints.map { $0.x }.max() ?? 1
            let minY = allPoints.map { $0.y }.min() ?? 0
            let maxY = allPoints.map { $0.y }.max() ?? 1
            let width = maxX - minX
            let height = maxY - minY
            guard width > 0, height > 0 else { return }

            let scale = min(size.width / width, size.height / height) * 0.9
            let offsetX = (size.width - width * scale) / 2
            let offsetY = (size.height - height * scale) / 2

            func transform(_ point: SIMD2<Double>) -> CGPoint {
                CGPoint(
                    x: offsetX + (point.x - minX) * scale,
                    y: size.height - (offsetY + (point.y - minY) * scale)
                )
            }

            // Deux couches de tracé identiques : référence grise puis courbes
            // colorées par famille.
            let layers: [(sections: [HullSection], color: (HullSection) -> Color, width: CGFloat)] = [
                (overlaySections, { _ in overlayColor }, 1),
                (sections, { Self.color(for: $0.kind) }, 1.5)
            ]
            for layer in layers {
                for section in layer.sections {
                    var points = section.points
                    if section.isClosed, let first = section.points.first {
                        points.append(first)
                    }
                    guard let first = points.first else { continue }
                    var path = Path()
                    path.move(to: transform(first))
                    for point in points.dropFirst() {
                        path.addLine(to: transform(point))
                    }
                    context.stroke(path, with: .color(layer.color(section)), lineWidth: layer.width)
                }
            }
        }
    }

    static func color(for kind: HullSection.Kind) -> Color {
        switch kind {
        case .station: return .blue
        case .waterline: return .teal
        case .buttock: return .orange
        case .diagonal: return .purple
        }
    }
}
