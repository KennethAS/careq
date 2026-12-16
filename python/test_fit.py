#!/usr/bin/env python3
"""
Små enhetstester for kjernen (eqcore.py): biquad, målkurve, glatting, kalibreringsfil og
kanttilfeller i tilpasningen (fit_eq). De samme tilfellene testes i Swift (EQCoreTests).
Kan kjøres som skript eller med pytest.
"""
import os
import sys
import tempfile
import warnings

import numpy as np

sys.path.insert(0, os.path.dirname(__file__))
import careq
import eqcore as C

TESLA = careq.profiles()["tesla-premium"]
EGOLF = careq.profiles()["egolf"]


def shapes(p):
    return [C.band_shape(p, b) for b in p.bands]


def fit(p, measured, tgt, **kw):
    return C.fit_eq(measured, tgt, shapes(p), p.vmin, p.vmax, p.step, limits=p.limits(), **kw)


def at(f):
    return int(np.argmin(np.abs(C.FREQS - f)))


# ---------------------------------------------------------------- biquad og målkurve

def test_biquad():
    for kind in ("peak", "lowshelf", "highshelf"):
        assert np.max(np.abs(C._biquad_db(kind, 1000, 0, 0.7))) < 1e-9, kind
    pk = C._biquad_db("peak", 1000, 6, 1.0)
    assert abs(pk[at(1000)] - 6) < 0.05 and abs(pk[0]) < 0.05 and abs(pk[at(16000)]) < 0.1
    ls = C._biquad_db("lowshelf", 200, 6, 0.7)
    assert abs(ls[0] - 6) < 0.2 and abs(ls[-1]) < 0.05
    hs = C._biquad_db("highshelf", 2000, -4, 0.7)
    assert abs(hs[0]) < 0.05 and abs(hs[at(16000)] + 4) < 0.2


def test_target():
    assert np.max(np.abs(C.target_db(0, 0))) < 1e-12
    t = C.target_db(0, 2)
    assert abs(t[at(1000)]) < 0.05 and abs(t[at(4000)] + 4) < 0.05 and abs(t[at(500)]) < 1e-12
    assert abs(C.target_db(6, 0)[0] - 6) < 0.2


# ---------------------------------------------------------------- glatting og snitt

def test_smooth_and_average():
    flat = np.full(C.FREQS.size, -3.0)
    for fr in (1, 3, 6, 48):
        assert np.max(np.abs(C.smooth_db(flat, fr) - flat)) < 1e-9
    x = np.sin(np.arange(C.FREQS.size) / 7.0)
    assert np.array_equal(C.smooth_db(x, 200), x)          # mindre enn ett gitterpunkt: uendret
    assert np.array_equal(C.smooth_db(x, 48), x)           # 1/48 oktav = gitteret: ingen glatting (som Swift)
    assert np.max(np.abs(C.power_average([x, x, x]) - x)) < 1e-9
    # to like kurver, 10 dB fra hverandre: effektsnitt = høyeste + 10*log10((1 + 0,1) / 2)
    pa = C.power_average([x, x - 10])
    assert np.max(np.abs(pa - (x + 10 * np.log10(0.55)))) < 1e-9
    assert abs(C.balance_db(x + 2, x) - 2) < 1e-9


# ---------------------------------------------------------------- kalibreringsfil

def test_calibration():
    txt = '"Overskrift"\nFrekvens dB\n1000\t1.0\n100, -1.0\n10000 2.0 45.0\ntull\n'
    with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as fh:
        fh.write(txt)
    try:
        c = C.load_calibration(fh.name)
    finally:
        os.unlink(fh.name)
    assert abs(c[0] + 1) < 1e-9 and abs(c[-1] - 2) < 1e-9          # holdes flatt utenfor filen
    assert abs(c[at(1000)] - 1) < 0.02
    assert abs(c[at(316.2)] - 0) < 0.02                               # midt mellom 100 og 1000 (log)
    with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as fh:
        fh.write("bare tekst\n1000 0\n")
    try:
        C.load_calibration(fh.name)
        raise AssertionError("skulle feilet med én gyldig linje")
    except ValueError:
        pass
    finally:
        os.unlink(fh.name)


# ---------------------------------------------------------------- tilpasning

def test_fit_flat_gives_zero():
    for p in (TESLA, EGOLF):
        tgt = C.target_db(p.bass_default, p.tilt_default)
        r = fit(p, tgt.copy(), tgt)
        assert r["steps"] == [0] * len(p.bands), (p.key, r["steps"])
        assert r["rms_before_db"] < 1e-9 and r["rms_after_db"] < 1e-9
        assert all(str(v) == "0.0" for v in r["values"])              # aldri «-0.0»


