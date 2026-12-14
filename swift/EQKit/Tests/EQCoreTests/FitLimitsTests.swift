import XCTest
@testable import EQCore

/// Område per bånd i Tesla-profilen, og samme svar som Python (fit_eq) for samme tilfelle.
final class FitLimitsTests: XCTestCase {
    private var tesla: EQProfile { EQProfile.cars.first { $0.key == "tesla-premium" }! }

    func testTeslaProfile() {
        let p = tesla
        XCTAssertEqual(p.bands.map(\.name), ["Sub", "Bass", "Lav mellomtone", "Mellomtone", "Høy mellomtone", "Diskant"])
        XCTAssertEqual(p.limits.map(\.min), [-5.5, -8, -8, -8, -8, -8])
        XCTAssertEqual(p.limits.map(\.max), [6, 8, 8, 8, 8, 8])
    }

    func testPerBandLimits() {
        let p = tesla
        let shapes = p.bands.map(p.shape)   // gjettede båndformer, som i Python med band_shape()
        let target = Target.db(bassBoost: 6, tiltPerOct: 1)
        func fit(_ extra: [Int: Double]) -> FitResult {
            var measured = target
            for (k, n) in extra { for i in measured.indices { measured[i] += n * shapes[k][i] } }
            return Fitter.fit(measured: measured, target: target, shapes: shapes,
                              vmin: p.vmin, vmax: p.vmax, step: p.step, limits: p.limits)
        }
        // 1) Krever −10 dB på SUB: skal stoppe på −5,5 (under er «Demp»)
        let a = fit([0: 20])
        XCTAssertEqual(a.values[0], -5.5)
        // 2) Krever −7 dB på SUB og mellomtone: mellomtonen skal kunne gå forbi −6.
        //    Samme svar som python/eqcore.py fit_eq gir for samme tilfelle (paritet).
        let b = fit([0: 14, 3: 14])
        XCTAssertEqual(b.values, [-5.0, -1.0, 0.0, -7.0, 0.0, 0.0])
        for r in [a, b] {
            for (v, l) in zip(r.values, p.limits) {
                XCTAssertGreaterThanOrEqual(v, l.min); XCTAssertLessThanOrEqual(v, l.max)
            }
        }
        // Uten limits gjelder vmin/vmax for alle bånd (gammel oppførsel)
        var measured = target
        for i in measured.indices { measured[i] += 14 * shapes[0][i] + 14 * shapes[3][i] }
        let old = Fitter.fit(measured: measured, target: target, shapes: shapes, vmin: -6, vmax: 6, step: 0.5)
        XCTAssertTrue(old.values.allSatisfy { $0 >= -6 && $0 <= 6 })
    }

    func testSetRangeOverridesBands() {
        var p = tesla
        p.setRange(vmin: -6, vmax: 6, step: 0.5)
        XCTAssertTrue(p.limits.allSatisfy { $0.min == -6 && $0.max == 6 })
    }
}
