import SwiftUI
import AppKit
import CoreGraphics
import HullGeometry

/// Dimensions réelles de la coque affichées dans le cartouche (mètres quand
/// l'échelle est calibrée, unités du maillage sinon).
struct SheetDimensions {
    var length: Double
    var width: Double
    var height: Double
    var unitLabel: String
}

/// Géométrie d'une planche de plans, en coordonnées page (origine en haut à
/// gauche, unités = points PDF). Partagée par l'aperçu SwiftUI et l'export PDF
/// vectoriel : les deux rendent exactement les mêmes primitives.
struct PlanSheetDrawing {
    var pageSize: CGSize
    var strokes: [(points: [CGPoint], color: NSColor, width: CGFloat)] = []
    var texts: [(string: String, point: CGPoint, size: CGFloat, color: NSColor, bold: Bool)] = []
    var frames: [(rect: CGRect, color: NSColor, width: CGFloat)] = []

    /// Bornes de la coque dans le repère modèle (X longueur, Y largeur,
    /// Z hauteur), déduites de toutes les familles de courbes.
    private struct HullBounds {
        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        var minZ = Double.infinity, maxZ = -Double.infinity

        mutating func include(x: Double? = nil, y: Double? = nil, z: Double? = nil) {
            if let x { minX = min(minX, x); maxX = max(maxX, x) }
            if let y { minY = min(minY, y); maxY = max(maxY, y) }
            if let z { minZ = min(minZ, z); maxZ = max(maxZ, z) }
        }

        var isUsable: Bool {
            minX.isFinite && minY.isFinite && minZ.isFinite
                && minX < maxX && minY < maxY && minZ < maxZ
        }
        var centerX: Double { (minX + maxX) / 2 }
        var centerY: Double { (minY + maxY) / 2 }
        var centerZ: Double { (minZ + maxZ) / 2 }
        var spanX: Double { max(maxX - minX, 1e-6) }
        var spanY: Double { max(maxY - minY, 1e-6) }
        var spanZ: Double { max(maxZ - minZ, 1e-6) }
    }

    /// Découpe une polyligne 2D par le demi-plan « coordonnée `axis` >= 0 »
    /// (demi-coque), en insérant les points d'intersection avec l'axe pour une
    /// coupe nette. Renvoie les morceaux résultats :
    /// - polyligne ouverte : plusieurs morceaux ouverts possibles ;
    /// - polygone fermé : un seul polygone (non refermé dans le tableau).
    static func clipHalfPlane(
        _ points: [SIMD2<Double>],
        axis: Int,
        closed: Bool
    ) -> [[SIMD2<Double>]] {
        guard points.count >= 2 else { return points.isEmpty ? [] : [points] }
        func coord(_ p: SIMD2<Double>) -> Double { axis == 0 ? p.x : p.y }
        func withCoord(_ p: SIMD2<Double>, _ value: Double) -> SIMD2<Double> {
            axis == 0 ? SIMD2(value, p.y) : SIMD2(p.x, value)
        }
        func intersect(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> SIMD2<Double> {
            let ca = coord(a), cb = coord(b)
            let t = ca == cb ? 0 : ca / (ca - cb)
            return withCoord(a + (b - a) * t, 0)
        }
        if closed {
            // Sutherland–Hodgman contre le demi-plan.
            var output: [SIMD2<Double>] = []
            for i in points.indices {
                let current = points[i]
                let previous = points[(i - 1 + points.count) % points.count]
                let currentIn = coord(current) >= 0
                let previousIn = coord(previous) >= 0
                if currentIn {
                    if !previousIn { output.append(intersect(previous, current)) }
                    output.append(current)
                } else if previousIn {
                    output.append(intersect(previous, current))
                }
            }
            return output.isEmpty ? [] : [output]
        }
        var runs: [[SIMD2<Double>]] = []
        var current: [SIMD2<Double>] = []
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            let aIn = coord(a) >= 0, bIn = coord(b) >= 0
            switch (aIn, bIn) {
            case (true, true):
                if current.isEmpty { current.append(a) }
                current.append(b)
            case (true, false):
                if current.isEmpty { current.append(a) }
                current.append(intersect(a, b))
                runs.append(current); current = []
            case (false, true):
                current = [intersect(a, b), b]
            case (false, false):
                if !current.isEmpty { runs.append(current); current = [] }
            }
        }
        if !current.isEmpty { runs.append(current) }
        return runs.filter { $0.count >= 2 }
    }

