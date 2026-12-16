import Foundation

// MARK: - Før/etter (samme algoritme som eqcore.py: deviation_db, rms_to_target, octave_deviation)

/// Sammenligner kurver mot målkurven, med nivået (volumet) fjernet.
public enum Compare {
    /// Oktavene som vises i før/etter-tabellen.
    public static let octaveCenters: [Double] = [63, 125, 250, 500, 1000, 2000, 4000, 8000]

    /// Avvik fra målkurven på hele gitteret, med snittet i lo–hi trukket fra.
    public static func deviation(_ curve: [Double], target: [Double],
                                 lo: Double = EQConst.fitLo, hi: Double = EQConst.fitHi) -> [Double] {
        let F = EQConst.freqs
        let d: [Double] = zip(curve, target).map { $0 - $1 }
        var sum = 0.0, n = 0
        for i in F.indices where F[i] >= lo && F[i] <= hi { sum += d[i]; n += 1 }
        let mean: Double = n > 0 ? sum / Double(n) : 0
        return d.map { $0 - mean }
    }

    /// RMS-avvik fra målkurven i lo–hi etter at nivået er fjernet (samme mål som tilpasningen bruker).
    public static func rms(_ curve: [Double], target: [Double],
                           lo: Double = EQConst.fitLo, hi: Double = EQConst.fitHi) -> Double {
        let F = EQConst.freqs
        let d = deviation(curve, target: target, lo: lo, hi: hi)
        var sum = 0.0, n = 0
        for i in F.indices where F[i] >= lo && F[i] <= hi { sum += d[i] * d[i]; n += 1 }
        return n > 0 ? sqrt(sum / Double(n)) : 0
    }

    /// Gjennomsnittlig avvik per oktav rundt `octaveCenters` (positivt = for sterkt).
    /// nil når oktaven ligger utenfor lo–hi.
    public static func octaves(_ curve: [Double], target: [Double],
                               lo: Double = EQConst.fitLo, hi: Double = EQConst.fitHi) -> [Double?] {
        let F = EQConst.freqs
        let d = deviation(curve, target: target, lo: lo, hi: hi)
        return octaveCenters.map { fc in
            let a = max(lo, fc / 2.0.squareRoot()), b = min(hi, fc * 2.0.squareRoot())
            var sum = 0.0, n = 0
            for i in F.indices where F[i] >= a && F[i] < b { sum += d[i]; n += 1 }
            return n > 0 ? sum / Double(n) : nil
        }
    }
}
