import Foundation

// MARK: - Biquad (RBJ) som dB-kurve

public enum Biquad {
    public enum Kind: String, Codable { case peak, lowshelf, highshelf }

    public static func db(_ kind: Kind, f0: Double, gain: Double, q: Double,
                          freqs: [Double] = EQConst.freqs) -> [Double] {
        let A = pow(10, gain / 40)
        let w0 = 2 * Double.pi * f0 / EQConst.fs
        let cw = cos(w0), sw = sin(w0), alpha = sw / (2 * q)
        // Delt opp i enkle, typede ledd: lange uttrykk i én liste blir for tunge for
        // typesjekken i Swift Playgrounds.
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        let ap1: Double = A + 1
        let am1: Double = A - 1
        switch kind {
        case .peak:
            b0 = 1 + alpha * A; b1 = -2 * cw; b2 = 1 - alpha * A
            a0 = 1 + alpha / A; a1 = -2 * cw; a2 = 1 - alpha / A
        case .lowshelf:
            let sa: Double = 2 * sqrt(A) * alpha
            let pc: Double = ap1 - am1 * cw      // (A+1) - (A-1)cos
            let mc: Double = ap1 + am1 * cw      // (A+1) + (A-1)cos
            b0 = A * (pc + sa)
            b1 = 2 * A * (am1 - ap1 * cw)
            b2 = A * (pc - sa)
            a0 = mc + sa
            a1 = -2 * (am1 + ap1 * cw)
            a2 = mc - sa
        case .highshelf:
            let sa: Double = 2 * sqrt(A) * alpha
            let pc: Double = ap1 + am1 * cw      // (A+1) + (A-1)cos
            let mc: Double = ap1 - am1 * cw      // (A+1) - (A-1)cos
            b0 = A * (pc + sa)
            b1 = -2 * A * (am1 + ap1 * cw)
            b2 = A * (pc - sa)
            a0 = mc + sa
            a1 = 2 * (am1 - ap1 * cw)
            a2 = mc - sa
        }
        let b: [Double] = [b0, b1, b2], a: [Double] = [a0, a1, a2]
        return freqs.map { f in
            let w = 2 * Double.pi * f / EQConst.fs
            // z^-1 = e^{-jw}
            let c1 = cos(w), s1 = -sin(w), c2 = cos(2 * w), s2 = -sin(2 * w)
            let nr: Double = b[0] + b[1] * c1 + b[2] * c2
            let ni: Double = b[1] * s1 + b[2] * s2
            let dr: Double = a[0] + a[1] * c1 + a[2] * c2
            let di: Double = a[1] * s1 + a[2] * s2
            let num: Double = nr * nr + ni * ni
            let den: Double = dr * dr + di * di
            return 10 * log10(num / den)
        }
    }
}

// MARK: - Bilprofiler

public struct Band: Codable, Identifiable, Hashable {
    public var id: String { name }
    public var name: String
    public var guessKind: Biquad.Kind
    public var guessF0: Double
    public var guessQ: Double
    /// dB per glidebryter-trinn, målt i bilen/rommet. nil = bruk gjetning.
    public var measuredShapePerStep: [Double]?
    /// Eget glidebryterområde for dette båndet. nil = profilens område.
    public var vmin: Double?
    public var vmax: Double?

    public init(name: String, guessKind: Biquad.Kind, guessF0: Double, guessQ: Double,
                measuredShapePerStep: [Double]? = nil, vmin: Double? = nil, vmax: Double? = nil) {
        self.name = name; self.guessKind = guessKind; self.guessF0 = guessF0; self.guessQ = guessQ
        self.measuredShapePerStep = measuredShapePerStep
        self.vmin = vmin; self.vmax = vmax
    }
}

public struct EQProfile: Codable, Identifiable, Hashable {
    public var id: String { key }
    public var key: String
    public var title: String
    public var vmin: Double
    public var vmax: Double
    public var step: Double
    public var bands: [Band]
    public var bassDefault: Double = 6
    public var tiltDefault: Double = 1
    public var fitLo: Double = EQConst.fitLo
    public var room: Bool = false

    public init(key: String, title: String, vmin: Double, vmax: Double, step: Double, bands: [Band],
                bassDefault: Double = 6, tiltDefault: Double = 1, fitLo: Double = EQConst.fitLo, room: Bool = false) {
        self.key = key; self.title = title; self.vmin = vmin; self.vmax = vmax; self.step = step; self.bands = bands
        self.bassDefault = bassDefault; self.tiltDefault = tiltDefault; self.fitLo = fitLo; self.room = room
    }

