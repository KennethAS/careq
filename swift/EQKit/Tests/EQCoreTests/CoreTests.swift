import XCTest
@testable import EQCore

/// Enhetstester for kjernen: FFT, dekonvolusjon, biquad, målkurve, glatting, kalibreringsfil og
/// kanttilfeller i tilpasningen. Samme tilfeller som python/test_fit.py der det gir mening.
final class CoreTests: XCTestCase {
    private var tesla: EQProfile { EQProfile.cars.first { $0.key == "tesla-premium" }! }
    private var egolf: EQProfile { EQProfile.cars.first { $0.key == "egolf" }! }
    private let F = EQConst.freqs

    private func at(_ f: Double) -> Int { F.indices.min { abs(F[$0] - f) < abs(F[$1] - f) }! }
    private func add(_ a: [Double], _ b: [Double], _ s: Double = 1) -> [Double] { zip(a, b).map { $0 + s * $1 } }

    // MARK: FFT

    func testFFTRoundTrip() {
        let n = 1024
        let orig = (0..<n).map { sin(Double($0) * 0.37) + 0.25 * cos(Double($0) * 1.9) }
        var re = orig, im = [Double](repeating: 0, count: n)
        FFT.transform(&re, &im)
        FFT.transform(&re, &im, inverse: true)
        for i in 0..<n {
            XCTAssertEqual(re[i], orig[i], accuracy: 1e-10)
            XCTAssertEqual(im[i], 0, accuracy: 1e-10)
        }
    }

    func testFFTSinePeak() {
        let n = 256, k = 19
        var re = (0..<n).map { cos(2 * Double.pi * Double(k * $0) / Double(n)) }
        var im = [Double](repeating: 0, count: n)
        FFT.transform(&re, &im)
        let mag = (0..<n / 2).map { hypot(re[$0], im[$0]) }
        XCTAssertEqual(mag.indices.max { mag[$0] < mag[$1] }, k)
        XCTAssertEqual(mag[k], Double(n) / 2, accuracy: 1e-9)
        XCTAssertEqual(FFT.nextPow2(1000), 1024)
        XCTAssertEqual(FFT.nextPow2(1024), 1024)
    }

    // MARK: Dekonvolusjon

    /// Opptak lik sweepen selv, med vilkårlig forsinkelse og forsterkning, skal gi flat respons.
    /// Under ca. 200 Hz faller den litt (inntil ca. 0,8 dB) fordi analysevinduet er 150 ms; det er
    /// forventet og likt i Python, og påvirker ikke tilpasningen siden det er likt i alle målinger.
    func testResponseIsFlatForPureSweep() {
        for (delay, gain) in [(0.437, 0.3), (0.0, 1.0), (1.2, 0.01)] {
            let rec = ParityTests.recording(delay: delay, gain: gain, echoMs: 0, echo: 0)
            let db = Analysis.responseDB(rec)
            let mid = F.indices.filter { F[$0] >= 1000 && F[$0] <= 2000 }
            let level = mid.map { db[$0] }.reduce(0, +) / Double(mid.count)
            XCTAssertEqual(level, 20 * log10(gain), accuracy: 0.05, "nivå skal følge forsterkningen")
            for i in F.indices where F[i] >= 30 && F[i] <= 18000 {
                let tol = F[i] >= 200 ? 0.05 : 1.0
                XCTAssertEqual(db[i], level, accuracy: tol, "forsinkelse \(delay) s, \(F[i]) Hz")
            }
        }
    }

    // MARK: Biquad og målkurve