    /// Construit la planche « plan de formes » : profil et demi-largeur dans
    /// la colonne de gauche, titre, plan de couples et cartouche dans la
    /// colonne de droite — sur le modèle des plans de formes classiques. Les
    /// vues actives partagent la MÊME échelle et une grille de construction
    /// commune. Chaque vue, la grille, les diagonales et les cotes sont
    /// activables pour finir la composition avant export.
    static func build(
        stations: [HullSection],
        waterlines: [HullSection],
        buttocks: [HullSection],
        diagonals: [HullSection] = [],
        layout: AppModel.PageLayout,
        scaleNote: String,
        dimensions: SheetDimensions? = nil
    ) -> PlanSheetDrawing {
        var drawing = PlanSheetDrawing(pageSize: layout.pageSize)
        let page = layout.pageSize
        let margin = layout.marginPoints
        let content = CGRect(
            x: margin, y: margin,
            width: page.width - 2 * margin, height: page.height - 2 * margin
        )
        guard content.width > 40, content.height > 40 else { return drawing }

        // --- Zones : colonne gauche (profil + demi-largeur) et colonne
        // droite sur toute la hauteur (titre, couples, cartouche). ---
        let rightWidth = content.width * CGFloat(layout.rightColumnShare)
        let leftWidth = content.width - rightWidth
        let columnX = content.maxX - rightWidth
        let leftX = content.minX

        let profileZone: CGRect?
        let halfBreadthZone: CGRect?
        switch (layout.showProfile, layout.showHalfBreadth) {
        case (true, true):
            let profileHeight = content.height * CGFloat(layout.profileShare)
            profileZone = CGRect(x: leftX, y: content.minY, width: leftWidth, height: profileHeight)
            halfBreadthZone = CGRect(
                x: leftX, y: content.minY + profileHeight,
                width: leftWidth, height: content.height - profileHeight
            )
        case (true, false):
            profileZone = CGRect(x: leftX, y: content.minY, width: leftWidth, height: content.height)
            halfBreadthZone = nil
        case (false, true):
            profileZone = nil
            halfBreadthZone = CGRect(x: leftX, y: content.minY, width: leftWidth, height: content.height)
        case (false, false):
            profileZone = nil
            halfBreadthZone = nil
        }

        let titleHeight: CGFloat = 46
        let cartoucheHeight = layout.showCartouche ? max(66, content.height * 0.22) : 0
        let titleZone = CGRect(x: columnX, y: content.minY, width: rightWidth, height: titleHeight)
        let bodyZone = layout.showBodyPlan
            ? CGRect(
                x: columnX, y: content.minY + titleHeight, width: rightWidth,
                height: max(content.height - titleHeight - cartoucheHeight, 20)
            )
            : nil
        let cartouche = CGRect(
            x: columnX, y: content.maxY - cartoucheHeight, width: rightWidth, height: cartoucheHeight
        )

        // --- Titre (haut de la colonne droite) ---
        if !layout.title.isEmpty {
            drawing.texts.append((
                layout.title, CGPoint(x: titleZone.minX, y: titleZone.minY + 2), 13, .black, true
            ))
        }
        if !scaleNote.isEmpty {
            drawing.texts.append((
                scaleNote, CGPoint(x: titleZone.minX, y: titleZone.minY + 21), 8, .darkGray, false
            ))
        }

        // --- Cartouche (bas de la colonne droite) ---
        if layout.showCartouche {
            drawing.frames.append((cartouche, .black, 1))
            var y = cartouche.minY + 8
            func line(_ text: String, size: CGFloat = 9) {
                guard !text.isEmpty else { return }
                drawing.texts.append((text, CGPoint(x: cartouche.minX + 8, y: y), size, .black, false))
                y += size + 5
            }
            if let dimensions {
                line(String(format: "Longueur : %.2f %@", dimensions.length, dimensions.unitLabel))
                line(String(format: "Largeur : %.2f %@", dimensions.width, dimensions.unitLabel))
                line(String(format: "Hauteur : %.2f %@", dimensions.height, dimensions.unitLabel))
            } else {
                line(scaleNote, size: 8)
            }
            line(layout.cartoucheNotes, size: 8)
            line("Photo2plan", size: 8)
        }

        // --- Bornes modèle communes à toutes les vues ---
        var bounds = HullBounds()
        for station in stations {
            bounds.include(x: station.position)
            for point in station.points { bounds.include(y: point.x, z: point.y) }
        }
        for waterline in waterlines {
            bounds.include(z: waterline.position)
            for point in waterline.points { bounds.include(x: point.x, y: point.y) }
        }
        for buttock in buttocks {
            bounds.include(y: buttock.position)
            for point in buttock.points { bounds.include(x: point.x, z: point.y) }
        }
        let inverseSqrt2 = 1.0 / sqrt(2.0)
        for diagonal in diagonals {
            for point in diagonal.points {
                // Même inverse de projection que la vue 3D : y = (d+v)/√2, z = (d-v)/√2.
                let d = diagonal.position, v = point.y
                bounds.include(x: point.x, y: (d + v) * inverseSqrt2, z: (d - v) * inverseSqrt2)
            }
        }
        // Demi-coque : on ne cadre que la moitié tribord (Y >= 0) pour que la
        // vue soit centrée sur la moitié réellement dessinée, comme sur un plan
        // de formes classique (axe de centre en bord de vue).
        if layout.showHalfHull, bounds.maxY > 0 {
            bounds.minY = max(bounds.minY, 0)
        }
        guard bounds.isUsable else { return drawing }

        // --- Échelle unique partagée par les vues ACTIVES ---
        var ratios: [Double] = []
        if let zone = profileZone {
            ratios.append(Double(zone.width) / bounds.spanX)
            ratios.append(Double(zone.height) / bounds.spanZ)
        }
        if let zone = halfBreadthZone {
            ratios.append(Double(zone.width) / bounds.spanX)
            ratios.append(Double(zone.height) / bounds.spanY)
        }
        if let zone = bodyZone {
            ratios.append(Double(zone.width) / bounds.spanY)
            ratios.append(Double(zone.height) / bounds.spanZ)
        }
        guard let fit = ratios.min().map({ $0 * 0.90 }), fit > 0, fit.isFinite else { return drawing }

        /// Projection modèle -> page : u vers la droite, v vers le HAUT
        /// (l'axe des y de la page est inversé), centrée dans la zone.
        func projection(zone: CGRect, uCenter: Double, vCenter: Double) -> (Double, Double) -> CGPoint {
            let zoneCenterX = Double(zone.midX), zoneCenterY = Double(zone.midY)
            return { u, v in
                CGPoint(
                    x: CGFloat(zoneCenterX + (u - uCenter) * fit),
                    y: CGFloat(zoneCenterY - (v - vCenter) * fit)
                )
            }
        }
        func closed(_ points: [CGPoint], _ isClosed: Bool) -> [CGPoint] {
            guard isClosed, let first = points.first else { return points }
            return points + [first]
        }

        let black = NSColor.black
        let grid = NSColor.systemRed.withAlphaComponent(0.22)
        let reference = NSColor.darkGray
        let red = NSColor.systemRed
        let showGrid = layout.showGrid

        // --- Profil : X (longueur) en abscisse, Z (hauteur) en ordonnée ---
        if let zone = profileZone {
            let profile = projection(zone: zone, uCenter: bounds.centerX, vCenter: bounds.centerZ)
            if showGrid {
                for station in stations {
                    drawing.strokes.append((
                        [profile(station.position, bounds.minZ), profile(station.position, bounds.maxZ)],
                        grid, 0.5
                    ))
                }
                for waterline in waterlines {
                    drawing.strokes.append((
                        [profile(bounds.minX, waterline.position), profile(bounds.maxX, waterline.position)],
                        grid, 0.5
                    ))
                }
            }
            for buttock in buttocks {
                let points = buttock.points.map { profile($0.x, $0.y) }
                drawing.strokes.append((closed(points, buttock.isClosed), black, 1.1))
            }
            if bounds.minZ < 0, bounds.maxZ > 0 {
                drawing.strokes.append((
                    [profile(bounds.minX, 0), profile(bounds.maxX, 0)], reference, 0.8
                ))
            }
            if layout.showLabels {
                for waterline in waterlines {
                    let anchor = profile(bounds.minX, waterline.position)
                    drawing.texts.append((
                        String(format: "%.2f", waterline.position),
                        CGPoint(x: anchor.x - 25, y: anchor.y - 3), 6, .darkGray, false
                    ))
                }
            }
        }

        // --- Demi-largeur : X (longueur), Y (largeur) ---
        if let zone = halfBreadthZone {
            let halfBreadth = projection(zone: zone, uCenter: bounds.centerX, vCenter: bounds.centerY)
            if showGrid {
                for station in stations {
                    drawing.strokes.append((
                        [halfBreadth(station.position, bounds.minY), halfBreadth(station.position, bounds.maxY)],
                        grid, 0.5
                    ))
                }
                for buttock in buttocks {
                    drawing.strokes.append((
                        [halfBreadth(bounds.minX, buttock.position), halfBreadth(bounds.maxX, buttock.position)],
                        grid, 0.5
                    ))
                }
            }
            for waterline in waterlines {
                if layout.showHalfHull {
                    // Demi-coque : on ne garde que la moitié tribord (Y >= 0).
                    for piece in Self.clipHalfPlane(waterline.points, axis: 1, closed: waterline.isClosed) {
                        let points = piece.map { halfBreadth($0.x, $0.y) }
                        drawing.strokes.append((waterline.isClosed ? closed(points, true) : points, black, 1.1))
                    }
                } else {
                    let points = waterline.points.map { halfBreadth($0.x, $0.y) }
                    drawing.strokes.append((closed(points, waterline.isClosed), black, 1.1))
                }
            }
            if layout.showDiagonals {
                for diagonal in diagonals {
                    let d = diagonal.position
                    // Courbe rabattue sur la demi-largeur : projection (X, Y).
                    let model = diagonal.points.map { SIMD2($0.x, (d + $0.y) * inverseSqrt2) }
                    if layout.showHalfHull {
                        for piece in Self.clipHalfPlane(model, axis: 1, closed: diagonal.isClosed) {
                            let points = piece.map { halfBreadth($0.x, $0.y) }
                            drawing.strokes.append((diagonal.isClosed ? closed(points, true) : points, red, 1.3))
                        }
                    } else {
                        let points = model.map { halfBreadth($0.x, $0.y) }
                        drawing.strokes.append((closed(points, diagonal.isClosed), red, 1.3))
                    }
                }
            }
            if bounds.minY < 0, bounds.maxY > 0 {
                drawing.strokes.append((
                    [halfBreadth(bounds.minX, 0), halfBreadth(bounds.maxX, 0)], reference, 0.8
                ))
            }
            if layout.showLabels {
                for station in stations {
                    let anchor = halfBreadth(station.position, bounds.minY)
                    drawing.texts.append((
                        String(format: "%.2f", station.position),
                        CGPoint(x: anchor.x - 8, y: anchor.y + 7), 6, .darkGray, false
                    ))
                }
            }
        }

        // --- Plan de couples : Y (largeur), Z (hauteur) ---
        if let zone = bodyZone {
            let body = projection(zone: zone, uCenter: bounds.centerY, vCenter: bounds.centerZ)
            if showGrid {
                for waterline in waterlines {
                    drawing.strokes.append((
                        [body(bounds.minY, waterline.position), body(bounds.maxY, waterline.position)],
                        grid, 0.5
                    ))
                }
                for buttock in buttocks {
                    drawing.strokes.append((
                        [body(buttock.position, bounds.minZ), body(buttock.position, bounds.maxZ)],
                        grid, 0.5
                    ))
                }
            }
            for station in stations {
                if layout.showHalfHull {
                    // Demi-coque : moitié tribord (Y >= 0) du plan de couples.
                    for piece in Self.clipHalfPlane(station.points, axis: 0, closed: station.isClosed) {
                        let points = piece.map { body($0.x, $0.y) }
                        drawing.strokes.append((station.isClosed ? closed(points, true) : points, black, 1.1))
                    }
                } else {
                    let points = station.points.map { body($0.x, $0.y) }
                    drawing.strokes.append((closed(points, station.isClosed), black, 1.1))
                }
            }
            if layout.showDiagonals {
                // Diagonales sur le plan de couples : TRACE du plan diagonal
                // (droite à 45°, y + z = d·√2) + courbe projetée, comme sur un
                // plan de formes classique pour contrôler la fairness.
                for diagonal in diagonals {
                    let d = diagonal.position
                    let c = d * sqrt(2.0)
                    var trace: [CGPoint] = []
                    for y in [bounds.minY, bounds.maxY] {
                        let z = c - y
                        if z >= bounds.minZ && z <= bounds.maxZ { trace.append(body(y, z)) }
                    }
                    for z in [bounds.minZ, bounds.maxZ] {
                        let y = c - z
                        if y >= bounds.minY && y <= bounds.maxY { trace.append(body(y, z)) }
                    }
                    if trace.count >= 2 {
                        drawing.strokes.append(([trace[0], trace[1]], red, 1.0))
                    }
                    let projected = diagonal.points.map { point -> CGPoint in
                        let v = point.y
                        return body((d + v) * inverseSqrt2, (d - v) * inverseSqrt2)
                    }
                    drawing.strokes.append((
                        closed(projected, diagonal.isClosed), red.withAlphaComponent(0.6), 0.8
                    ))
                }
            }
            if bounds.minY < 0, bounds.maxY > 0 {
                drawing.strokes.append((
                    [body(0, bounds.minZ), body(0, bounds.maxZ)], reference, 0.8
                ))
            }
        }
        return drawing
    }
}