def test_fit_recovers_single_band():
    for p in (TESLA, EGOLF):
        tgt = C.target_db(6, 1)
        S = shapes(p)
        for k, (lo, hi) in enumerate(p.limits()):
            for n in (int(round(hi / p.step)), int(round(lo / p.step)), 3, -2):
                r = fit(p, tgt - n * S[k], tgt)
                want = [0] * len(S); want[k] = n
                assert r["steps"] == want, (p.key, k, n, r["steps"])
                assert r["rms_after_db"] < 1e-6


def test_fit_ignores_volume():
    tgt = C.target_db(6, 1)
    S = shapes(TESLA)
    m = tgt + 4 * S[1] - 6 * S[4] + 0.3 * np.sin(np.log2(C.FREQS) * 3)
    a = fit(TESLA, m, tgt)
    b = fit(TESLA, m + 10, tgt)
    assert a["steps"] == b["steps"]
    assert abs(a["rms_after_db"] - b["rms_after_db"]) < 1e-9
    assert abs((a["level_offset_db"] - 10) - b["level_offset_db"]) < 1e-9


def test_fit_flat_band_stays_zero():
    """Et bånd uten virkning i tilpasningsområdet (f.eks. målt flatt) skal stå på 0, ikke krasje."""
    tgt = C.target_db(6, 1)
    S = shapes(TESLA)
    S[2] = np.zeros_like(S[2])
    m = tgt + 5 * S[0] - 4 * S[3]
    r = C.fit_eq(m, tgt, S, TESLA.vmin, TESLA.vmax, TESLA.step, limits=TESLA.limits())
    assert r["steps"][2] == 0 and r["steps"][0] == -5 and r["steps"][3] == 4, r["steps"]


def test_fit_stays_in_range():
    tgt = C.target_db(6, 1)
    S = shapes(TESLA)
    for sign in (1, -1):
        m = tgt + sign * 40 * sum(S)
        r = fit(TESLA, m, tgt)
        for v, (lo, hi) in zip(r["values"], TESLA.limits()):
            assert lo <= v <= hi, (v, lo, hi)


def test_fit_limits_mismatch():
    tgt = C.target_db(6, 1)
    try:
        C.fit_eq(tgt, tgt, shapes(TESLA), -8, 8, 0.5, limits=[(-8, 8)] * 5)
        raise AssertionError("skulle feilet med feil antall limits")
    except ValueError:
        pass


def test_fit_deterministic():
    tgt = C.target_db(6, 1)
    m = tgt + 0.5 * np.cos(np.log2(C.FREQS) * 2.2)
    a, b = fit(TESLA, m, tgt), fit(TESLA, m.copy(), tgt)
    assert a["steps"] == b["steps"] and a["rms_after_db"] == b["rms_after_db"]


# ---------------------------------------------------------------- før/etter

def test_rms_to_target_ignores_level():
    tgt = C.target_db(6, 1)
    assert C.rms_to_target(tgt + 7.5, tgt) < 1e-12
    bump = tgt + 3 * np.exp(-((np.log2(C.FREQS / 1000)) ** 2) / 0.1)
    assert abs(C.rms_to_target(bump + 4, tgt) - C.rms_to_target(bump, tgt)) < 1e-12
    # Samme mål som tilpasningen bruker for «før»
    r = fit(TESLA, bump, tgt)
    assert abs(r["rms_before_db"] - C.rms_to_target(bump, tgt)) < 1e-9


def test_octave_deviation():
    tgt = C.target_db(6, 1)
    # +6 dB i oktaven rundt 1 kHz (resten flatt): oktav 1 kHz positiv, de andre negative (nivå fjernet)
    m = tgt + np.where((C.FREQS >= 1000 / np.sqrt(2)) & (C.FREQS < 1000 * np.sqrt(2)), 6.0, 0.0)
    o = C.octave_deviation(m, tgt)
    i = C.OCTAVE_CENTERS.index(1000.0)
    assert o[i] > 4 and all(v < 0 for k, v in enumerate(o) if k != i), o
    # Oktaver utenfor tilpasningsområdet er None
    assert C.octave_deviation(m, tgt, lo=200)[0] is None


def test_before_after():
    tgt = C.target_db(6, 1)
    before = tgt + 0.4 * np.sin(np.log2(C.FREQS) * 3)
    after = tgt + 0.1 * np.sin(np.log2(C.FREQS) * 3)
    ba = C.before_after(before, after, tgt)
    assert ba["rms_after_db"] < ba["rms_before_db"]
    assert len(ba["octave_before_db"]) == len(ba["octaves_hz"]) == len(ba["octave_after_db"])


# ---------------------------------------------------------------- målkurver