    func testBiquad() {
        for kind in [Biquad.Kind.peak, .lowshelf, .highshelf] {
            XCTAssertTrue(Biquad.db(kind, f0: 1000, gain: 0, q: 0.7).allSatisfy { abs($0) < 1e-9 })
        }
        let pk = Biquad.db(.peak, f0: 1000, gain: 6, q: 1)
        XCTAssertEqual(pk[at(1000)], 6, accuracy: 0.05)
        XCTAssertEqual(pk[0], 0, accuracy: 0.05)
        let ls = Biquad.db(.lowshelf, f0: 200, gain: 6, q: 0.7)
        XCTAssertEqual(ls[0], 6, accuracy: 0.2)
        XCTAssertEqual(ls[F.count - 1], 0, accuracy: 0.05)
        let hs = Biquad.db(.highshelf, f0: 2000, gain: -4, q: 0.7)
        XCTAssertEqual(hs[0], 0, accuracy: 0.05)
        XCTAssertEqual(hs[at(16000)], -4, accuracy: 0.2)
    }

    func testTarget() {
        XCTAssertTrue(Target.db(bassBoost: 0, tiltPerOct: 0).allSatisfy { abs($0) < 1e-12 })
        let t = Target.db(bassBoost: 0, tiltPerOct: 2)
        XCTAssertEqual(t[at(1000)], 0, accuracy: 0.05)
        XCTAssertEqual(t[at(4000)], -4, accuracy: 0.05)
        XCTAssertEqual(Target.db(bassBoost: 6, tiltPerOct: 0)[0], 6, accuracy: 0.2)
    }

    // MARK: Glatting og snitt

    func testSmoothAndAverage() {
        let flat = [Double](repeating: -3, count: F.count)
        for fr in [1.0, 3, 6, 48] {
            XCTAssertTrue(zip(Analysis.smooth(flat, fraction: fr), flat).allSatisfy { abs($0 - $1) < 1e-9 })
        }
        let x = F.indices.map { sin(Double($0) / 7) }
        XCTAssertEqual(Analysis.smooth(x, fraction: 200), x)
        XCTAssertEqual(Analysis.smooth(x, fraction: 48), x)   // 1/48 oktav = gitteret: ingen glatting (som Python)
        XCTAssertTrue(zip(Analysis.powerAverage([x, x, x]), x).allSatisfy { abs($0 - $1) < 1e-9 })
        let pa = Analysis.powerAverage([x, x.map { $0 - 10 }])
        XCTAssertTrue(zip(pa, x).allSatisfy { abs($0 - ($1 + 10 * log10(0.55))) < 1e-9 })
        XCTAssertEqual(Analysis.powerAverage([]), [])
        XCTAssertEqual(Analysis.balanceDB(left: x.map { $0 + 2 }, right: x), 2, accuracy: 1e-9)
    }

    // MARK: Kalibreringsfil

    func testCalibration() throws {
        let c = try Calibration.parse("\"Overskrift\"\nFrekvens dB\n1000\t1.0\n100, -1.0\n10000 2.0 45.0\ntull\n")
        XCTAssertEqual(c[0], -1, accuracy: 1e-9)           // holdes flatt utenfor filen
        XCTAssertEqual(c[F.count - 1], 2, accuracy: 1e-9)
        XCTAssertEqual(c[at(1000)], 1, accuracy: 0.02)
        XCTAssertEqual(c[at(316.2)], 0, accuracy: 0.02)    // midt mellom 100 og 1000 (log)
        XCTAssertThrowsError(try Calibration.parse("bare tekst\n1000 0\n"))
        XCTAssertThrowsError(try Calibration.parse(""))
    }

    // MARK: Tilpasning

    private func fit(_ p: EQProfile, _ measured: [Double], _ target: [Double], shapes: [[Double]]? = nil) -> FitResult {
        Fitter.fit(measured: measured, target: target, shapes: shapes ?? p.bands.map(p.shape),
                   vmin: p.vmin, vmax: p.vmax, step: p.step, limits: p.limits)
    }

