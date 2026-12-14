#!/usr/bin/env python3
"""
Simulert bil: tester hele kjeden uten bil.
- Lager en syntetisk bilrespons (kabinforsterkning, rom-modi, hakk, diskantfall)
- Lager "ekte" EQ-bånd som IKKE er like gjetningene i profilen
- Simulerer opptak: forsinkelse (Bluetooth), støy, mikrofonavvik
- Kjører båndidentifisering + tilpasning og sjekker resultatet
"""
import math
import os
import sys
import tempfile

import numpy as np

sys.path.insert(0, os.path.dirname(__file__))
import careq
import eqcore as C

rng = np.random.default_rng(1)


BROAD = True  # grov skjevhet i tonebalansen (det en 5-bånds EQ kan rette)


def car_db(f):
    db = 0 * f
    db += (3 if BROAD else 9) / (1 + (f / 60) ** 2) ** 0.5   # kabinforsterkning
    if BROAD:
        x = np.log2(f / 3000) * 0.9
        db += 4.5 * np.exp(-x * x)                  # bred, skarp presensområde
        db -= 2.5 * np.exp(-(np.log2(f / 350) * 1.0) ** 2)  # tynn lav mellomtone
    for f0, g, q in [(110, 7, 4), (180, -9, 5), (420, 4, 3), (2500, -5, 2), (6500, 4, 3)]:
        x = np.log2(f / f0) * q
        db += g * np.exp(-x * x)
    db -= 3 * np.maximum(0, np.log2(f / 4000))      # diskantfall
    db -= 12 * np.maximum(0, np.log2(35 / f))       # liten høyttaler i bunnen
    return db


TRUE_BANDS = [("lowshelf", 110, 0.6), ("peak", 320, 1.2), ("peak", 1300, 1.1),
              ("peak", 4200, 1.3), ("highshelf", 8000, 0.6)]
STEP = 0.5


def true_eq_db(f, steps):
    tot = 0 * f
    for (kind, f0, q), s in zip(TRUE_BANDS, steps):
        if s:
            tot += biquad_on(f, kind, f0, s * STEP, q)
    return tot


def biquad_on(f, kind, f0, gain, q):
    saved = C.FREQS
    C.FREQS = f
    try:
        return C._biquad_db(kind, f0, gain, q)
    finally:
        C.FREQS = saved


MIC_DEV = lambda f: 2.0 * np.maximum(0, np.log2(f / 8000)) - 1.0 * np.maximum(0, np.log2(40 / f))


