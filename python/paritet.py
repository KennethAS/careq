#!/usr/bin/env python3
"""
Fasit for paritet mellom Python (eqcore.py) og Swift (EQKit/EQCore).

Lager syntetiske inndata og regner ut svaret med Python-kjernen. Swift-testen ParityTests leser
den samme fila og sjekker at Swift gir samme svar. test_paritet.py sjekker at fila er oppdatert.

    python3 paritet.py --skriv     # skriv fasitfila på nytt etter en villet endring i algoritmen

Alt er syntetisk: ingen opptak, kalibreringsfiler eller annet fra ekte målinger.
"""
from __future__ import annotations

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(__file__))
import careq
import eqcore as C

FIL = os.path.join(os.path.dirname(__file__), "..", "swift", "EQKit", "Tests", "EQCoreTests", "Fixtures",
                   "paritet.json")

# Fast, syntetisk kalibreringsfil: overskrift, tab, komma, usortert og en linje med 0 Hz (skal hoppes over).
KALIBRERING = "\n".join([
    '"Syntetisk testfil"',
    "Frekvens\tdB",
    "1000\t0.0",
    "10\t-2.5",
    "0\t-9.0",
    "100, -1.0",
    "20000\t3.0",
    "5000\t1.5",
    "tekst som ikke er tall",
]) + "\n"


# Egen målkurve (REW-format) med kommentar, komma og usortert rekkefølge.
EGEN_MAALKURVE = "\n".join([
    "* Syntetisk målkurve",
    "20 8",
    "1000, 0",
    "100 6",
    "10000 -4.5",
    "15000 -6",
]) + "\n"


def syntetisk_kurve(seed: int) -> np.ndarray:
    """Glatt, deterministisk kurve i dB på FREQS (ingen tilfeldighet)."""
    lf = np.log2(C.FREQS / 20)
    return 3 * np.sin(lf * 1.7 + seed) + 1.5 * np.cos(lf * 4.3 + 2 * seed) - 0.4 * lf


def syntetisk_opptak(delay_s: float, gain: float, echo_ms: float, echo: float) -> np.ndarray:
    """Sweep med forsinkelse, fast forsterkning og ett ekko. Swift bygger det samme opptaket."""
    s = C.make_sweep()
    d = int(round(delay_s * C.FS))
    e = int(round(echo_ms / 1000 * C.FS))
    x = np.zeros(d + e + s.size + C.FS)
    x[d:d + s.size] += gain * s
    x[d + e:d + e + s.size] += gain * echo * s
    return x


def fit_tilfeller():
    """Tilpasningstilfeller med gjettede båndformer fra bilprofilene."""
    profs = careq.profiles()
    ut = []
    spesifikasjon = [
        # (profil, bass, tilt, lo, avvik i trinn per bånd, ripple-seed)
        ("tesla-premium", 6, 1, None, [0, 0, 0, 0, 0, 0], None),
        ("tesla-premium", 6, 1, None, [20, 0, 0, 0, 0, 0], None),
        ("tesla-premium", 6, 1, None, [14, 0, 0, 14, 0, 0], None),
        ("tesla-premium", 6, 1, None, [-4, 6, -3, 2, 5, -7], 1),
        ("tesla-premium", 3, 0.5, 60, [8, -8, 4, 0, -2, 3], 2),
        ("tesla-premium", 0, 0, None, [-30, 30, -30, 30, -30, 30], 3),
        ("egolf", 6, 1, None, [0, 0, 0], None),
        ("egolf", 6, 1, None, [5, -3, 2], 4),
        ("egolf", 4, 1.5, 50, [-12, 12, -12], 5),
    ]
    for key, bass, tilt, lo, avvik, seed in spesifikasjon:
        p = profs[key]
        shapes = [C.band_shape(p, b) for b in p.bands]
        tgt = C.target_db(bass, tilt)
        measured = tgt + np.array(avvik, dtype=float) @ np.array(shapes)
        if seed is not None:
            measured = measured + 0.3 * syntetisk_kurve(seed)
        lo_ = p.fit_lo if lo is None else lo
        r = C.fit_eq(measured, tgt, shapes, p.vmin, p.vmax, p.step, lo=lo_, limits=p.limits())
        ut.append({
            "profil": key, "bass": bass, "tilt": tilt, "lo": lo_,
            "maalt": measured, "trinn": r["steps"], "verdier": r["values"],
            "rms_for": r["rms_before_db"], "rms_etter": r["rms_after_db"], "nivaa": r["level_offset_db"],
        })
    return ut


def for_etter_tilfeller():
    """Før/etter mot målkurven (rms_to_target og octave_deviation), også med oktaver utenfor området."""
    ut = []
    for bass, tilt, lo, seed in [(6, 1, C.FIT_LO, 6), (3, 0.8, 45.0, 7), (0, 0, 200.0, 8)]:
        tgt = C.target_db(bass, tilt)
        for_ = tgt + syntetisk_kurve(seed) + 4.0
        etter = tgt + 0.3 * syntetisk_kurve(seed + 1) - 2.0
        ut.append({"bass": bass, "tilt": tilt, "lo": lo, "foer": for_, "etter": etter,
                   "rms_foer": C.rms_to_target(for_, tgt, lo), "rms_etter": C.rms_to_target(etter, tgt, lo),
                   "oktaver_foer": C.octave_deviation(for_, tgt, lo),
                   "oktaver_etter": C.octave_deviation(etter, tgt, lo)})
    return ut


