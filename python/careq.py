#!/usr/bin/env python3
"""
careq – tilpass bilens innebygde equalizer til en målt frekvensrespons.

Referanseimplementasjon (Linux/macOS/Windows). Samme algoritme som iPhone-appen.
Avhenger kun av numpy og scipy.

Kommandoer:
  careq.py sweep  OUT.wav [--channel both|left|right]   Lag målesignal
  careq.py fit    --car tesla-premium|egolf ...           Beregn EQ-innstillinger
  careq.py balance --left L.wav --right R.wav             Sjekk venstre/høyre-balanse
Kjør med -h for detaljer.
"""
from __future__ import annotations

import argparse
import json
import math
import sys
from dataclasses import dataclass, field

import numpy as np
from scipy.io import wavfile

FS = 48000
F1, F2 = 20.0, 20000.0
SWEEP_SECONDS = 6.0
PRE_SILENCE = 1.0
POST_SILENCE = 3.0

# Logaritmisk frekvensgitter: 48 punkter per oktav, 20 Hz – 20 kHz
PPO = 48
FREQS = F1 * 2.0 ** (np.arange(int(round(math.log2(F2 / F1) * PPO)) + 1) / PPO)

FIT_LO, FIT_HI = 40.0, 16000.0


# ---------------------------------------------------------------- målesignal

def make_sweep(fs: int = FS, seconds: float = SWEEP_SECONDS,
               f1: float = F1, f2: float = F2) -> np.ndarray:
    """Eksponentiell sinussweep med myke kanter, amplitude -6 dBFS."""
    n = int(round(seconds * fs))
    t = np.arange(n) / fs
    r = math.log(f2 / f1)
    x = np.sin(2 * math.pi * f1 * seconds / r * (np.exp(t * r / seconds) - 1.0))
    fade_in = int(0.05 * fs)
    fade_out = int(0.01 * fs)
    x[:fade_in] *= 0.5 - 0.5 * np.cos(np.linspace(0, math.pi, fade_in))
    x[-fade_out:] *= 0.5 + 0.5 * np.cos(np.linspace(0, math.pi, fade_out))
    return 0.5 * x


def playback_signal(channel: str = "both") -> np.ndarray:
    """Stillhet + sweep + stillhet, stereo (N, 2)."""
    s = make_sweep()
    pad1 = np.zeros(int(PRE_SILENCE * FS))
    pad2 = np.zeros(int(POST_SILENCE * FS))
    mono = np.concatenate([pad1, s, pad2])
    out = np.zeros((mono.size, 2))
    if channel in ("both", "left"):
        out[:, 0] = mono
    if channel in ("both", "right"):
        out[:, 1] = mono
    return out


# ---------------------------------------------------------------- lyd-I/O

def read_wav(path: str) -> tuple[int, np.ndarray]:
    fs, data = wavfile.read(path)
    if data.dtype.kind == "i":
        data = data.astype(np.float64) / float(np.iinfo(data.dtype).max)
    elif data.dtype.kind == "u":
        data = (data.astype(np.float64) - 128.0) / 128.0
    else:
        data = data.astype(np.float64)
    if data.ndim > 1:
        data = data[:, 0]  # UMIK-1 er mono; bruk første kanal
    return fs, data


def write_wav(path: str, data: np.ndarray, fs: int = FS) -> None:
    wavfile.write(path, fs, (np.clip(data, -1, 1) * 32767).astype(np.int16))


# ---------------------------------------------------------------- analyse

def impulse_response(recording: np.ndarray, fs: int = FS) -> np.ndarray:
    """Regularisert dekonvolusjon. Opptaket kan starte når som helst før sweepen."""
    if fs != FS:
        raise ValueError(f"Opptaket må være {FS} Hz (var {fs}).")
    sweep = make_sweep(fs)
    n = 1 << int(math.ceil(math.log2(recording.size + sweep.size)))
    X = np.fft.rfft(sweep, n)
    Y = np.fft.rfft(recording, n)
    f = np.fft.rfftfreq(n, 1 / fs)
    band = (f >= F1) & (f <= F2)
    mag2 = np.abs(X) ** 2
    # Eksponentiell sweep har rosa spektrum (-3 dB/okt), så |X|^2 er ~30 dB lavere
    # i diskanten enn i bassen. Regulariseringen må ligge godt under det.
    eps = 1e-7 * np.max(mag2)
    H = np.zeros_like(Y)
    H[band] = Y[band] * np.conj(X[band]) / (mag2[band] + eps)
    return np.fft.irfft(H, n)