def test_target_presets():
    t, name = C.resolve_target(TESLA, "flat")
    assert np.max(np.abs(t)) < 1e-12 and name.startswith("flat")
    t, _ = C.resolve_target(TESLA, None)
    assert np.allclose(t, C.target_db(TESLA.bass_default, TESLA.tilt_default))
    t, _ = C.resolve_target(TESLA, "litt-bass")
    assert np.allclose(t, C.target_db(3, 0.5))
    # --bass/--tilt overstyrer den ferdige kurven
    t, _ = C.resolve_target(TESLA, "flat", bass=4)
    assert np.allclose(t, C.target_db(4, 0))


def test_custom_target_file():
    text = "* REW-målkurve\nFreq dB\n20 8\n100 6\n1000 0, kommentar\n10000 -4\n15000 -6\n"
    with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as fh:
        fh.write(text)
    try:
        t, name = C.resolve_target(TESLA, fh.name)
        assert "egen" in name
        assert abs(t[at(100)] - 6) < 0.05 and abs(t[at(1000)]) < 0.05 and abs(t[at(10000)] + 4) < 0.05
        assert abs(t[0] - 8) < 1e-6 and abs(t[-1] + 6) < 1e-6
        # Midt mellom 1 og 10 kHz i log-frekvens: halvveis mellom 0 og −4
        assert abs(t[at(1000 * 10 ** 0.5)] + 2) < 0.05
        try:
            C.resolve_target(TESLA, fh.name, bass=3)
            raise AssertionError("--bass med fil skal feile")
        except ValueError:
            pass
    finally:
        os.unlink(fh.name)
    # Én linje er for lite; utenfor endepunktene er kurven flat
    assert C.parse_curve("1000 3\n") == [(1000.0, 3.0)]
    flat_ends = C.curve_on_grid([(200, 2), (2000, -2)])
    assert flat_ends[0] == 2 and flat_ends[-1] == -2


def test_fit_follows_target():
    # Måling som er lik målkurven «litt-bass»: med den målkurven står alt på 0, med flat gir den bass ned
    tgt_lb, _ = C.resolve_target(TESLA, "litt-bass")
    r_lb = fit(TESLA, tgt_lb.copy(), tgt_lb)
    assert all(v == 0 for v in r_lb["values"]), r_lb["values"]
    r_flat = fit(TESLA, tgt_lb.copy(), C.target_db(0, 0))
    assert r_flat["values"][0] + r_flat["values"][1] < 0, r_flat["values"]


# ---------------------------------------------------------------- mikrofonkalibrering

def test_mic_calibration_recovers_difference():
    lf = np.log2(C.FREQS / 20)
    room = 3 * np.sin(lf * 1.7) + 0.5 * lf               # samme rom/plass for begge mikrofonene
    phone = -8 * np.exp(-lf) + 2.0 * np.exp(-((np.log2(C.FREQS / 6000)) ** 2) / 0.3)  # bass ruller av, topp ved 6 kHz
    refs = [room + 1.0, room + 1.2]                      # UMIK-1, kalibrering trukket fra
    tests = [room + phone - 20.0, room + phone - 20.3]   # telefonen er mye mindre følsom (nivå)
    cal = C.derive_mic_calibration(refs, tests)
    sel = (C.FREQS >= 100) & (C.FREQS <= 16000)
    want = phone - np.mean(phone[(C.FREQS >= 200) & (C.FREQS <= 2000)])
    assert np.max(np.abs(cal - want)[sel]) < 0.35, np.max(np.abs(cal - want)[sel])
    # Etter kalibrering er telefonmålingen lik UMIK-målingen (bortsett fra nivå)
    fixed = tests[0] - cal
    d = (fixed - refs[0])[sel]
    assert np.std(d) < 0.15
    # Begrenset til ±15 dB
    assert np.max(np.abs(C.derive_mic_calibration([room], [room - 40 * np.exp(-lf * 0.5)]))) <= 15 + 1e-12


def test_mic_calibration_file_roundtrip():
    lf = np.log2(C.FREQS / 20)
    cal = np.clip(-6 * np.exp(-lf) + 1.5 * np.sin(lf), -15, 15)
    text = C.format_calibration(cal)
    with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as fh:
        fh.write(text)
    try:
        back = C.load_calibration(fh.name)
    finally:
        os.unlink(fh.name)
    assert np.max(np.abs(back - cal)) < 0.1, np.max(np.abs(back - cal))
    try:
        C.derive_mic_calibration([], [cal])
        raise AssertionError("tom liste skal feile")
    except ValueError:
        pass


def main():
    tests = [(n, f) for n, f in sorted(globals().items()) if n.startswith("test_") and callable(f)]
    with warnings.catch_warnings():
        warnings.simplefilter("error", RuntimeWarning)
        for n, f in tests:
            f()
            print(f"OK   {n}")
    print(f"Alle {len(tests)} kjernetester OK")


if __name__ == "__main__":
    main()