def mikkal_tilfelle():
    """Egen mikrofonkalibrering: to referanser (kalibrert) og to testmålinger, pluss tekstfila."""
    lf = np.log2(C.FREQS / 20)
    ref = [syntetisk_kurve(10), syntetisk_kurve(10) + 0.5 * np.sin(lf * 9)]
    tlf = -12 * np.exp(-lf) + 3 * np.exp(-((np.log2(C.FREQS / 7000)) ** 2) / 0.3) - 80 * np.maximum(0, lf - 9.6)
    test = [ref[0] + tlf - 18, ref[1] + tlf - 18.5]
    db = C.derive_mic_calibration(ref, test)
    return {"referanse": ref, "test": test, "db": db, "tekst": C.format_calibration(db)}


def bygg() -> dict:
    sweep = C.make_sweep()
    idx = [0, 1, 1000, 2399, 2400, 100000, 200000, sweep.size - 481, sweep.size - 1]
    biquads = []
    for kind, f0, gain, q in [("peak", 1000, 6, 1.0), ("peak", 63, -9, 4.0), ("lowshelf", 120, 6, 0.6),
                              ("lowshelf", 50, 0.5, 0.7), ("highshelf", 10000, -4, 0.7),
                              ("highshelf", 3000, 8, 1.2), ("peak", 18000, 3, 2.0)]:
        biquads.append({"type": kind, "f0": f0, "gain": gain, "q": q, "db": C._biquad_db(kind, f0, gain, q)})
    targets = [{"bass": b, "tilt": t, "db": C.target_db(b, t)} for b, t in [(6, 1), (0, 0), (3, 0.5), (-2, 2)]]
    a, b = syntetisk_kurve(0), syntetisk_kurve(1)
    smooth = [{"brok": fr, "inn": a, "ut": C.smooth_db(a, fr)} for fr in (1, 3, 6, 24, 48)]
    opptak = []
    for delay, gain, echo_ms, echo in [(0.437, 0.3, 2.0, 0.5), (0.05, 0.02, 7.5, -0.3)]:
        opptak.append({"forsinkelse_s": delay, "forsterkning": gain, "ekko_ms": echo_ms, "ekko": echo,
                       "db": C.response_db(syntetisk_opptak(delay, gain, echo_ms, echo))})
    import tempfile
    with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as fh:
        fh.write(KALIBRERING)
    import warnings
    with warnings.catch_warnings():
        warnings.simplefilter("ignore", RuntimeWarning)   # linjen med 0 Hz
        cal = C.load_calibration(fh.name)
    os.unlink(fh.name)
    return {
        "beskrivelse": "Generert av python/paritet.py. Ikke rediger for hånd.",
        "freqs": {"antall": C.FREQS.size, "forste": C.FREQS[0], "siste": C.FREQS[-1], "midt": C.FREQS[240]},
        "sweep": {"antall": sweep.size, "indekser": idx, "verdier": sweep[idx],
                  "rms": math.sqrt(float(np.mean(sweep ** 2)))},
        "biquad": biquads,
        "maalkurve": targets,
        "glatting": smooth,
        "effektsnitt": {"inn": [a, b], "ut": C.power_average([a, b])},
        "balanse": {"venstre": a, "hoyre": b, "db": C.balance_db(a, b)},
        "kalibrering": {"tekst": KALIBRERING, "db": cal},
        "respons": opptak,
        "tilpasning": fit_tilfeller(),
        "for_etter": for_etter_tilfeller(),
        "mikrofonkalibrering": mikkal_tilfelle(),
        "egen_maalkurve": {"tekst": EGEN_MAALKURVE, "db": C.curve_on_grid(C.parse_curve(EGEN_MAALKURVE))},
        "ferdige_maalkurver": {k: list(v) for k, v in C.TARGET_PRESETS.items() if v is not None},
    }


# ---------------------------------------------------------------- JSON
# Tall skrives med fast antall desimaler. Da blir det aldri lange sifferrekker som
# sjekk_sensitivt.py kan forveksle med VIN eller telefonnummer.

def _tall(x) -> str:
    if x is None:
        return "null"
    if isinstance(x, (bool, np.bool_)):
        return "true" if x else "false"
    if isinstance(x, (int, np.integer)):
        return str(int(x))
    v = float(x)
    if not math.isfinite(v):
        raise ValueError("ikke-endelig tall i fasiten")
    s = f"{v:.10f}"
    return "0.0000000000" if s == "-0.0000000000" else s


def _json(o, innrykk: int = 0) -> str:
    sp = "  " * innrykk
    if isinstance(o, dict):
        deler = [f'{sp}  "{k}": {_json(v, innrykk + 1).lstrip()}' for k, v in o.items()]
        return sp + "{\n" + ",\n".join(deler) + "\n" + sp + "}"
    if isinstance(o, np.ndarray):
        o = o.tolist()
    if isinstance(o, (list, tuple)):
        if all(not isinstance(v, (dict, list, tuple, np.ndarray)) for v in o):
            return sp + "[" + ", ".join(_tall(v) for v in o) + "]"
        return sp + "[\n" + ",\n".join(_json(v, innrykk + 1) for v in o) + "\n" + sp + "]"
    if isinstance(o, str):
        import json
        return sp + json.dumps(o, ensure_ascii=False)
    return sp + _tall(o)


def tekst() -> str:
    return _json(bygg()) + "\n"


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if argv == ["--skriv"]:
        os.makedirs(os.path.dirname(FIL), exist_ok=True)
        with open(FIL, "w", encoding="utf-8") as fh:
            fh.write(tekst())
        print(f"Skrev {os.path.relpath(FIL)}")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
