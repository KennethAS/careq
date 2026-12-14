import Foundation
import EQCore

/// Plasseringsverktøy for stue. Samme algoritme som careq.py (placement_score, room_modes).
public struct PlacementScore: Codable, Hashable {
    public var bassRMS: Double
    public var worstNull: Double
    public var worstNullHz: Double
    public var worstPeak: Double
    public var worstPeakHz: Double
    public var spread: Double
    public var settings: [Double]
}

public enum Placement {
    public static let speedOfSound = 343.0

    public static func score(positions: [[Double]], profile: EQProfile, target: [Double],
                             hi: Double = 300) -> PlacementScore {
        let F = EQConst.freqs
        let lo = profile.fitLo
        let avg = Analysis.powerAverage(positions)
        let avg6 = Analysis.smooth(avg, fraction: 6)
        let avg3 = Analysis.smooth(avg, fraction: 3)
        let shapes = profile.bands.map(profile.shape)
        let res = Fitter.fit(measured: avg3, target: target, shapes: shapes,
                             vmin: profile.vmin, vmax: profile.vmax, step: profile.step, lo: lo,
                             limits: profile.limits)
        var eq = [Double](repeating: 0, count: F.count)
        for (k, s) in shapes.enumerated() { for i in eq.indices { eq[i] += Double(res.steps[k]) * s[i] } }

        let bass = F.indices.filter { F[$0] >= lo && F[$0] <= hi }
        let wide = F.indices.filter { F[$0] >= lo && F[$0] <= EQConst.fitHi }
        let level = wide.map { avg3[$0] + eq[$0] - target[$0] }.reduce(0.0, +) / Double(wide.count)
        let r = bass.map { avg6[$0] + eq[$0] - target[$0] - level }
        let oct = Analysis.smooth(avg6, fraction: 1)
        let rel = bass.map { avg6[$0] - oct[$0] }
        let iNull = rel.indices.min { rel[$0] < rel[$1] }!
        let iPeak = rel.indices.max { rel[$0] < rel[$1] }!

        var spread = 0.0
        if positions.count > 1 {
            let per = positions.map { Analysis.smooth($0, fraction: 6) }
            var acc = 0.0
            for i in bass {
                let v = per.map { $0[i] }
                let mu = v.reduce(0.0, +) / Double(v.count)
                acc += sqrt(v.reduce(0.0) { $0 + ($1 - mu) * ($1 - mu) } / Double(v.count))
            }
            spread = acc / Double(bass.count)
        }
        return PlacementScore(bassRMS: sqrt(r.reduce(0.0) { $0 + $1 * $1 } / Double(r.count)),
                              worstNull: rel[iNull], worstNullHz: F[bass[iNull]],
                              worstPeak: rel[iPeak], worstPeakHz: F[bass[iPeak]],
                              spread: spread, settings: res.values)
    }

    public struct Mode: Hashable { public let hz: Double; public let axis: String; public let order: Int }

    /// Aksiale modi under fmax (opptil 4. orden).
    public static func modes(length: Double, width: Double, height: Double,
                             fmax: Double = 200, maxOrder: Int = 4) -> [Mode] {
        var out: [Mode] = []
        for (name, d) in [("lengde", length), ("bredde", width), ("høyde", height)] where d > 0 {
            var n = 1
            while speedOfSound * Double(n) / (2 * d) <= fmax && n <= maxOrder {
                out.append(Mode(hz: speedOfSound * Double(n) / (2 * d), axis: name, order: n))
                n += 1
            }
        }
        return out.sorted { $0.hz < $1.hz }
    }

    /// Første kansellering fra refleksjon i nærmeste vegg (SBIR).
    public static func boundaryNull(distance: Double) -> Double { speedOfSound / (4 * distance) }

    /// Råd i klartekst, samme logikk som `careq.py room`.
    public static func advice(length: Double, width: Double, height: Double,
                              speakerWall: Double?, sideWall: Double?, listenerWall: Double?) -> [String] {
        var out: [String] = []
        let m = modes(length: length, width: width, height: height)
        for (i, a) in m.enumerated() {
            for b in m[(i + 1)...] where a.axis != b.axis && a.order <= 3 && b.order <= 3 && abs(a.hz - b.hz) / a.hz < 0.05 {
                // %@ unngås: String(format:) med Swift-strenger er upålitelig på Linux
                out.append("\(a.axis.capitalized) og \(b.axis) har modi nesten oppå hverandre (" +
                           String(format: "%.0f/%.0f Hz", a.hz, b.hz) + ") – ekstra sterk topp/hakk.")
            }
        }
        out.append(String(format: "Lytteplass: unngå midt i rommet på langs. Prøv rundt 38 %% av lengden fra en vegg (≈ %.2f m).", 0.38 * length))
        if let d = listenerWall, d > 0 {
            out.append(String(format: "Hodet %.2f m fra bakveggen gir hakk rundt %.0f Hz.", d, boundaryNull(distance: d)))
        }
        if let d = speakerWall, d > 0 {
            let f = boundaryNull(distance: d)
            out.append(String(format: "Høyttalerne %.2f m fra frontveggen gir hakk rundt %.0f Hz.", d, f))
            if f > 60 && f < 250 {
                out.append(String(format: "Det ligger midt i bassen. Prøv ≤ 0,3 m fra veggen (hakket flyttes over %.0f Hz) eller ≥ 1,2 m (ned til %.0f Hz).",
                                  boundaryNull(distance: 0.3), boundaryNull(distance: 1.2)))
            }
        }
        if let s = sideWall, s > 0 {
            out.append(String(format: "Avstand %.2f m til sidevegg gir hakk rundt %.0f Hz.", s, boundaryNull(distance: s)))
            if let d = speakerWall, abs(s - d) < 0.15 {
                out.append("Avstand til front- og sidevegg er nesten lik – hakkene forsterker hverandre. Gjør dem ulike.")
            }
        }
        return out
    }
}