def response_db(recording: np.ndarray, fs: int = FS,
                window_ms: float = 150.0) -> np.ndarray:
    """Magnitude i dB på FREQS (umoderert, 1/48 okt)."""
    ir = impulse_response(recording, fs)
    peak = int(np.argmax(np.abs(ir)))
    pre = int(0.005 * fs)
    post = int(window_ms / 1000 * fs)
    start = peak - pre
    idx = (np.arange(pre + post) + start) % ir.size
    seg = ir[idx].copy()
    # Halv-Hann-flanker: 5 ms inn, 30 ms ut
    w = np.ones(seg.size)
    w[:pre] = 0.5 - 0.5 * np.cos(np.linspace(0, math.pi, pre))
    tail = int(0.03 * fs)
    w[-tail:] = 0.5 + 0.5 * np.cos(np.linspace(0, math.pi, tail))
    seg *= w
    n = 1 << 16
    spec = np.fft.rfft(seg, n)
    f = np.fft.rfftfreq(n, 1 / fs)
    p = np.abs(spec) ** 2
    # Effektmidling innenfor hvert gitterpunkt for å unngå aliasing i diskanten
    edges = np.concatenate([[FREQS[0] * 2 ** (-0.5 / PPO)], FREQS * 2 ** (0.5 / PPO)])
    bins = np.searchsorted(f, edges)
    out = np.empty(FREQS.size)
    for i in range(FREQS.size):
        a, b = bins[i], max(bins[i + 1], bins[i] + 1)
        out[i] = p[a:b].mean()
    return 10 * np.log10(out + 1e-20)


def smooth_db(db: np.ndarray, fraction: float) -> np.ndarray:
    """Brøkdel-oktav-glatting (effektmidling). fraction=3 -> 1/3 oktav."""
    half = int(round(PPO / fraction / 2))
    if half < 1:
        return db.copy()
    p = 10 ** (db / 10)
    padded = np.concatenate([np.full(half, p[0]), p, np.full(half, p[-1])])
    k = np.ones(2 * half + 1) / (2 * half + 1)
    return 10 * np.log10(np.convolve(padded, k, mode="valid"))


def power_average(dbs: list[np.ndarray]) -> np.ndarray:
    return 10 * np.log10(np.mean([10 ** (d / 10) for d in dbs], axis=0))


def load_calibration(path: str) -> np.ndarray:
    """miniDSP-kalibreringsfil (frekvens dB [fase]). Returnerer korreksjon på FREQS."""
    fr, db = [], []
    with open(path, encoding="utf-8", errors="ignore") as fh:
        for line in fh:
            parts = line.replace(",", " ").split()
            if len(parts) < 2:
                continue
            try:
                a, b = float(parts[0]), float(parts[1])
            except ValueError:
                continue
            fr.append(a)
            db.append(b)
    if len(fr) < 2:
        raise ValueError("Fant ingen gyldige linjer i kalibreringsfilen.")
    fr, db = np.array(fr), np.array(db)
    order = np.argsort(fr)
    return np.interp(np.log(FREQS), np.log(fr[order]), db[order])


# ---------------------------------------------------------------- bilprofiler

def _biquad_db(kind: str, f0: float, gain: float, q: float) -> np.ndarray:
    """RBJ-biquad, magnitude i dB på FREQS."""
    a_ = 10 ** (gain / 40)
    w0 = 2 * math.pi * f0 / FS
    cw, sw = math.cos(w0), math.sin(w0)
    alpha = sw / (2 * q)
    if kind == "peak":
        b = [1 + alpha * a_, -2 * cw, 1 - alpha * a_]
        a = [1 + alpha / a_, -2 * cw, 1 - alpha / a_]
    elif kind == "lowshelf":
        sa = 2 * math.sqrt(a_) * alpha
        b = [a_ * ((a_ + 1) - (a_ - 1) * cw + sa), 2 * a_ * ((a_ - 1) - (a_ + 1) * cw),
             a_ * ((a_ + 1) - (a_ - 1) * cw - sa)]
        a = [(a_ + 1) + (a_ - 1) * cw + sa, -2 * ((a_ - 1) + (a_ + 1) * cw),
             (a_ + 1) + (a_ - 1) * cw - sa]
    elif kind == "highshelf":
        sa = 2 * math.sqrt(a_) * alpha
        b = [a_ * ((a_ + 1) + (a_ - 1) * cw + sa), -2 * a_ * ((a_ - 1) + (a_ + 1) * cw),
             a_ * ((a_ + 1) + (a_ - 1) * cw - sa)]
        a = [(a_ + 1) - (a_ - 1) * cw + sa, 2 * ((a_ - 1) - (a_ + 1) * cw),
             (a_ + 1) - (a_ - 1) * cw - sa]
    else:
        raise ValueError(kind)
    z = np.exp(-1j * 2 * math.pi * FREQS / FS)
    h = (b[0] + b[1] * z + b[2] * z * z) / (a[0] + a[1] * z + a[2] * z * z)
    return 20 * np.log10(np.abs(h))