    /// Bilprofiler (CarEQ). Stueprofiler ligger i RoomEQ (EQProfile.rooms).
    /// NB: e-Golf-området er antatt og må kontrolleres i bilen.
    public static let cars: [EQProfile] = [
        // Tesla: 6 bånd (sjekket i bilen 14.12.2026). SUB −5,5…+6 (under −5,5 er «Demp», brukes aldri),
        // resten −8…+8, trinn 0,5 (alt sjekket i bilen). Båndformene er gjetninger til de er målt.
        EQProfile(key: "tesla-premium", title: "Tesla Model Y (premium)", vmin: -8, vmax: 8, step: 0.5, bands: [
            Band(name: "Sub", guessKind: .lowshelf, guessF0: 50, guessQ: 0.7, vmin: -5.5, vmax: 6),
            Band(name: "Bass", guessKind: .lowshelf, guessF0: 100, guessQ: 0.7),
            Band(name: "Lav mellomtone", guessKind: .peak, guessF0: 250, guessQ: 0.9),
            Band(name: "Mellomtone", guessKind: .peak, guessF0: 1000, guessQ: 0.9),
            Band(name: "Høy mellomtone", guessKind: .peak, guessF0: 3500, guessQ: 0.9),
            Band(name: "Diskant", guessKind: .highshelf, guessF0: 10000, guessQ: 0.7),
        ]),
        EQProfile(key: "egolf", title: "VW e-Golf (Discover Pro)", vmin: -9, vmax: 9, step: 1, bands: [
            Band(name: "Bass", guessKind: .lowshelf, guessF0: 100, guessQ: 0.7),
            Band(name: "Mellomtone", guessKind: .peak, guessF0: 1000, guessQ: 0.5),
            Band(name: "Diskant", guessKind: .highshelf, guessF0: 8000, guessQ: 0.7),
        ]),
    ]

    public func shape(_ b: Band) -> [Double] {
        b.measuredShapePerStep ?? Biquad.db(b.guessKind, f0: b.guessF0, gain: step, q: b.guessQ)
    }

    /// Glidebryterområdet for ett bånd: eget område hvis satt, ellers profilens.
    public func range(_ b: Band) -> (min: Double, max: Double) { (b.vmin ?? vmin, b.vmax ?? vmax) }

    public var limits: [(min: Double, max: Double)] { bands.map(range) }

    /// Samme område for alle bånd (overstyrer egne områder per bånd).
    public mutating func setRange(vmin: Double, vmax: Double, step: Double) {
        self.vmin = vmin; self.vmax = vmax; self.step = step
        for i in bands.indices { bands[i].vmin = nil; bands[i].vmax = nil }
    }

    /// Samme bånd (navn og rekkefølge) som en annen profil – brukes for å oppdage utdaterte lagrede økter.
    public func sameBands(as other: EQProfile) -> Bool { bands.map(\.name) == other.bands.map(\.name) }

    public var allBandsMeasured: Bool { bands.allSatisfy { $0.measuredShapePerStep != nil } }
}

// MARK: - Målkurve

public enum Target {
    /// Bassløft (shelf ved 120 Hz) og fall over 1 kHz.
    public static func db(bassBoost: Double = 6, tiltPerOct: Double = 1) -> [Double] {
        let shelf = bassBoost != 0 ? Biquad.db(.lowshelf, f0: 120, gain: bassBoost, q: 0.6)
                                   : [Double](repeating: 0, count: EQConst.freqs.count)
        return zip(EQConst.freqs, shelf).map { f, s in s - tiltPerOct * max(0, log2(f / 1000)) }
    }

    /// Egen målkurve fra punkter (frekvens, dB), interpolert i log-frekvens. Nivået spiller ingen rolle.
    public static func db(points: [Curve.Point]) -> [Double] { Curve.onGrid(points) }

    /// Frekvensene en egen målkurve starter med i appen (punktene hentes fra kurven som gjelder da).
    public static let editorFrequencies: [Double] = [20, 40, 80, 160, 315, 630, 1250, 2500, 5000, 10000, 20000]

    /// Punktene til en kurve på gitteret, lest av ved gitte frekvenser (nærmeste gitterpunkt).
    public static func points(from curve: [Double], at freqs: [Double] = editorFrequencies) -> [Curve.Point] {
        let F = EQConst.freqs
        return freqs.map { f in
            var best = 0
            for i in F.indices where abs(log(F[i] / f)) < abs(log(F[best] / f)) { best = i }
            return Curve.Point(hz: f, db: (curve[best] * 10).rounded() / 10)
        }
    }
}

