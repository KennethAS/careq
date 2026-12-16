import XCTest
@testable import EQCore

/// Samme svar som Python-kjernen (python/eqcore.py) for hele kjeden.
/// Fasiten lages av python/paritet.py (`python3 paritet.py --skriv`) og ligger i Fixtures/paritet.json.
final class ParityTests: XCTestCase {
    struct Fixture: Decodable {
        struct Freqs: Decodable { var antall: Int; var forste: Double; var siste: Double; var midt: Double }
        struct SweepFx: Decodable { var antall: Int; var indekser: [Int]; var verdier: [Double]; var rms: Double }
        struct BiquadFx: Decodable { var type: String; var f0: Double; var gain: Double; var q: Double; var db: [Double] }
        struct TargetFx: Decodable { var bass: Double; var tilt: Double; var db: [Double] }
        struct SmoothFx: Decodable { var brok: Double; var inn: [Double]; var ut: [Double] }
        struct AvgFx: Decodable { var inn: [[Double]]; var ut: [Double] }
        struct BalanceFx: Decodable { var venstre: [Double]; var hoyre: [Double]; var db: Double }
        struct CalFx: Decodable { var tekst: String; var db: [Double] }
        struct ResponseFx: Decodable {
            var forsinkelse_s: Double; var forsterkning: Double; var ekko_ms: Double; var ekko: Double; var db: [Double]
        }
        struct FitFx: Decodable {
            var profil: String; var bass: Double; var tilt: Double; var lo: Double; var maalt: [Double]
            var trinn: [Int]; var verdier: [Double]; var rms_for: Double; var rms_etter: Double; var nivaa: Double
        }
        struct BeforeAfterFx: Decodable {
            var bass: Double; var tilt: Double; var lo: Double; var foer: [Double]; var etter: [Double]
            var rms_foer: Double; var rms_etter: Double; var oktaver_foer: [Double?]; var oktaver_etter: [Double?]
        }
        var freqs: Freqs
        var sweep: SweepFx
        var biquad: [BiquadFx]
        var maalkurve: [TargetFx]
        var glatting: [SmoothFx]
        var effektsnitt: AvgFx
        var balanse: BalanceFx
        var kalibrering: CalFx
        var respons: [ResponseFx]
        var tilpasning: [FitFx]
        var for_etter: [BeforeAfterFx]
        struct MicCalFx: Decodable { var referanse: [[Double]]; var test: [[Double]]; var db: [Double]; var tekst: String }
        var mikrofonkalibrering: MicCalFx
        var egen_maalkurve: CalFx
        var ferdige_maalkurver: [String: [Double]]
    }

