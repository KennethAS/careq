#!/usr/bin/env python3
"""
Simulert stue med Powernode 2: tester tonekontroll-tilpasning og plasseringssammenligning.
Gjenbruker simulatoren fra test_sim.py med en annen rom-respons.
"""
import os
import sys
import tempfile

import numpy as np

sys.path.insert(0, os.path.dirname(__file__))
import eqcore as C
import roomeq as R
import test_sim as T

rng = np.random.default_rng(7)


def bump(f, f0, g, q):
    x = np.log2(f / f0) * q
    return g * np.exp(-x * x)


def room_base(f):
    db = -12 * np.maximum(0, np.log2(45 / f))           # høyttaler ruller av under 45 Hz
    db += -2.5 * np.maximum(0, np.log2(f / 2000))       # litt matt diskant (avstand/møbler)
    db += 3.5 * np.exp(-(np.log2(f / 90)) ** 2)         # rommet gir bred bassløft
    return db


def setup_a(f):   # høyttalere 0,25 m fra vegg, lytter på 38 %
    return room_base(f) + bump(f, 57, 4, 4) + bump(f, 290, -6, 6)


def setup_b(f):   # høyttalere 0,6 m fra vegg (SBIR ~143 Hz), lytter midt i rommet
    return room_base(f) + bump(f, 57, 8, 4) + bump(f, 143, -13, 6) + bump(f, 29, -6, 3)


# Ekte BluOS-kurver (ukjente for programmet; skiller seg fra gjetningene i profilen)
TRUE_BANDS = [("lowshelf", 130, 0.6), ("highshelf", 4500, 0.6)]


def run(room_fn, n=6, steps=None):
    T.car_db = room_fn
    T.TRUE_BANDS = TRUE_BANDS
    T.MIC_DEV = lambda f: 0 * f
    eq = (lambda f: T.true_eq_db(f, steps)) if steps else (lambda f: 0 * f)
    return [C.response_db(T.simulate_recording(eq, position_jitter=1.5, delay_s=rng.uniform(0.1, 0.5)))
            for _ in range(n)]


def main():
    prof = R.profiles()["powernode2"]
    tgt = C.target_db(prof.bass_default, prof.tilt_default)

    # 1) Plassering: A skal vinne over B
    pa, pb = run(setup_a), run(setup_b)
    sa = R.placement_score(pa, prof, tgt)
    sb = R.placement_score(pb, prof, tgt)
    print(f"[1] A: bass {sa['bass_rms']:.1f} dB, hakk {sa['worst_null']:.1f} dB @ {sa['worst_null_hz']:.0f} Hz")
    print(f"    B: bass {sb['bass_rms']:.1f} dB, hakk {sb['worst_null']:.1f} dB @ {sb['worst_null_hz']:.0f} Hz")
    assert sa["bass_rms"] < sb["bass_rms"]
    assert 125 < sb["worst_null_hz"] < 165, "skal finne SBIR-hakket rundt 143 Hz"

    # 2) Båndlæring for BluOS bass/diskant
    T.car_db = setup_a
    ref = C.response_db(T.simulate_recording(lambda f: 0 * f, delay_s=0.2))
    for k, band in enumerate(prof.bands):
        steps = [0, 0]; steps[k] = 12
        r = C.response_db(T.simulate_recording(lambda f, s=steps: T.true_eq_db(f, s), delay_s=0.3))
        band.shape_per_step = (C.smooth_db(r, 6) - C.smooth_db(ref, 6)) / 12
    shapes = [C.band_shape(prof, b) for b in prof.bands]
    measured = C.smooth_db(C.power_average(pa), 3)
    res = C.fit_eq(measured, tgt, shapes, prof.vmin, prof.vmax, prof.step, lo=prof.fit_lo,
                   limits=prof.limits())
    print(f"[2] Anbefalt bass/diskant: {res['values']}")

    # 3) Verifiser
    after = C.smooth_db(C.power_average(run(setup_a, steps=res["steps"])), 3)
    sel = (C.FREQS >= prof.fit_lo) & (C.FREQS <= C.FIT_HI)

    def rms(m, o=None):
        m = C.smooth_db(m, o) if o else m
        r = (m - tgt)[sel]
        return float(np.sqrt(np.mean((r - r.mean()) ** 2)))

    print(f"[3] Grov balanse (1 okt): {rms(measured, 1):.2f} -> {rms(after, 1):.2f} dB, "
          f"1/3 okt: {rms(measured):.2f} -> {rms(after):.2f} dB")
    assert rms(after, 1) < rms(measured, 1)

    # 4) CLI compare med WAV-filer
    from scipy.io import wavfile
    tmp = tempfile.mkdtemp()
    args = []
    for name, fn in (("Vegg 0,25 m", setup_a), ("Vegg 0,6 m", setup_b)):
        T.car_db = fn
        files = []
        for i in range(3):
            p = os.path.join(tmp, f"{name[-6:].strip()}_{i}.wav".replace(",", "").replace(" ", ""))
            wavfile.write(p, C.FS, (T.simulate_recording(lambda f: 0 * f, 1.5, 0.2) * 2 ** 31).astype(np.int32))
            files.append(p)
        args += ["--setup", name, *files]
    R.main(["compare", *args])
    print("Alle stuetester OK")


if __name__ == "__main__":
    main()