@dataclass
class Band:
    name: str
    guess: tuple  # (type, f0, Q) – kun brukt hvis båndet ikke er målt
    shape_per_step: np.ndarray | None = None  # dB per glidebryter-trinn


@dataclass
class CarProfile:
    key: str
    title: str
    vmin: float
    vmax: float
    step: float
    bands: list[Band] = field(default_factory=list)
    bass_default: float = 6.0   # bassløft i målkurven
    tilt_default: float = 1.0   # fall per oktav over 1 kHz
    fit_lo: float = FIT_LO      # laveste frekvens som tas med i tilpasningen
    room: bool = False          # stue (har plasseringsverktøy) eller bil


def profiles() -> dict[str, CarProfile]:
    # NB: Glidebryterområdene er antatt og MÅ sjekkes i bilen (--range).
    # Båndformene er gjetninger; mål dem med --band for et godt resultat.
    return {
        "tesla-premium": CarProfile(
            "tesla-premium", "Tesla Model Y (premium lyd)", -6, 6, 0.5, [
                Band("Bass", ("lowshelf", 80, 0.7)),
                Band("Lav mellomtone", ("peak", 250, 0.9)),
                Band("Mellomtone", ("peak", 1000, 0.9)),
                Band("Høy mellomtone", ("peak", 3500, 0.9)),
                Band("Diskant", ("highshelf", 10000, 0.7)),
            ]),
        "egolf": CarProfile(
            "egolf", "VW e-Golf (Discover Pro)", -9, 9, 1, [
                Band("Bass", ("lowshelf", 100, 0.7)),
                Band("Mellomtone", ("peak", 1000, 0.5)),
                Band("Diskant", ("highshelf", 8000, 0.7)),
            ]),
        # BluOS: bass/diskant -6..+6 dB i trinn på 0,5. Slå på "Tone Controls" (0/0)
        # FØR referansemålingen: bryteren endrer nivået og kan endre grunnkurven.
        # Uten subwoofer ruller høyttalerne av i bunnen; ikke prøv å løfte under ca. 45 Hz.
        "powernode2": CarProfile(
            "powernode2", "Stue: Bluesound Powernode 2", -6, 6, 0.5, [
                Band("Bass", ("lowshelf", 100, 0.7)),
                Band("Diskant", ("highshelf", 6000, 0.7)),
            ], bass_default=3.0, tilt_default=0.8, fit_lo=45.0, room=True),
    }


def band_shape(profile: CarProfile, band: Band) -> np.ndarray:
    if band.shape_per_step is not None:
        return band.shape_per_step
    kind, f0, q = band.guess
    return _biquad_db(kind, f0, profile.step, q)


# ---------------------------------------------------------------- målkurve

def target_db(bass_boost: float = 6.0, tilt_per_oct: float = 1.0) -> np.ndarray:
    """Bilkurve: bassløft (shelf rundt 120 Hz) og fall i diskanten over 1 kHz."""
    shelf = _biquad_db("lowshelf", 120, bass_boost, 0.6) if bass_boost else 0 * FREQS
    tilt = -tilt_per_oct * np.maximum(0, np.log2(FREQS / 1000))
    return shelf + tilt


# ---------------------------------------------------------------- tilpasning