/// Ferdige målkurver (samme som TARGET_PRESETS i eqcore.py). `standard` bruker profilens verdier.
public enum TargetPreset: String, CaseIterable, Codable, Identifiable {
    case standard, flat, littBass = "litt-bass"
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .standard: return "Standard"
        case .flat: return "Flat"
        case .littBass: return "Litt bass"
        }
    }
    /// (bassløft, diskantfall) for profilen.
    public func values(for p: EQProfile) -> (bass: Double, tilt: Double) {
        switch self {
        case .standard: return (p.bassDefault, p.tiltDefault)
        case .flat: return (0, 0)
        case .littBass: return (3, 0.5)
        }
    }
}

// MARK: - Tilpasning (samme algoritme som careq.py: fit_eq)

public struct FitResult: Codable, Hashable {
    public var steps: [Int]
    public var values: [Double]
    public var rmsBefore: Double
    public var rmsAfter: Double
    public var levelOffset: Double
    public var corrected: [Double]
}

public enum Fitter {
    public static func fit(measured: [Double], target: [Double], shapes: [[Double]],
                           vmin: Double, vmax: Double, step: Double,
                           lo: Double = EQConst.fitLo, hi: Double = EQConst.fitHi,
                           limits: [(min: Double, max: Double)]? = nil) -> FitResult {
        let idx = EQConst.freqs.indices.filter { EQConst.freqs[$0] >= lo && EQConst.freqs[$0] <= hi }
        let m = idx.map { measured[$0] }, t = idx.map { target[$0] }
        let S = shapes.map { s in idx.map { s[$0] } }
        let nk = shapes.count, np = idx.count
        // Område per bånd (limits), ellers vmin/vmax for alle
        let lim = limits ?? Array(repeating: (min: vmin, max: vmax), count: nk)
        precondition(lim.count == nk, "limits må ha ett område per bånd")
        // Avrunding «half to even», som round() og np.round i Python.
        let smin = lim.map { ($0.min / step).rounded(.toNearestOrEven) }
        let smax = lim.map { ($0.max / step).rounded(.toNearestOrEven) }

        func residual(_ g: [Double]) -> [Double] {
            var r = (0..<np).map { m[$0] - t[$0] }
            for k in 0..<nk where g[k] != 0 { for i in 0..<np { r[i] += g[k] * S[k][i] } }
            return r
        }
        func mean(_ v: [Double]) -> Double { v.reduce(0.0, +) / Double(v.count) }
        func cost(_ g: [Double]) -> (Double, Double) {
            let r = residual(g)
            let c = -mean(r)
            return (r.reduce(0.0) { $0 + ($1 + c) * ($1 + c) } / Double(np), c)
        }

        // Kontinuerlig koordinatsøk med klemming
        var g = (0..<nk).map { min(max(0, smin[$0]), smax[$0]) }
        let Sc = S.map { s -> [Double] in let mu = mean(s); return s.map { $0 - mu } }
        for _ in 0..<300 {
            for k in 0..<nk {
                var r = residual(g)
                let mu = mean(r)
                r = r.map { $0 - mu }
                let denom = Sc[k].reduce(0.0) { $0 + $1 * $1 }
                guard denom > 1e-12 else { continue }
                var num = 0.0
                for i in 0..<np { num += r[i] * Sc[k][i] }
                g[k] = min(max(g[k] - num / denom, smin[k]), smax[k])
            }
        }
        // Diskret finjustering
        var gi = (0..<nk).map { min(max(g[$0].rounded(.toNearestOrEven), smin[$0]), smax[$0]) }
        var best = cost(gi).0
        var improved = true
        while improved {
            improved = false
            for k in 0..<nk {
                for d in [-1.0, 1.0] {
                    var cand = gi
                    cand[k] = min(max(cand[k] + d, smin[k]), smax[k])
                    let c = cost(cand).0
                    if c < best - 1e-9 { best = c; gi = cand; improved = true }
                }
            }
        }
        let before = cost([Double](repeating: 0, count: nk)).0
        let (after, level) = cost(gi)
        var corrected = measured
        for k in 0..<nk { for i in corrected.indices { corrected[i] += gi[k] * shapes[k][i] } }
        return FitResult(steps: gi.map { Int($0) }, values: gi.map { $0 * step + 0 },
                         rmsBefore: sqrt(before), rmsAfter: sqrt(after), levelOffset: level, corrected: corrected)
    }
}
