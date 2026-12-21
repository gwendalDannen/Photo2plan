import Foundation
import HullGeometry
import Fairing

/// Tableau de cotes au format CSV (format long) : chaque ligne donne un point
/// échantillonné d'une courbe, prêt à tracer à l'échelle réelle.
public enum OffsetsTable {
    public static func csv(from sections: [HullSection], samplesPerSection: Int = 24) -> String {
        csv(from: sections, scale: .identity, samplesPerSection: samplesPerSection)
    }

    /// `scale` exprime les cotes en mètres lorsque le maillage a été calibré.
    public static func csv(
        from sections: [HullSection],
        scale: HullScale,
        samplesPerSection: Int = 24
    ) -> String {
        var rows: [String] = ["kind,position_m,point_index,u_m,v_m"]
        for section in sections {
            let sampled = PolylineMath.resample(
                section.points,
                count: samplesPerSection,
                closed: section.isClosed
            )
            for (index, point) in sampled.enumerated() {
                rows.append(
                    "\(section.kind.rawValue),"
                        + String(format: "%.3f", scale.scaled(section.position)) + ","
                        + "\(index),"
                        + String(format: "%.3f", scale.scaled(point.x)) + ","
                        + String(format: "%.3f", scale.scaled(point.y))
                )
            }
        }
        return rows.joined(separator: "\n")
    }

    public static func csv(from lineSet: HullLineSet, samplesPerSection: Int = 24) -> String {
        csv(from: lineSet, scale: .identity, samplesPerSection: samplesPerSection)
    }

    public static func csv(
        from lineSet: HullLineSet,
        scale: HullScale,
        samplesPerSection: Int = 24
    ) -> String {
        let all = lineSet.stations + lineSet.waterlines + lineSet.buttocks + lineSet.diagonals
        return csv(from: all, scale: scale, samplesPerSection: samplesPerSection)
    }
}