def fit_eq(measured: np.ndarray, target: np.ndarray, shapes: list[np.ndarray],
           vmin: float, vmax: float, step: float,
           lo: float = FIT_LO, hi: float = FIT_HI) -> dict:
    """
    Finn glidebryterverdier g_k (i trinn) som minimerer
        sum_f w(f) * (M(f) + sum_k g_k*step_units*S_k(f) + c - T(f))^2
    der c er fritt nivå (volum). Begrenset koordinatsøk, deretter diskret finjustering.
    Identisk algoritme i Swift-appen.
    """
    sel = (FREQS >= lo) & (FREQS <= hi)
    m, t = measured[sel], target[sel]
    S = np.array([s[sel] for s in shapes])  # dB per trinn
    # Mindre vekt på de nederste og øverste oktavene
    w = np.ones(m.size)
    nk = len(shapes)
    smin, smax = int(round(vmin / step)), int(round(vmax / step))

    def cost(g):
        r = m + g @ S - t
        c = -np.sum(w * r) / np.sum(w)
        r = r + c
        return float(np.sum(w * r * r) / np.sum(w)), c

    # Kontinuerlig koordinatsøk med klemming
    g = np.zeros(nk)
    for _ in range(300):
        for k in range(nk):
            r = m + g @ S - t
            r = r - np.sum(w * r) / np.sum(w)       # fjern nivå
            sk = S[k] - np.sum(w * S[k]) / np.sum(w)
            denom = np.sum(w * sk * sk)
            if denom < 1e-12:
                continue
            delta = -np.sum(w * r * sk) / denom
            g[k] = min(max(g[k] + delta, smin), smax)
    # Diskret: avrund og forbedre trinnvis
    gi = np.clip(np.round(g), smin, smax)
    best, _ = cost(gi)
    improved = True
    while improved:
        improved = False
        for k in range(nk):
            for d in (-1, 1):
                cand = gi.copy()
                cand[k] = min(max(cand[k] + d, smin), smax)
                cst, _ = cost(cand)
                if cst < best - 1e-9:
                    best, gi, improved = cst, cand, True
    before, _ = cost(np.zeros(nk))
    after, level = cost(gi)
    corrected = measured + gi @ np.array(shapes)
    return {
        "steps": gi.astype(int).tolist(),
        "values": (gi * step).tolist(),
        "rms_before_db": math.sqrt(before),
        "rms_after_db": math.sqrt(after),
        "level_offset_db": level,
        "corrected": corrected,
    }


def balance_db(left: np.ndarray, right: np.ndarray) -> float:
    """Positivt = venstre høyttalere er sterkere ved mikrofonen."""
    sel = (FREQS >= 250) & (FREQS <= 4000)
    return float(np.mean(left[sel]) - np.mean(right[sel]))


# ---------------------------------------------------------------- plassering (stue)

SPEED_OF_SOUND = 343.0


def placement_score(positions: list[np.ndarray], profile: CarProfile,
                    target: np.ndarray, hi: float = 300.0) -> dict:
    """
    Vurderer ett plasseringsoppsett ut fra målinger (flat EQ) rundt lytteplassen.
    Det som teller er det EQ-en IKKE kan rette: ujevn bass og dype hakk.
      bass_rms   – avvik fra målkurven i bassen (lo–300 Hz, 1/6 okt) etter beste tonekontroll
      worst_null – dypeste hakk i bassen relativt til omgivelsene (dB, negativt)
      spread     – hvor mye bassen endrer seg mellom målepunktene (dB); lavt = stabilt
    Lavere bass_rms er bedre.
    """
    lo = profile.fit_lo
    avg6 = smooth_db(power_average(positions), 6)
    avg3 = smooth_db(power_average(positions), 3)
    shapes = [band_shape(profile, b) for b in profile.bands]
    res = fit_eq(avg3, target, shapes, profile.vmin, profile.vmax, profile.step, lo=lo)
    eq = res["steps"] @ np.array(shapes) if shapes else 0 * FREQS
    sel = (FREQS >= lo) & (FREQS <= hi)
    r = (avg6 + eq - target)[sel]
    r = r - (avg3 + eq - target)[(FREQS >= lo) & (FREQS <= FIT_HI)].mean()
    rel = (avg6 - smooth_db(avg6, 1))[sel]
    per = np.array([smooth_db(p, 6)[sel] for p in positions])
    spread = float(np.mean(per.std(axis=0))) if len(positions) > 1 else 0.0
    i_null = int(np.argmin(rel))
    i_peak = int(np.argmax(rel))
    return {
        "bass_rms": float(np.sqrt(np.mean(r * r))),
        "worst_null": float(rel[i_null]),
        "worst_null_hz": float(FREQS[sel][i_null]),
        "worst_peak": float(rel[i_peak]),
        "worst_peak_hz": float(FREQS[sel][i_peak]),
        "spread": spread,
        "settings": res["values"],
    }


