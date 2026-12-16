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


BROAD = True  # grov skjevhet i tonebalansen (det en 6-bånds EQ kan rette)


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


TRUE_BANDS = [("lowshelf", 45, 0.8), ("lowshelf", 110, 0.6), ("peak", 320, 1.2), ("peak", 1300, 1.1),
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
# Telefonens egen mikrofon (oppdiktet): ruller kraftig av i bassen, topp rundt 7 kHz, fall over 12 kHz,
# og 15 dB mindre følsom enn UMIK-1.
PHONE_DEV = lambda f: (-6.0 * np.maximum(0, np.log2(150 / f)) + 4.0 * np.exp(-(np.log2(f / 7000) * 1.5) ** 2)
                       - 5.0 * np.maximum(0, np.log2(f / 12000)) - 15.0)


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

    # 0) Profilen: 6 bånd, SUB −5,5…+6, resten −8…+8
    assert len(prof.bands) == len(TRUE_BANDS) == 6
    assert prof.limits() == [(-5.5, 6)] + [(-8, 8)] * 5, prof.limits()

    # 3) Båndidentifisering: mål hvert bånd på sin maks (SUB +6, resten +8)
    ref = C.response_db(simulate_recording(flat, delay_s=0.31)) - cal
    shape_err = []
    for k, band in enumerate(prof.bands):
        n = int(round(prof.band_range(band)[1] / STEP))
        steps = [0] * len(prof.bands); steps[k] = n
        r = C.response_db(simulate_recording(lambda f, s=steps: true_eq_db(f, s), delay_s=0.2 + 0.05 * k)) - cal
        band.shape_per_step = (C.smooth_db(r, 6) - C.smooth_db(ref, 6)) / n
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
    res = C.fit_eq(measured, tgt, shapes, prof.vmin, prof.vmax, prof.step, limits=prof.limits())
    for v, (a, b) in zip(res["values"], prof.limits()):
        assert a <= v <= b, (v, a, b)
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
    assert abs(rb - C.rms_to_target(measured, tgt)) < 1e-9 and abs(ra - C.rms_to_target(after, tgt)) < 1e-9
    ba = C.before_after(measured, after, tgt)
    print("[5b] Før/etter per oktav: " + ", ".join(
        f"{fc:g}: {b:+.1f}→{a:+.1f}" for fc, b, a in zip(ba["octaves_hz"], ba["octave_before_db"], ba["octave_after_db"])))
    # Etter er samlet mye nærmere målkurven per oktav
    sb = sum(abs(v) for v in ba["octave_before_db"]); sa = sum(abs(v) for v in ba["octave_after_db"])
    assert sa < 0.6 * sb, (sb, sa)
    rb1, ra1 = rms_to_target(measured, 1), rms_to_target(after, 1)
    print(f"[5] Verifisert i simulert bil: RMS 1/3 okt {rb:.2f} -> {ra:.2f} dB, "
          f"grov tonebalanse (1 okt) {rb1:.2f} -> {ra1:.2f} dB")
    assert ra1 < rb1 * 0.6

    # 6) Uten båndmåling (bare gjetninger): hvor mye dårligere?
    prof2 = careq.profiles()["tesla-premium"]
    shapes2 = [C.band_shape(prof2, b) for b in prof2.bands]
    res2 = C.fit_eq(measured, tgt, shapes2, prof2.vmin, prof2.vmax, prof2.step, limits=prof2.limits())
    after2_pos = [C.response_db(simulate_recording(lambda f: true_eq_db(f, res2["steps"]), position_jitter=2.5,
                                                    delay_s=rng.uniform(0.1, 0.6))) - cal for _ in range(6)]
    ra2 = rms_to_target(C.smooth_db(C.power_average(after2_pos), 3))
    print(f"[6] Uten båndmåling: anbefalt {res2['values']}, verifisert RMS {rb:.2f} -> {ra2:.2f} dB")

    # 7) Sammenlign med scipy sin begrensede minste kvadraters metode (kontinuerlig)
    from scipy.optimize import lsq_linear
    S = np.array([s[fsel] for s in shapes]).T
    A = np.column_stack([S - S.mean(0)])
    bvec = (tgt - measured)[fsel]; bvec = bvec - bvec.mean()
    lim = np.array(prof.limits()) / prof.step
    ls = lsq_linear(A, bvec, bounds=(lim[:, 0], lim[:, 1]))
    print(f"[7] scipy kontinuerlig optimum (trinn): {np.round(ls.x, 1).tolist()}  vs vår diskrete: {res['steps']}")
    assert np.max(np.abs(ls.x - np.array(res["steps"]))) <= 1.5

    # 7b) Område per bånd: kurve som krever −7 dB på SUB og −7 dB på mellomtone.
    #     SUB skal stoppe på −5,5 (under er «Demp»), mellomtonen skal få gå forbi −6.
    want = np.zeros(len(shapes)); want[0] = -14; want[3] = -14
    m_lim = tgt - want @ np.array(shapes)
    r_lim = C.fit_eq(m_lim, tgt, shapes, prof.vmin, prof.vmax, prof.step, limits=prof.limits())
    print(f"[7b] Område per bånd: {r_lim['values']}")
    assert r_lim["values"][0] == -5.5, r_lim["values"]
    assert r_lim["values"][3] <= -6.5, r_lim["values"]
    for v, (a, b) in zip(r_lim["values"], prof.limits()):
        assert a <= v <= b, (v, a, b)
    # Samme tilfeller med gjettede båndformer: fasit for paritetstesten i Swift (FitLimitsTests)
    g_sh = [C.band_shape(prof2, b) for b in prof2.bands]
    lim2 = prof2.limits()
    ga = C.fit_eq(tgt + 20 * g_sh[0], tgt, g_sh, prof2.vmin, prof2.vmax, prof2.step, limits=lim2)
    gb = C.fit_eq(tgt + 14 * g_sh[0] + 14 * g_sh[3], tgt, g_sh, prof2.vmin, prof2.vmax, prof2.step, limits=lim2)
    assert ga["values"][0] == -5.5, ga["values"]
    assert gb["values"] == [-5.0, -1.0, 0.0, -7.0, 0.0, 0.0], gb["values"]
    # Felles område (gammel oppførsel) gjelder fortsatt når limits ikke gis
    r_old = C.fit_eq(m_lim, tgt, shapes, -6, 6, 0.5)
    assert min(r_old["values"]) >= -6 and max(r_old["values"]) <= 6

    # 8) CLI ende-til-ende med WAV-filer
    from scipy.io import wavfile
    paths = []
    for i in range(3):
        p = os.path.join(tmp, f"pos{i}.wav")
        wavfile.write(p, C.FS, (simulate_recording(flat, 2.5, rng.uniform(0.1, 0.5)) * 2 ** 31).astype(np.int32))
        paths.append(p)
    careq.main(["fit", "--car", "egolf", "--positions", *paths, "--cal", calpath,
            "--plot", os.path.join(tmp, "plot.png"), "--json", os.path.join(tmp, "res.json")])

    # 9) CLI for Tesla: referanse + 6 bånd (hvert på sin maks), sjekk at områdene holdes
    import json
    def wav(name, fn):
        p = os.path.join(tmp, name)
        wavfile.write(p, C.FS, (simulate_recording(fn, 0.0, rng.uniform(0.1, 0.5)) * 2 ** 31).astype(np.int32))
        return p
    ref_p = wav("t_ref.wav", flat)
    band_p = []
    for k, band in enumerate(prof.bands):
        n = int(round(prof.band_range(band)[1] / STEP))
        steps = [0] * len(prof.bands); steps[k] = n
        band_p.append(wav(f"t_band{k}.wav", lambda f, s=steps: true_eq_db(f, s)))
    out = os.path.join(tmp, "tesla.json")
    careq.main(["fit", "--car", "tesla-premium", "--positions", *paths, "--cal", calpath,
                "--reference", ref_p, "--band", *band_p, "--json", out])
    settings = json.load(open(out))["settings"]
    print(f"[9] CLI Tesla: {settings}")
    assert list(settings) == [b.name for b in prof.bands]
    for (name, v), (a, b) in zip(settings.items(), prof.limits()):
        assert a <= v <= b, (name, v, a, b)
    # Før/etter i CLI: opptak med de anbefalte innstillingene
    res_cli = json.load(open(out))
    steps_cli = [int(round(v / STEP)) for v in settings.values()]
    after_p = [wav(f"t_etter{i}.wav", lambda f: true_eq_db(f, steps_cli)) for i in range(3)]
    careq.main(["fit", "--car", "tesla-premium", "--positions", *paths, "--cal", calpath,
                "--reference", ref_p, "--band", *band_p, "--after", *after_p, "--json", out,
                "--plot", os.path.join(tmp, "for_etter.png")])
    ba_cli = json.load(open(out))["before_after"]
    print(f"[9b] CLI før/etter: {ba_cli['rms_before_db']:.2f} -> {ba_cli['rms_after_db']:.2f} dB "
          f"(forventet {res_cli['rms_after_db']:.2f})")
    assert ba_cli["rms_after_db"] < ba_cli["rms_before_db"]
    assert abs(ba_cli["rms_after_db"] - res_cli["rms_after_db"]) < 1.0
    # Målkurve: flat og egen fil
    careq.main(["fit", "--car", "tesla-premium", "--positions", *paths, "--cal", calpath,
                "--reference", ref_p, "--band", *band_p, "--target", "flat", "--json", out])
    j = json.load(open(out))
    assert max(abs(v) for v in j["target_db"]) < 1e-12 and j["target"].startswith("flat")
    tfil = os.path.join(tmp, "maalkurve.txt")
    with open(tfil, "w") as fh:
        fh.write("20 4\n200 4\n1000 0\n20000 -3\n")
    careq.main(["fit", "--car", "tesla-premium", "--positions", *paths, "--cal", calpath,
                "--reference", ref_p, "--band", *band_p, "--target", tfil, "--json", out])
    j = json.load(open(out))
    assert abs(j["target_db"][0] - 4) < 1e-9 and "egen" in j["target"]
    print(f"[9c] CLI egen målkurve: {j['settings']}")
    # --range overstyrer alle bånd
    careq.main(["fit", "--car", "tesla-premium", "--positions", *paths, "--cal", calpath,
                "--reference", ref_p, "--band", *band_p, "--range", "-6", "6", "0.5", "--json", out])
    assert all(-6 <= v <= 6 for v in json.load(open(out))["settings"].values())

    # 10) Egen kalibrering av telefonens mikrofon mot UMIK-1 (CLI mikkal), og måling bare med telefonen
    to_phone = lambda f: PHONE_DEV(f) - MIC_DEV(f)      # opptaket går gjennom telefonens mikrofon i stedet
    umik_p = [wav(f"k_umik{i}.wav", flat) for i in range(2)]
    phone_p = [wav(f"k_tlf{i}.wav", to_phone) for i in range(2)]
    phone_cal = os.path.join(tmp, "telefon_kal.txt")
    careq.main(["mikkal", "--ref", *umik_p, "--cal", calpath, "--test", *phone_p, "--out", phone_cal])
    pcal = C.load_calibration(phone_cal)
    ksel = (C.FREQS >= 60) & (C.FREQS <= 16000)
    want = C.smooth_db(PHONE_DEV(C.FREQS), 6)
    want = want - np.mean(want[(C.FREQS >= 200) & (C.FREQS <= 2000)])
    kerr = np.max(np.abs(pcal - want)[ksel])
    print(f"[10] Telefonkalibrering mot fasit (60 Hz–16 kHz): maks avvik {kerr:.2f} dB")
    assert kerr < 1.0, kerr
    # Samme posisjoner målt med telefonen: med kalibrering blir anbefalingen nær UMIK-1, uten blir den feil
    tel_pos = [C.response_db(simulate_recording(to_phone, position_jitter=2.5, delay_s=rng.uniform(0.1, 0.6)))
               for _ in range(6)]
    m_cal = C.smooth_db(C.power_average([d - pcal for d in tel_pos]), 3)
    m_raw = C.smooth_db(C.power_average(tel_pos), 3)
    r_cal = C.fit_eq(m_cal, tgt, shapes, prof.vmin, prof.vmax, prof.step, limits=prof.limits())
    r_raw = C.fit_eq(m_raw, tgt, shapes, prof.vmin, prof.vmax, prof.step, limits=prof.limits())
    d_cal = np.max(np.abs(np.array(r_cal["values"]) - res["values"]))
    d_raw = np.max(np.abs(np.array(r_raw["values"]) - res["values"]))
    print(f"[10b] Telefon med kalibrering: {r_cal['values']} (maks {d_cal:g} dB fra UMIK-1), "
          f"uten: {r_raw['values']} (maks {d_raw:g} dB)")
    assert d_cal <= 1.5 and d_raw > d_cal + 1.5, (d_cal, d_raw)

    # Lagre figur av simulert Tesla-resultat for dokumentasjonen
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    off_b = np.mean((tgt - measured)[fsel]); off_a = np.mean((tgt - after)[fsel])
    fig, ax = plt.subplots(figsize=(9, 4.5))
    ax.semilogx(C.FREQS, measured + off_b, color="#999", label=f"Før (flat EQ), RMS {rb:.1f} dB")
    ax.semilogx(C.FREQS, after + off_a, color="#1f6feb", label=f"Etter (6-bånds EQ), RMS {ra:.1f} dB")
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
