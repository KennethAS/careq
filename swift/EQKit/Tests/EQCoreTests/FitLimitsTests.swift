import XCTest
@testable import EQCore

/// Samme sjekker som [0] og [7b] i python/test_sim.py: område per bånd i Tesla-profilen.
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
        let shapes = p.bands.map(p.shape)
        let target = Target.db(bassBoost: 6, tiltPerOct: 1)
        // Kurve som krever −7 dB på SUB og −7 dB på mellomtone (14 trinn à 0,5)
        var measured = target
        for i in measured.indices { measured[i] += 14 * shapes[0][i] + 14 * shapes[3][i] }
        let res = Fitter.fit(measured: measured, target: target, shapes: shapes,
                             vmin: p.vmin, vmax: p.vmax, step: p.step, limits: p.limits)
        XCTAssertEqual(res.values[0], -5.5, "SUB skal stoppe på −5,5 (under er «Demp»)")
        XCTAssertLessThanOrEqual(res.values[3], -6.5, "mellomtonen skal kunne gå forbi −6")
        for (v, l) in zip(res.values, p.limits) {
            XCTAssertGreaterThanOrEqual(v, l.min); XCTAssertLessThanOrEqual(v, l.max)
        }
        // Uten limits gjelder vmin/vmax for alle bånd (gammel oppførsel)
        let old = Fitter.fit(measured: measured, target: target, shapes: shapes, vmin: -6, vmax: 6, step: 0.5)
        XCTAssertTrue(old.values.allSatisfy { $0 >= -6 && $0 <= 6 })
    }

    func testSetRangeOverridesBands() {
        var p = tesla
        p.setRange(vmin: -6, vmax: 6, step: 0.5)
        XCTAssertTrue(p.limits.allSatisfy { $0.min == -6 && $0.max == 6 })
    }
}