def room_modes(length: float, width: float, height: float, fmax: float = 200.0,
               max_order: int = 4) -> list[tuple]:
    """Aksiale rom-modi (de sterkeste) under fmax: (frekvens, retning, orden)."""
    out = []
    for name, d in (("lengde", length), ("bredde", width), ("høyde", height)):
        n = 1
        while SPEED_OF_SOUND * n / (2 * d) <= fmax and n <= max_order:
            out.append((SPEED_OF_SOUND * n / (2 * d), name, n))
            n += 1
    return sorted(out)


def boundary_null(distance: float) -> float:
    """Første kansellering fra refleksjon i nærmeste vegg (SBIR): c / (4·avstand)."""
    return SPEED_OF_SOUND / (4 * distance)


# ---------------------------------------------------------------- CLI

def _measure(path: str, cal: np.ndarray | None) -> np.ndarray:
    fs, x = read_wav(path)
    db = response_db(x, fs)
    if cal is not None:
        db = db - cal
    return db


def cmd_sweep(a):
    write_wav(a.out, playback_signal(a.channel))
    print(f"Skrev {a.out} ({PRE_SILENCE + SWEEP_SECONDS + POST_SILENCE:.0f} s, {FS} Hz, stereo, kanal={a.channel})")


def cmd_fit(a):
    prof = profiles()[a.car]
    if a.range:
        prof.vmin, prof.vmax, prof.step = a.range
    cal = load_calibration(a.cal) if a.cal else None
    if cal is None:
        print("ADVARSEL: ingen kalibreringsfil (--cal). Diskanten kan bli feil.", file=sys.stderr)
    positions = [_measure(p, cal) for p in a.positions]
    measured = smooth_db(power_average(positions), a.smoothing)

    if a.band:
        if not a.reference:
            sys.exit("--band krever --reference (flat innstilling, samme mikrofonplassering).")
        ref = _measure(a.reference, cal)
        if len(a.band) != len(prof.bands):
            sys.exit(f"{prof.title} har {len(prof.bands)} bånd; gi like mange --band-opptak i rekkefølge.")
        for i, spec in enumerate(a.band):
            path, value = spec.split("@") if "@" in spec else (spec, None)
            band = prof.bands[i]
            v = float(value) if value is not None else prof.vmax
            diff = smooth_db(_measure(path, cal), 6) - smooth_db(ref, 6)
            band.shape_per_step = diff / (v / prof.step)
            print(f"  Målte båndform for {band.name} (satt til {v:+g})")
    else:
        print("MERK: båndformene er gjetninger. Mål dem med --reference og --band for best resultat.")

    shapes = [band_shape(prof, b) for b in prof.bands]
    bass = prof.bass_default if a.bass is None else a.bass
    tilt = prof.tilt_default if a.tilt is None else a.tilt
    lo = prof.fit_lo if a.fit_lo is None else a.fit_lo
    tgt = target_db(bass, tilt)
    res = fit_eq(measured, tgt, shapes, prof.vmin, prof.vmax, prof.step, lo=lo)

    print(f"\n{prof.title} – anbefalte innstillinger:")
    for b, v in zip(prof.bands, res["values"]):
        print(f"  {b.name:<16} {v:+g}")
    print(f"\nAvvik fra målkurven (RMS, {lo:.0f}–{FIT_HI/1000:.0f} kHz): "
          f"{res['rms_before_db']:.1f} dB -> {res['rms_after_db']:.1f} dB")

    if a.json:
        out = {
            "car": prof.key, "settings": dict(zip([b.name for b in prof.bands], res["values"])),
            "rms_before_db": res["rms_before_db"], "rms_after_db": res["rms_after_db"],
            "freqs": FREQS.tolist(), "measured_db": measured.tolist(),
            "corrected_db": res["corrected"].tolist(), "target_db": tgt.tolist(),
        }
        with open(a.json, "w") as fh:
            json.dump(out, fh)
        print(f"Skrev {a.json}")
    if a.plot:
        _plot(a.plot, measured, res, tgt, prof.title)