    func testFitFlatGivesZero() {
        for p in [tesla, egolf] {
            let t = Target.db(bassBoost: p.bassDefault, tiltPerOct: p.tiltDefault)
            let r = fit(p, t, t)
            XCTAssertEqual(r.steps, Array(repeating: 0, count: p.bands.count), p.key)
            XCTAssertEqual(r.rmsBefore, 0, accuracy: 1e-9)
            XCTAssertEqual(r.rmsAfter, 0, accuracy: 1e-9)
            XCTAssertTrue(r.values.allSatisfy { $0 == 0 && $0.sign == .plus }, "aldri «-0»")
        }
    }

    func testFitRecoversSingleBand() {
        for p in [tesla, egolf] {
            let t = Target.db(bassBoost: 6, tiltPerOct: 1)
            let S = p.bands.map(p.shape)
            for (k, l) in p.limits.enumerated() {
                for n in [Int((l.max / p.step).rounded()), Int((l.min / p.step).rounded()), 3, -2] {
                    let r = fit(p, add(t, S[k], -Double(n)), t)
                    var want = Array(repeating: 0, count: S.count); want[k] = n
                    XCTAssertEqual(r.steps, want, "\(p.key) bånd \(k), \(n) trinn")
                    XCTAssertLessThan(r.rmsAfter, 1e-6)
                }
            }
        }
    }

    func testFitIgnoresVolume() {
        let p = tesla, t = Target.db(bassBoost: 6, tiltPerOct: 1), S = p.bands.map(p.shape)
        var m = add(add(t, S[1], 4), S[4], -6)
        m = zip(m, F).map { $0 + 0.3 * sin(log2($1) * 3) }
        let a = fit(p, m, t), b = fit(p, m.map { $0 + 10 }, t)
        XCTAssertEqual(a.steps, b.steps)
        XCTAssertEqual(a.rmsAfter, b.rmsAfter, accuracy: 1e-9)
        XCTAssertEqual(a.levelOffset - 10, b.levelOffset, accuracy: 1e-9)
    }

    /// Et bånd uten virkning i tilpasningsområdet (f.eks. målt flatt) skal stå på 0, ikke krasje.
    func testFitFlatBandStaysZero() {
        let p = tesla, t = Target.db(bassBoost: 6, tiltPerOct: 1)
        var S = p.bands.map(p.shape)
        S[2] = Array(repeating: 0, count: F.count)
        let r = fit(p, add(add(t, S[0], 5), S[3], -4), t, shapes: S)
        XCTAssertEqual(r.steps[2], 0)
        XCTAssertEqual(r.steps[0], -5)
        XCTAssertEqual(r.steps[3], 4)
    }

    func testFitStaysInRange() {
        let p = tesla, t = Target.db(bassBoost: 6, tiltPerOct: 1), S = p.bands.map(p.shape)
        for sign in [1.0, -1.0] {
            var m = t
            for s in S { m = add(m, s, sign * 40) }
            let r = fit(p, m, t)
            for (v, l) in zip(r.values, p.limits) {
                XCTAssertGreaterThanOrEqual(v, l.min); XCTAssertLessThanOrEqual(v, l.max)
            }
        }
    }

    // MARK: før/etter

    func testCompareIgnoresLevel() {
        let t = Target.db(bassBoost: 6, tiltPerOct: 1)
        XCTAssertLessThan(Compare.rms(t.map { $0 + 7.5 }, target: t), 1e-12)
        let bump: [Double] = zip(EQConst.freqs, t).map { f, v in v + 3 * exp(-pow(log2(f / 1000), 2) / 0.1) }
        XCTAssertEqual(Compare.rms(bump.map { $0 + 4 }, target: t), Compare.rms(bump, target: t), accuracy: 1e-12)
    }

    func testCompareOctaves() {
        let t = Target.db(bassBoost: 6, tiltPerOct: 1)
        let r2 = 2.0.squareRoot()
        let m: [Double] = zip(EQConst.freqs, t).map { f, v in (f >= 1000 / r2 && f < 1000 * r2) ? v + 6 : v }
        let o = Compare.octaves(m, target: t)
        let i = Compare.octaveCenters.firstIndex(of: 1000)!
        XCTAssertGreaterThan(o[i]!, 4)
        for (k, v) in o.enumerated() where k != i { XCTAssertLessThan(v!, 0) }
        XCTAssertNil(Compare.octaves(m, target: t, lo: 200)[0])
    }