/// Aperçu SwiftUI de la planche, à l'échelle de la vue.
struct PlanSheetPreview: View {
    let drawing: PlanSheetDrawing

    var body: some View {
        Canvas { context, size in
            let fit = min(size.width / drawing.pageSize.width, size.height / drawing.pageSize.height)
            let offsetX = (size.width - drawing.pageSize.width * fit) / 2
            let offsetY = (size.height - drawing.pageSize.height * fit) / 2
            func transform(_ point: CGPoint) -> CGPoint {
                CGPoint(x: offsetX + point.x * fit, y: offsetY + point.y * fit)
            }
            let page = CGRect(origin: transform(.zero),
                              size: CGSize(width: drawing.pageSize.width * fit,
                                           height: drawing.pageSize.height * fit))
            context.fill(Path(page), with: .color(.white))
            context.stroke(Path(page), with: .color(.gray), lineWidth: 1)
            context.clip(to: Path(page))
            for frame in drawing.frames {
                let rect = CGRect(origin: transform(frame.rect.origin),
                                  size: CGSize(width: frame.rect.width * fit, height: frame.rect.height * fit))
                context.stroke(Path(rect), with: .color(Color(nsColor: frame.color)),
                               lineWidth: frame.width)
            }
            for stroke in drawing.strokes {
                guard let first = stroke.points.first else { continue }
                var path = Path()
                path.move(to: transform(first))
                for point in stroke.points.dropFirst() { path.addLine(to: transform(point)) }
                context.stroke(path, with: .color(Color(nsColor: stroke.color)),
                               lineWidth: max(stroke.width * fit, 0.5))
            }
            for text in drawing.texts {
                context.draw(
                    Text(text.string)
                        .font(.system(size: max(text.size * fit, 4),
                                      weight: text.bold ? .bold : .regular))
                        .foregroundStyle(Color(nsColor: text.color)),
                    at: transform(text.point), anchor: .topLeading
                )
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }
}

/// Export PDF vectoriel de la planche : une vue AppKit dessine les primitives
/// et `dataWithPDF(inside:)` les convertit en PDF vectoriel.
enum PlanSheetPDF {
    enum Error: Swift.Error { case cannotCreate }

    private final class SheetView: NSView {
        var drawing: PlanSheetDrawing?
        override var isFlipped: Bool { true } // coordonnées page : origine en haut

        override func draw(_ dirtyRect: NSRect) {
            guard let drawing else { return }
            NSColor.white.setFill()
            NSBezierPath(rect: bounds).fill()
            for frame in drawing.frames {
                frame.color.setStroke()
                let path = NSBezierPath(rect: frame.rect)
                path.lineWidth = frame.width
                path.stroke()
            }
            for stroke in drawing.strokes {
                guard let first = stroke.points.first else { continue }
                stroke.color.setStroke()
                let path = NSBezierPath()
                path.move(to: first)
                for point in stroke.points.dropFirst() { path.line(to: point) }
                path.lineWidth = stroke.width
                path.stroke()
            }
            for text in drawing.texts {
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(
                        ofSize: text.size, weight: text.bold ? .bold : .regular
                    ),
                    .foregroundColor: text.color
                ]
                (text.string as NSString).draw(at: text.point, withAttributes: attributes)
            }
        }
    }

    static func write(_ drawing: PlanSheetDrawing, to url: URL) throws {
        let view = SheetView(frame: CGRect(origin: .zero, size: drawing.pageSize))
        view.drawing = drawing
        let data = view.dataWithPDF(inside: view.bounds)
        guard !data.isEmpty else { throw Error.cannotCreate }
        try data.write(to: url)
    }
}
