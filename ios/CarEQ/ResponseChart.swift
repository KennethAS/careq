import SwiftUI
import Charts
import EQCore

/// Frekvensrespons: én eller flere målte kurver mot målkurven (stiplet, oransje).
/// Kurvene legges på målkurvens nivå. Den siste kurven i listen tegnes tykkest.
struct ResponseChart: View {
    let target: [Double]
    let curves: [(String, [Double], Color)]
    var height: CGFloat = 200
    /// false: målkurven tegnes ikke (kurvene legges likevel på dens nivå).
    var showTarget: Bool = true

    private struct Pt: Identifiable {
        let id: Int
        let series: String
        let f: Double
        let db: Double
        let width: CGFloat
        let dashed: Bool
    }

    private var points: [Pt] {
        let F = EQConst.freqs
        let sel: [Int] = F.indices.filter { F[$0] >= EQConst.fitLo && F[$0] <= EQConst.fitHi }
        var pts: [Pt] = []
        var n = 0
        for (ci, curve) in curves.enumerated() {
            let c: [Double] = curve.1
            guard c.count == F.count, target.count == F.count else { continue }
            var sum = 0.0
            for i in sel { sum += target[i] - c[i] }
            let off: Double = sum / Double(max(sel.count, 1))
            let w: CGFloat = ci == curves.count - 1 ? 2.6 : 1.6
            for i in stride(from: 0, to: F.count, by: 2) {
                pts.append(Pt(id: n, series: curve.0, f: F[i], db: c[i] + off, width: w, dashed: false))
                n += 1
            }
        }
        if showTarget && target.count == F.count {
            for i in stride(from: 0, to: F.count, by: 2) {
                pts.append(Pt(id: n, series: "Mål", f: F[i], db: target[i], width: 1.8, dashed: true))
                n += 1
            }
        }
        return pts
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            chart
            legend
        }
    }

    private var chart: some View {
        let pts = points
        let names: [String] = curves.map { $0.0 } + (showTarget ? ["Mål"] : [])
        let colors: [Color] = curves.map { $0.2 } + (showTarget ? [CQ.amber] : [])
        return Chart(pts) { p in
            LineMark(x: .value("Hz", p.f), y: .value("dB", p.db))
                .foregroundStyle(by: .value("Kurve", p.series))
                .lineStyle(StrokeStyle(lineWidth: p.width, dash: p.dashed ? [5, 4] : []))
        }
        .chartXScale(domain: 20.0...20000.0, type: .log)
        .chartYScale(domain: -20.0...15.0)
        .chartForegroundStyleScale(domain: names, range: colors)
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: [100.0, 1000.0, 10000.0]) { value in
                AxisGridLine().foregroundStyle(CQ.line)
                AxisValueLabel {
                    if let f = value.as(Double.self) {
                        Text(f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))")
                            .font(.caption2)
                            .foregroundStyle(CQ.muted)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: [-10.0, 0.0, 10.0]) { _ in
                AxisGridLine().foregroundStyle(CQ.line)
            }
        }
        .frame(height: height)
        .accessibilityLabel("Frekvensrespons")
    }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach(Array(curves.enumerated()), id: \.offset) { i, c in
                legendItem(c.0, c.2, thick: i == curves.count - 1)
            }
            if showTarget { legendItem("Mål", CQ.amber, thick: false) }
        }
        .font(.caption)
        .foregroundStyle(Color(cqHex: 0xA9B6C4))
    }

    private func legendItem(_ name: String, _ color: Color, thick: Bool) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 14, height: thick ? 3 : 2)
            Text(name)
        }
    }
}