def simulate_recording(extra_db_fn, position_jitter=0.0, delay_s=0.25):
    """Opptak av sweep gjennom bil + EQ + mikrofon, som tidsignal."""
    play = C.playback_signal("both")[:, 0]
    n = 1 << int(math.ceil(math.log2(play.size + C.FS)))
    f = np.fft.rfftfreq(n, 1 / C.FS)
    fsafe = np.maximum(f, 1.0)
    db = car_db(fsafe) + extra_db_fn(fsafe) + MIC_DEV(fsafe)
    if position_jitter:
        # posisjonsavhengige rom-ripler (tilfeldige, glatte)
        ph = rng.uniform(0, 2 * np.pi, 3)
        db += position_jitter * np.sin(np.log2(fsafe) * 6 + ph[0]) * (fsafe > 150)
    mag = 10 ** (db / 20)
    # minimumfase via kepstrum, så tidsforløpet ligner ekte
    logm = np.log(np.maximum(mag, 1e-6))
    full = np.concatenate([logm, logm[-2:0:-1]])
    cep = np.fft.ifft(full).real
    w = np.zeros_like(cep); w[0] = 1; w[1:n // 2] = 2; w[n // 2] = 1
    H = np.exp(np.fft.fft(cep * w))[: n // 2 + 1]
    # liten etterklang
    ir = np.fft.irfft(H, n)
    y = np.fft.irfft(np.fft.rfft(play, n) * np.fft.rfft(ir, n), n)
    d = int(delay_s * C.FS)
    y = np.concatenate([np.zeros(d), y[: play.size + C.FS - d]])
    y = 0.05 * y  # fast forsterkning: volumet endres ikke mellom opptak
    y += rng.normal(0, 10 ** (-70 / 20), y.size)      # -70 dBFS støy
    return y


def main():
    tmp = tempfile.mkdtemp()
    prof = careq.profiles()["tesla-premium"]
    flat = lambda f: 0 * f

    # 1) Dekonvolusjon: gjenfinnes bilresponsen med ukjent forsinkelse?
    rec = simulate_recording(flat, delay_s=0.437)
    meas = C.smooth_db(C.response_db(rec), 6)
    truth = C.smooth_db(car_db(C.FREQS) + MIC_DEV(C.FREQS), 6)
    sel = (C.FREQS > 30) & (C.FREQS < 18000)
    err = (meas - truth)[sel]
    err -= err.mean()
    print(f"[1] Dekonvolusjon, avvik mot fasit (1/6 okt, 30 Hz–18 kHz): maks {np.max(np.abs(err)):.2f} dB, RMS {np.sqrt(np.mean(err**2)):.2f} dB")
    assert np.sqrt(np.mean(err ** 2)) < 0.5

    # 2) Kalibreringsfil fjerner mikrofonavviket
    calpath = os.path.join(tmp, "cal.txt")
    with open(calpath, "w") as fh:
        fh.write('"Sens Factor =-1.2dB, SERNO: 7000000"\n')
        for fr in np.geomspace(10, 24000, 300):
            fh.write(f"{fr:.3f}\t{MIC_DEV(np.array([fr]))[0]:.3f}\n")
    cal = C.load_calibration(calpath)
    err2 = (meas - cal - C.smooth_db(car_db(C.FREQS), 6))[sel]
    err2 -= err2.mean()
    print(f"[2] Med kalibrering: RMS {np.sqrt(np.mean(err2**2)):.2f} dB")
    assert np.sqrt(np.mean(err2 ** 2)) < 0.5

    # 3) Båndidentifisering: mål hvert bånd på +6 (12 trinn)
    ref = C.response_db(simulate_recording(flat, delay_s=0.31)) - cal
    shape_err = []
    for k, band in enumerate(prof.bands):
        steps = [0] * 5; steps[k] = 12
        r = C.response_db(simulate_recording(lambda f, s=steps: true_eq_db(f, s), delay_s=0.2 + 0.05 * k)) - cal
        band.shape_per_step = (C.smooth_db(r, 6) - C.smooth_db(ref, 6)) / 12
        true_shape = biquad_on(C.FREQS, *TRUE_BANDS[k][:2], STEP, TRUE_BANDS[k][2])
        e = (band.shape_per_step - true_shape)[sel] * 12
        shape_err.append(np.sqrt(np.mean(e ** 2)))
    print(f"[3] Båndform ved +6 dB, RMS-avvik per bånd: " + ", ".join(f"{e:.2f}" for e in shape_err) + " dB")
    assert max(shape_err) < 0.6

    # 4) Tilpasning fra 6 posisjoner
    positions = [C.response_db(simulate_recording(flat, position_jitter=2.5, delay_s=rng.uniform(0.1, 0.6))) - cal
                 for _ in range(6)]
    measured = C.smooth_db(C.power_average(positions), 3)
    tgt = C.target_db(6, 1)
    shapes = [C.band_shape(prof, b) for b in prof.bands]
    res = C.fit_eq(measured, tgt, shapes, prof.vmin, prof.vmax, prof.step)
    print(f"[4] Anbefalt: {res['values']}  RMS {res['rms_before_db']:.2f} -> {res['rms_after_db']:.2f} dB (målt modell)")

    # 5) Verifiser i "bilen": ny måling med de anbefalte innstillingene
    after_pos = [C.response_db(simulate_recording(lambda f: true_eq_db(f, res["steps"]), position_jitter=2.5,
                                                   delay_s=rng.uniform(0.1, 0.6))) - cal for _ in range(6)]
    after = C.smooth_db(C.power_average(after_pos), 3)
    fsel = (C.FREQS >= C.FIT_LO) & (C.FREQS <= C.FIT_HI)

    def rms_to_target(m, octave=None):
        if octave:
            m = C.smooth_db(m, octave)
        r = (m - tgt)[fsel]
        return float(np.sqrt(np.mean((r - r.mean()) ** 2)))

    rb, ra = rms_to_target(measured), rms_to_target(after)
    rb1, ra1 = rms_to_target(measured, 1), rms_to_target(after, 1)
    print(f"[5] Verifisert i simulert bil: RMS 1/3 okt {rb:.2f} -> {ra:.2f} dB, "
          f"grov tonebalanse (1 okt) {rb1:.2f} -> {ra1:.2f} dB")
    assert ra1 < rb1 * 0.6

    # 6) Uten båndmåling (bare gjetninger): hvor mye dårligere?
    prof2 = careq.profiles()["tesla-premium"]
    shapes2 = [C.band_shape(prof2, b) for b in prof2.bands]
    res2 = C.fit_eq(measured, tgt, shapes2, prof2.vmin, prof2.vmax, prof2.step)
    after2_pos = [C.response_db(simulate_recording(lambda f: true_eq_db(f, res2["steps"]), position_jitter=2.5,
                                                    delay_s=rng.uniform(0.1, 0.6))) - cal for _ in range(6)]
    ra2 = rms_to_target(C.smooth_db(C.power_average(after2_pos), 3))
    print(f"[6] Uten båndmåling: anbefalt {res2['values']}, verifisert RMS {rb:.2f} -> {ra2:.2f} dB")

    # 7) Sammenlign med scipy sin begrensede minste kvadraters metode (kontinuerlig)
    from scipy.optimize import lsq_linear
    S = np.array([s[fsel] for s in shapes]).T
    A = np.column_stack([S - S.mean(0)])
    bvec = (tgt - measured)[fsel]; bvec = bvec - bvec.mean()
    ls = lsq_linear(A, bvec, bounds=(prof.vmin / prof.step, prof.vmax / prof.step))
    print(f"[7] scipy kontinuerlig optimum (trinn): {np.round(ls.x, 1).tolist()}  vs vår diskrete: {res['steps']}")
    assert np.max(np.abs(ls.x - np.array(res["steps"]))) <= 1.5

    # 8) CLI ende-til-ende med WAV-filer
    from scipy.io import wavfile
    paths = []
    for i in range(3):
        p = os.path.join(tmp, f"pos{i}.wav")
        wavfile.write(p, C.FS, (simulate_recording(flat, 2.5, rng.uniform(0.1, 0.5)) * 2 ** 31).astype(np.int32))
        paths.append(p)
    careq.main(["fit", "--car", "egolf", "--positions", *paths, "--cal", calpath,
            "--plot", os.path.join(tmp, "plot.png"), "--json", os.path.join(tmp, "res.json")])

    # Lagre figur av simulert Tesla-resultat for dokumentasjonen
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    off_b = np.mean((tgt - measured)[fsel]); off_a = np.mean((tgt - after)[fsel])
    fig, ax = plt.subplots(figsize=(9, 4.5))
    ax.semilogx(C.FREQS, measured + off_b, color="#999", label=f"Før (flat EQ), RMS {rb:.1f} dB")
    ax.semilogx(C.FREQS, after + off_a, color="#1f6feb", label=f"Etter (5-bånds EQ), RMS {ra:.1f} dB")
    ax.semilogx(C.FREQS, tgt, "--", color="#d29922", label="Målkurve")
    ax.set_xlim(20, 20000); ax.set_ylim(-20, 15); ax.grid(True, which="both", alpha=.3)
    ax.set_xlabel("Hz"); ax.set_ylabel("dB"); ax.legend(); ax.set_title("Simulert bil: før/etter")
    fig.tight_layout()
    out = os.path.join(os.path.dirname(__file__), "..", "docs", "simulering.png")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    fig.savefig(out, dpi=130)
    print("Alle tester OK")


if __name__ == "__main__":
    main()