    // MARK: målkurver

    func testCustomTargetCurve() {
        let pts = Curve.parse("* REW\nFreq dB\n20 8\n100 6\n1000 0, kommentar\n10000 -4\n15000 -6\n")
        XCTAssertEqual(pts.count, 5)
        let t = Target.db(points: pts)
        let F = EQConst.freqs
        func at(_ f: Double) -> Int { F.indices.min { abs(F[$0] - f) < abs(F[$1] - f) }! }
        XCTAssertEqual(t[at(1000)], 0, accuracy: 0.05)
        XCTAssertEqual(t[at(100)], 6, accuracy: 0.05)
        XCTAssertEqual(t[0], 8, accuracy: 1e-9)
        XCTAssertEqual(t[F.count - 1], -6, accuracy: 1e-9)
        XCTAssertEqual(t[at(1000 * 10.0.squareRoot())], -2, accuracy: 0.05)
    }

    func testTargetPointsRoundTrip() {
        let t = Target.db(bassBoost: 6, tiltPerOct: 1)
        let pts = Target.points(from: t)
        XCTAssertEqual(pts.map(\.hz), Target.editorFrequencies)
        // Kurven bygd av punktene ligger nær originalen (innenfor 0,6 dB) i tilpasningsområdet
        let back = Target.db(points: pts)
        for i in EQConst.freqs.indices where EQConst.freqs[i] >= 40 && EQConst.freqs[i] <= 16000 {
            XCTAssertEqual(back[i], t[i], accuracy: 0.6, "\(EQConst.freqs[i]) Hz")
        }
    }

    func testTargetPresetFlat() {
        let v = TargetPreset.flat.values(for: EQProfile.cars[0])
        XCTAssertEqual(Target.db(bassBoost: v.bass, tiltPerOct: v.tilt).map(abs).max()!, 0, accuracy: 1e-12)
        XCTAssertEqual(TargetPreset.standard.values(for: EQProfile.cars[0]).bass, EQProfile.cars[0].bassDefault)
    }

    // MARK: egen mikrofonkalibrering

    func testMicCalibrationRecoversDifference() throws {
        let F = EQConst.freqs
        let room: [Double] = F.map { f in let lf = log2(f / 20); return 3 * sin(lf * 1.7) + 0.5 * lf }
        let phone: [Double] = F.map { f in -8 * exp(-log2(f / 20)) + 2 * exp(-pow(log2(f / 6000), 2) / 0.3) }
        let refs = [room.map { $0 + 1 }, room.map { $0 + 1.2 }]
        let tests = [zip(room, phone).map { $0 + $1 - 20 }, zip(room, phone).map { $0 + $1 - 20.3 }]
        let cal = try XCTUnwrap(MicCalibration.derive(reference: refs, test: tests))
        var sum = 0.0, n = 0
        for i in F.indices where F[i] >= 200 && F[i] <= 2000 { sum += phone[i]; n += 1 }
        let mean = sum / Double(n)
        for i in F.indices where F[i] >= 100 && F[i] <= 16000 {
            XCTAssertEqual(cal[i], phone[i] - mean, accuracy: 0.35, "\(F[i]) Hz")
        }
        XCTAssertNil(MicCalibration.derive(reference: [], test: tests))
    }

    func testMicCalibrationFileRoundTrip() throws {
        let cal: [Double] = EQConst.freqs.map { f in let lf = log2(f / 20); return min(max(-6 * exp(-lf) + 1.5 * sin(lf), -15), 15) }
        let back = try Calibration.parse(Calibration.format(cal))
        for i in cal.indices { XCTAssertEqual(back[i], cal[i], accuracy: 0.1) }
    }
}