def cmd_balance(a):
    cal = load_calibration(a.cal) if a.cal else None
    d = balance_db(smooth_db(_measure(a.left, cal), 3), smooth_db(_measure(a.right, cal), 3))
    side = "venstre" if d > 0 else "høyre"
    print(f"{side.capitalize()} side er {abs(d):.1f} dB sterkere ved mikrofonen.")
    if abs(d) < 1:
        print("Balansen er god nok.")
    else:
        other = "høyre" if d > 0 else "venstre"
        print(f"Flytt balansen mot {other} og mål igjen til forskjellen er under 1 dB.")


def cmd_compare(a):
    prof = profiles()[a.profile]
    cal = load_calibration(a.cal) if a.cal else None
    tgt = target_db(prof.bass_default, prof.tilt_default)
    rows = []
    for setup in a.setup:
        name, files = setup[0], setup[1:]
        if not files:
            sys.exit(f"Oppsett «{name}» mangler opptak.")
        sc = placement_score([_measure(p, cal) for p in files], prof, tgt)
        rows.append((name, sc, len(files)))
    rows.sort(key=lambda r: r[1]["bass_rms"])
    print(f"{'Oppsett':<24}{'Bass-avvik':>11}{'Dypeste hakk':>20}{'Største topp':>20}{'Variasjon':>11}")
    for name, sc, n in rows:
        print(f"{name:<24}{sc['bass_rms']:>9.1f} dB"
              f"{sc['worst_null']:>9.1f} dB @{sc['worst_null_hz']:>4.0f} Hz"
              f"{sc['worst_peak']:>+9.1f} dB @{sc['worst_peak_hz']:>4.0f} Hz"
              f"{sc['spread']:>8.1f} dB")
    best = rows[0]
    print(f"\nBest: «{best[0]}». Tonekontroller for dette oppsettet: " +
          ", ".join(f"{b.name} {v:+g}" for b, v in zip(prof.bands, best[1]["settings"])))
    if len(rows) > 1 and rows[1][1]["bass_rms"] - best[1]["bass_rms"] < 0.5:
        print("Forskjellen til nest beste er liten (< 0,5 dB) – velg det som er mest praktisk.")


def cmd_room(a):
    L, W, H = a.dims
    print(f"Rom {L} × {W} × {H} m – de viktigste aksiale modiene (under 200 Hz):")
    modes = room_modes(L, W, H)
    for f, name, n in modes:
        print(f"  {f:6.0f} Hz  {name} ({n}. orden)")
    close = [(m1, m2) for i, m1 in enumerate(modes) for m2 in modes[i + 1:]
             if m1[1] != m2[1] and m1[2] <= 3 and m2[2] <= 3 and abs(m1[0] - m2[0]) / m1[0] < 0.05]
    for m1, m2 in close:
        print(f"  ! {m1[1]} og {m2[1]} har modi nesten oppå hverandre ({m1[0]:.0f}/{m2[0]:.0f} Hz) – ekstra sterk topp/hakk.")
    print("\nLytteplass: unngå midt i rommet (lengderetning) – der er hakket fra første lengdemodus "
          f"({SPEED_OF_SOUND/(2*L):.0f} Hz) dypest. Prøv rundt 38 % av lengden fra front- eller bakvegg "
          f"(≈ {0.38*L:.2f} m).")
    if a.listener_wall:
        print(f"Med hodet {a.listener_wall:.2f} m fra bakveggen gir veggrefleksen et hakk rundt "
              f"{boundary_null(a.listener_wall):.0f} Hz.")
    if a.speaker_wall:
        f0 = boundary_null(a.speaker_wall)
        print(f"Høyttalerne {a.speaker_wall:.2f} m fra frontveggen gir et hakk rundt {f0:.0f} Hz (SBIR).")
        if 60 < f0 < 250:
            print("  Det ligger midt i bassområdet. Prøv enten nærmere veggen (≤ 0,3 m løfter hakket over "
                  f"{boundary_null(0.3):.0f} Hz, der det er mindre merkbart) eller lenger ut (≥ 1,2 m flytter det "
                  f"ned til {boundary_null(1.2):.0f} Hz). Ha ulik avstand til front- og sidevegg.")
    if a.side_wall:
        print(f"Avstand {a.side_wall:.2f} m til sidevegg gir hakk rundt {boundary_null(a.side_wall):.0f} Hz.")
        if a.speaker_wall and abs(a.side_wall - a.speaker_wall) < 0.15:
            print("  Avstand til front- og sidevegg er nesten lik – da forsterker hakkene hverandre. Gjør dem ulike.")