    static let fx: Fixture = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/paritet.json")
        let data = try! Data(contentsOf: url)
        return try! JSONDecoder().decode(Fixture.self, from: data)
    }()

    /// Største avvik mellom to kurver; feiler med frekvensen der avviket er størst.
    func assertClose(_ a: [Double], _ b: [Double], tol: Double, _ what: String,
                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, "\(what): ulik lengde", file: file, line: line)
        var worst = 0.0, wi = 0
        for i in 0..<min(a.count, b.count) where abs(a[i] - b[i]) > worst { worst = abs(a[i] - b[i]); wi = i }
        let f = wi < EQConst.freqs.count ? EQConst.freqs[wi] : Double(wi)
        XCTAssertLessThanOrEqual(worst, tol, "\(what): avvik \(worst) ved indeks \(wi) (\(f))", file: file, line: line)
    }

    func testFreqs() {
        let f = Self.fx.freqs, F = EQConst.freqs
        XCTAssertEqual(F.count, f.antall)
        XCTAssertEqual(F[0], f.forste, accuracy: 1e-9)
        XCTAssertEqual(F[F.count - 1], f.siste, accuracy: 1e-7)
        XCTAssertEqual(F[240], f.midt, accuracy: 1e-8)
    }

    func testSweep() {
        let s = Sweep.make(), fx = Self.fx.sweep
        XCTAssertEqual(s.count, fx.antall)
        for (i, v) in zip(fx.indekser, fx.verdier) { XCTAssertEqual(s[i], v, accuracy: 1e-8, "sweep[\(i)]") }
        let rms = sqrt(s.reduce(0.0) { $0 + $1 * $1 } / Double(s.count))
        XCTAssertEqual(rms, fx.rms, accuracy: 1e-9)
    }

    func testBiquad() {
        for b in Self.fx.biquad {
            let kind = Biquad.Kind(rawValue: b.type)!
            assertClose(Biquad.db(kind, f0: b.f0, gain: b.gain, q: b.q), b.db, tol: 1e-7, "\(b.type) \(b.f0) Hz")
        }
    }

    func testTarget() {
        for t in Self.fx.maalkurve {
            assertClose(Target.db(bassBoost: t.bass, tiltPerOct: t.tilt), t.db, tol: 1e-7, "målkurve \(t.bass)/\(t.tilt)")
        }
    }

    func testSmoothAverageBalance() {
        for s in Self.fx.glatting {
            assertClose(Analysis.smooth(s.inn, fraction: s.brok), s.ut, tol: 1e-7, "glatting 1/\(s.brok)")
        }
        assertClose(Analysis.powerAverage(Self.fx.effektsnitt.inn), Self.fx.effektsnitt.ut, tol: 1e-7, "effektsnitt")
        let b = Self.fx.balanse
        XCTAssertEqual(Analysis.balanceDB(left: b.venstre, right: b.hoyre), b.db, accuracy: 1e-7)
    }

    func testCalibration() throws {
        let c = Self.fx.kalibrering
        assertClose(try Calibration.parse(c.tekst), c.db, tol: 1e-7, "kalibrering")
    }

    /// Samme syntetiske opptak som paritet.py: sweep med forsinkelse, forsterkning og ett ekko.
    static func recording(delay: Double, gain: Double, echoMs: Double, echo: Double) -> [Double] {
        let s = Sweep.make(), fs = EQConst.fs
        let d = Int((delay * fs).rounded()), e = Int((echoMs / 1000 * fs).rounded())
        var x = [Double](repeating: 0, count: d + e + s.count + Int(fs))
        for i in 0..<s.count { x[d + i] += gain * s[i]; x[d + e + i] += gain * echo * s[i] }
        return x
    }

    func testResponse() {
        for r in Self.fx.respons {
            let rec = Self.recording(delay: r.forsinkelse_s, gain: r.forsterkning, echoMs: r.ekko_ms, echo: r.ekko)
            assertClose(Analysis.responseDB(rec), r.db, tol: 1e-4, "respons, forsinkelse \(r.forsinkelse_s) s")
        }
    }

    func testFit() {
        for (n, c) in Self.fx.tilpasning.enumerated() {
            let p = EQProfile.cars.first { $0.key == c.profil }!
            let res = Fitter.fit(measured: c.maalt, target: Target.db(bassBoost: c.bass, tiltPerOct: c.tilt),
                                 shapes: p.bands.map(p.shape), vmin: p.vmin, vmax: p.vmax, step: p.step,
                                 lo: c.lo, limits: p.limits)
            XCTAssertEqual(res.steps, c.trinn, "tilfelle \(n) (\(c.profil))")
            XCTAssertEqual(res.values, c.verdier, "tilfelle \(n) (\(c.profil))")
            XCTAssertEqual(res.rmsBefore, c.rms_for, accuracy: 1e-6, "tilfelle \(n)")
            XCTAssertEqual(res.rmsAfter, c.rms_etter, accuracy: 1e-6, "tilfelle \(n)")
            XCTAssertEqual(res.levelOffset, c.nivaa, accuracy: 1e-6, "tilfelle \(n)")
        }
    }

    func testBeforeAfter() {
        for (n, c) in Self.fx.for_etter.enumerated() {
            let t = Target.db(bassBoost: c.bass, tiltPerOct: c.tilt)
            XCTAssertEqual(Compare.rms(c.foer, target: t, lo: c.lo), c.rms_foer, accuracy: 1e-7, "før \(n)")
            XCTAssertEqual(Compare.rms(c.etter, target: t, lo: c.lo), c.rms_etter, accuracy: 1e-7, "etter \(n)")
            for (got, want) in [(Compare.octaves(c.foer, target: t, lo: c.lo), c.oktaver_foer),
                                (Compare.octaves(c.etter, target: t, lo: c.lo), c.oktaver_etter)] {
                XCTAssertEqual(got.count, want.count, "tilfelle \(n)")
                for (g, w) in zip(got, want) {
                    XCTAssertEqual(g == nil, w == nil, "tilfelle \(n): oktav utenfor området")
                    if let g, let w { XCTAssertEqual(g, w, accuracy: 1e-7, "tilfelle \(n)") }
                }
            }
        }
    }

    func testCustomTarget() {
        let c = Self.fx.egen_maalkurve
        assertClose(Target.db(points: Curve.parse(c.tekst)), c.db, tol: 1e-7, "egen målkurve")
    }

    func testTargetPresets() {
        let p = EQProfile.cars[0]
        for preset in TargetPreset.allCases where preset != .standard {
            let want = Self.fx.ferdige_maalkurver[preset.rawValue]!
            let got = preset.values(for: p)
            XCTAssertEqual([got.bass, got.tilt], want, preset.rawValue)
        }
        XCTAssertEqual(Set(Self.fx.ferdige_maalkurver.keys).union(["standard"]),
                       Set(TargetPreset.allCases.map(\.rawValue)))
    }

    func testMicCalibration() throws {
        let c = Self.fx.mikrofonkalibrering
        let got = try XCTUnwrap(MicCalibration.derive(reference: c.referanse, test: c.test))
        assertClose(got, c.db, tol: 1e-7, "mikrofonkalibrering")
        XCTAssertTrue(got.contains { $0 == MicCalibration.limit || $0 == -MicCalibration.limit }, "grensen er med i fasiten")
        XCTAssertEqual(Calibration.format(got), c.tekst)
    }
}
