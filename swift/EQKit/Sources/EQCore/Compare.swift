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

// MARK: - Egen mikrofonkalibrering (samme algoritme som eqcore.py: derive_mic_calibration, format_calibration)

/// Kalibrering av en ukalibrert mikrofon (telefonens egen) mot en kalibrert (UMIK-1), målt på samme plass
/// og med samme volum.
public enum MicCalibration {
    /// Nivået settes til 0 dB i snitt i dette området.
    public static let norm: (lo: Double, hi: Double) = (200, 2000)
    /// Korreksjonen begrenses til ±15 dB.
    public static let limit: Double = 15

    /// reference: responser (dB) fra den kalibrerte mikrofonen, med kalibreringsfila trukket fra.
    /// test: ukorrigerte responser (dB) fra mikrofonen som skal kalibreres.
    /// Svaret har samme fortegn som en miniDSP-fil: det trekkes fra målinger med test-mikrofonen.
    public static func derive(reference: [[Double]], test: [[Double]], smoothing: Double = 6) -> [Double]? {
        guard !reference.isEmpty, !test.isEmpty else { return nil }
        let r = Analysis.smooth(Analysis.powerAverage(reference), fraction: smoothing)
        let t = Analysis.smooth(Analysis.powerAverage(test), fraction: smoothing)
        let d: [Double] = zip(t, r).map { $0 - $1 }
        let F = EQConst.freqs
        var sum = 0.0, n = 0
        for i in F.indices where F[i] >= norm.lo && F[i] <= norm.hi { sum += d[i]; n += 1 }
        let mean: Double = sum / Double(max(n, 1))
        return d.map { min(max($0 - mean, -limit), limit) }
    }
}

extension Calibration {
    /// Skriver en kalibrering som tekst «frekvens dB» (som en miniDSP-fil): hvert `every` punkt av gitteret
    /// pluss siste punkt. Leses igjen med `parse`.
    public static func format(_ cal: [Double], title: String = "CarEQ mikrofonkalibrering", every: Int = 4) -> String {
        let F = EQConst.freqs
        var idx = Array(stride(from: 0, to: F.count, by: every))
        if idx.last != F.count - 1 { idx.append(F.count - 1) }
        var lines = ["\"\(title)\"", "Frekvens\tdB"]
        for i in idx { lines.append(String(format: "%.2f\t%.2f", F[i], cal[i] + 0.0)) }
        return lines.joined(separator: "\n") + "\n"
    }
}