def _plot(path, measured, res, tgt, title):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    sel = (FREQS >= FIT_LO) & (FREQS <= FIT_HI)
    off = np.mean((tgt - measured)[sel])
    fig, ax = plt.subplots(figsize=(9, 4.5))
    ax.semilogx(FREQS, measured + off, label="Målt (flat EQ)", color="#999")
    ax.semilogx(FREQS, res["corrected"] + res["level_offset_db"], label="Med anbefalt EQ", color="#1f6feb")
    ax.semilogx(FREQS, tgt, label="Mål", color="#d29922", ls="--")
    ax.set_xlim(20, 20000)
    ax.set_xlabel("Hz")
    ax.set_ylabel("dB")
    ax.set_title(title)
    ax.grid(True, which="both", alpha=0.3)
    ax.legend()
    fig.tight_layout()
    fig.savefig(path, dpi=130)
    print(f"Skrev {path}")


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("sweep", help="lag målesignal (WAV)")
    s.add_argument("out")
    s.add_argument("--channel", choices=["both", "left", "right"], default="both")
    s.set_defaults(func=cmd_sweep)

    f = sub.add_parser("fit", help="beregn EQ-innstillinger fra opptak")
    f.add_argument("--car", choices=list(profiles()), required=True)
    f.add_argument("--positions", nargs="+", required=True,
                   help="opptak med flat EQ, flere mikrofonplasseringer rundt hodet")
    f.add_argument("--cal", help="UMIK-1 kalibreringsfil (.txt)")
    f.add_argument("--reference", help="opptak med flat EQ på fast plass (for båndmåling)")
    f.add_argument("--band", nargs="+",
                   help="ett opptak per bånd i rekkefølge, samme plass som --reference, "
                        "f.eks. bass.wav@6 (verdien glidebryteren sto på; standard = maks)")
    f.add_argument("--range", nargs=3, type=float, metavar=("MIN", "MAX", "TRINN"),
                   help="glidebryterområde i bilen, f.eks. -6 6 0.5")
    f.add_argument("--bass", type=float, help="bassløft i målkurven (dB); standard fra profilen")
    f.add_argument("--tilt", type=float, help="fall per oktav over 1 kHz (dB); standard fra profilen")
    f.add_argument("--fit-lo", type=float, help="laveste frekvens i tilpasningen (Hz)")
    f.add_argument("--smoothing", type=float, default=3.0, help="glatting, 1/N oktav")
    f.add_argument("--json")
    f.add_argument("--plot")
    f.set_defaults(func=cmd_fit)

    b = sub.add_parser("balance", help="sammenlign venstre og høyre side")
    b.add_argument("--left", required=True)
    b.add_argument("--right", required=True)
    b.add_argument("--cal")
    b.set_defaults(func=cmd_balance)

    c = sub.add_parser("compare", help="sammenlign plasseringer (stue)")
    c.add_argument("--profile", choices=[k for k, p in profiles().items() if p.room], default="powernode2")
    c.add_argument("--setup", nargs="+", action="append", required=True, metavar=("NAVN", "OPPTAK"),
                   help="navn på oppsettet fulgt av opptakene (flat EQ). Gjenta for hvert oppsett.")
    c.add_argument("--cal")
    c.set_defaults(func=cmd_compare)

    r = sub.add_parser("room", help="rom-modi og plasseringsråd ut fra rommål")
    r.add_argument("--dims", nargs=3, type=float, required=True, metavar=("LENGDE", "BREDDE", "HØYDE"))
    r.add_argument("--speaker-wall", type=float, help="avstand høyttalerfront–frontvegg (m)")
    r.add_argument("--side-wall", type=float, help="avstand høyttaler–sidevegg (m)")
    r.add_argument("--listener-wall", type=float, help="avstand hode–bakvegg (m)")
    r.set_defaults(func=cmd_room)

    a = p.parse_args(argv)
    a.func(a)


if __name__ == "__main__":
    main()
