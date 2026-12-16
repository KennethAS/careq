#!/usr/bin/env python3
"""
eqcore – felles målekjerne for CarEQ (bil) og RoomEQ (stue).

Målesignal, dekonvolusjon, UMIK-1-kalibrering, glatting, læring av EQ-bånd og tilpasning
av glidebryterverdier. Ingen profiler her: bilprofilene ligger i careq.py og stueprofilene i
roomeq.py. Samme algoritme som Swift-modulen EQCore.
Avhenger kun av numpy og scipy (matplotlib for --plot).
"""
from __future__ import annotations

import copy
import json
import math
import os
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


def parse_curve(text: str) -> list[tuple[float, float]]:
    """Leser linjer «frekvens dB [mer]» (tab, mellomrom eller komma). Overskrifter, tekst og
    frekvens 0 hoppes over. Samme format som miniDSP-kalibreringsfiler og REW-målkurver."""
    pts = []
    for line in text.splitlines():
        parts = line.replace(",", " ").split()
        if len(parts) < 2:
            continue
        try:
            a, b = float(parts[0]), float(parts[1])
        except ValueError:
            continue
        if a > 0:
            pts.append((a, b))
    return pts


def curve_on_grid(points: list[tuple[float, float]]) -> np.ndarray:
    """Interpolerer punktene lineært i log-frekvens til FREQS; flatt utenfor endepunktene."""
    if len(points) < 2:
        raise ValueError("Trenger minst to punkter (frekvens dB).")
    fr = np.array([p[0] for p in points], dtype=float)
    db = np.array([p[1] for p in points], dtype=float)
    order = np.argsort(fr, kind="stable")
    return np.interp(np.log(FREQS), np.log(fr[order]), db[order])


def load_calibration(path: str) -> np.ndarray:
    """miniDSP-kalibreringsfil (frekvens dB [fase]). Returnerer korreksjon på FREQS."""
    with open(path, encoding="utf-8", errors="ignore") as fh:
        pts = parse_curve(fh.read())
    if len(pts) < 2:
        raise ValueError("Fant ingen gyldige linjer i kalibreringsfilen.")
    return curve_on_grid(pts)


# ---------------------------------------------------------------- egen mikrofonkalibrering

MIC_CAL_NORM = (200.0, 2000.0)   # nivået settes til 0 dB i snitt her
MIC_CAL_LIMIT = 15.0             # korreksjonen begrenses til ±15 dB (lite signal helt nederst/øverst)


def derive_mic_calibration(reference: list[np.ndarray], test: list[np.ndarray], smoothing: float = 6.0,
                           limit: float = MIC_CAL_LIMIT) -> np.ndarray:
    """Kalibrering for en mikrofon (f.eks. telefonens egen) ut fra målinger på samme plass og med samme
    volum som en kalibrert mikrofon (UMIK-1).
    reference: responser (dB) fra den kalibrerte mikrofonen, med kalibreringsfila allerede trukket fra.
    test: responser (dB, ukorrigert) fra mikrofonen som skal kalibreres.
    Returnerer korreksjonen på FREQS i samme fortegn som en miniDSP-fil (trekkes fra målingen):
    glattet test − referanse, med snittet i MIC_CAL_NORM satt til 0 dB og begrenset til ±limit."""
    if not reference or not test:
        raise ValueError("Trenger minst én måling med hver mikrofon.")
    d = smooth_db(power_average(test), smoothing) - smooth_db(power_average(reference), smoothing)
    sel = (FREQS >= MIC_CAL_NORM[0]) & (FREQS <= MIC_CAL_NORM[1])
    d = d - float(np.mean(d[sel]))
    return np.clip(d, -limit, limit)


def format_calibration(cal: np.ndarray, title: str = "CarEQ mikrofonkalibrering", every: int = 4) -> str:
    """Skriver kalibreringen som tekst «frekvens dB» (samme format som en miniDSP-fil), hvert `every` punkt
    av FREQS (12 per oktav) pluss siste punkt. Kan leses med load_calibration / Calibration.parse."""
    idx = list(range(0, FREQS.size, every))
    if idx[-1] != FREQS.size - 1:
        idx.append(FREQS.size - 1)
    lines = [f'"{title}"', "Frekvens\tdB"]
    lines += [f"{FREQS[i]:.2f}\t{(cal[i] + 0.0):.2f}" for i in idx]
    return "\n".join(lines) + "\n"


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
    vmin: float | None = None   # eget område for dette båndet (None = profilens område)
    vmax: float | None = None


@dataclass
class EQProfile:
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


    def band_range(self, band: Band) -> tuple[float, float]:
        """Glidebryterområdet for ett bånd: eget område hvis satt, ellers profilens."""
        return (self.vmin if band.vmin is None else band.vmin,
                self.vmax if band.vmax is None else band.vmax)

    def limits(self) -> list[tuple[float, float]]:
        return [self.band_range(b) for b in self.bands]

    def set_range(self, vmin: float, vmax: float, step: float) -> None:
        """Samme område for alle bånd (overstyrer egne områder per bånd)."""
        self.vmin, self.vmax, self.step = vmin, vmax, step
        for b in self.bands:
            b.vmin = b.vmax = None


CarProfile = EQProfile          # gammelt navn, beholdt for bakoverkompatibilitet


def band_shape(profile: EQProfile, band: Band) -> np.ndarray:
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


# Ferdige målkurver: (bassløft, diskantfall). «standard» bruker profilens verdier.
TARGET_PRESETS: dict[str, tuple[float, float] | None] = {
    "standard": None,
    "flat": (0.0, 0.0),
    "litt-bass": (3.0, 0.5),
}


def load_target(path: str) -> np.ndarray:
    """Egen målkurve fra fil: linjer «frekvens dB» (som en REW-målkurve). Nivået spiller ingen rolle."""
    with open(path, encoding="utf-8", errors="ignore") as fh:
        pts = parse_curve(fh.read())
    if len(pts) < 2:
        raise ValueError(f"Fant ikke minst to linjer «frekvens dB» i {path}.")
    return curve_on_grid(pts)


def resolve_target(prof: "EQProfile", name: str | None = None, bass: float | None = None,
                   tilt: float | None = None) -> tuple[np.ndarray, str]:
    """Målkurven for fit: en ferdig kurve (TARGET_PRESETS) eller en fil, ev. med eget bassløft/diskantfall.
    Returnerer (kurve, beskrivelse)."""
    name = name or "standard"
    if name not in TARGET_PRESETS:
        if bass is not None or tilt is not None:
            raise ValueError("--bass/--tilt kan ikke brukes sammen med en egen målkurve fra fil.")
        return load_target(name), f"egen ({os.path.basename(name)})"
    preset = TARGET_PRESETS[name] or (prof.bass_default, prof.tilt_default)
    b = preset[0] if bass is None else bass
    t = preset[1] if tilt is None else tilt
    return target_db(b, t), f"{name} (bassløft {b:+g} dB, diskantfall {t:g} dB/okt)"


# ---------------------------------------------------------------- tilpasning

def fit_eq(measured: np.ndarray, target: np.ndarray, shapes: list[np.ndarray],
           vmin: float, vmax: float, step: float,
           lo: float = FIT_LO, hi: float = FIT_HI,
           limits: list[tuple[float, float]] | None = None) -> dict:
    """
    Finn glidebryterverdier g_k (i trinn) som minimerer
        sum_f w(f) * (M(f) + sum_k g_k*step_units*S_k(f) + c - T(f))^2
    der c er fritt nivå (volum). Begrenset koordinatsøk, deretter diskret finjustering.
    limits: eget (min, maks) per bånd; uten den gjelder vmin/vmax for alle bånd.
    Identisk algoritme i Swift-appen.
    """
    sel = (FREQS >= lo) & (FREQS <= hi)
    m, t = measured[sel], target[sel]
    S = np.array([s[sel] for s in shapes])  # dB per trinn
    # Mindre vekt på de nederste og øverste oktavene
    w = np.ones(m.size)
    nk = len(shapes)
    if limits is None:
        limits = [(vmin, vmax)] * nk
    if len(limits) != nk:
        raise ValueError(f"limits har {len(limits)} områder, men det er {nk} bånd")
    smin = np.array([int(round(a / step)) for a, _ in limits])
    smax = np.array([int(round(b / step)) for _, b in limits])

    def cost(g):
        r = m + g @ S - t
        c = -np.sum(w * r) / np.sum(w)
        r = r + c
        return float(np.sum(w * r * r) / np.sum(w)), c

    # Kontinuerlig koordinatsøk med klemming
    g = np.clip(np.zeros(nk), smin, smax)   # start på 0, eller nærmeste lovlige verdi
    for _ in range(300):
        for k in range(nk):
            r = m + g @ S - t
            r = r - np.sum(w * r) / np.sum(w)       # fjern nivå
            sk = S[k] - np.sum(w * S[k]) / np.sum(w)
            denom = np.sum(w * sk * sk)
            if denom < 1e-12:
                continue
            delta = -np.sum(w * r * sk) / denom
            g[k] = min(max(g[k] + delta, smin[k]), smax[k])
    # Diskret: avrund og forbedre trinnvis
    gi = np.clip(np.round(g), smin, smax)
    best, _ = cost(gi)
    improved = True
    while improved:
        improved = False
        for k in range(nk):
            for d in (-1, 1):
                cand = gi.copy()
                cand[k] = min(max(cand[k] + d, smin[k]), smax[k])
                cst, _ = cost(cand)
                if cst < best - 1e-9:
                    best, gi, improved = cst, cand, True
    before, _ = cost(np.zeros(nk))
    after, level = cost(gi)
    corrected = measured + gi @ np.array(shapes)
    return {
        "steps": gi.astype(int).tolist(),
        "values": (gi * step + 0.0).tolist(),   # + 0.0 unngår «-0.0»
        "rms_before_db": math.sqrt(before),
        "rms_after_db": math.sqrt(after),
        "level_offset_db": level,
        "corrected": corrected,
    }


# ---------------------------------------------------------------- før/etter

OCTAVE_CENTERS = (63.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0)


def deviation_db(curve: np.ndarray, target: np.ndarray, lo: float = FIT_LO, hi: float = FIT_HI) -> np.ndarray:
    """Avvik fra målkurven på hele FREQS, med nivået (snittet i lo–hi) trukket fra."""
    sel = (FREQS >= lo) & (FREQS <= hi)
    d = curve - target
    return d - float(np.mean(d[sel]))


def rms_to_target(curve: np.ndarray, target: np.ndarray, lo: float = FIT_LO, hi: float = FIT_HI) -> float:
    """RMS-avvik fra målkurven i lo–hi etter at nivået er fjernet (samme mål som fit_eq bruker)."""
    sel = (FREQS >= lo) & (FREQS <= hi)
    return float(math.sqrt(np.mean(deviation_db(curve, target, lo, hi)[sel] ** 2)))


def octave_deviation(curve: np.ndarray, target: np.ndarray, lo: float = FIT_LO,
                     hi: float = FIT_HI) -> list[float | None]:
    """Gjennomsnittlig avvik (dB, nivå fjernet) per oktav rundt OCTAVE_CENTERS.
    Positivt = for sterkt. None når oktaven ligger utenfor lo–hi."""
    d = deviation_db(curve, target, lo, hi)
    out = []
    for fc in OCTAVE_CENTERS:
        sel = (FREQS >= max(lo, fc / math.sqrt(2))) & (FREQS < min(hi, fc * math.sqrt(2)))
        out.append(float(np.mean(d[sel])) if np.any(sel) else None)
    return out


def before_after(before: np.ndarray, after: np.ndarray, target: np.ndarray,
                 lo: float = FIT_LO, hi: float = FIT_HI) -> dict:
    """Sammenligner måling uten EQ (før) og med anbefalt EQ innstilt (etter) mot målkurven."""
    return {
        "rms_before_db": rms_to_target(before, target, lo, hi),
        "rms_after_db": rms_to_target(after, target, lo, hi),
        "octaves_hz": list(OCTAVE_CENTERS),
        "octave_before_db": octave_deviation(before, target, lo, hi),
        "octave_after_db": octave_deviation(after, target, lo, hi),
    }


def balance_db(left: np.ndarray, right: np.ndarray) -> float:
    """Positivt = venstre høyttalere er sterkere ved mikrofonen."""
    sel = (FREQS >= 250) & (FREQS <= 4000)
    return float(np.mean(left[sel]) - np.mean(right[sel]))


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
    prof = copy.deepcopy(a.profiles[a.profile])
    if a.range:
        prof.set_range(*a.range)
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
            v = float(value) if value is not None else prof.band_range(band)[1]
            diff = smooth_db(_measure(path, cal), 6) - smooth_db(ref, 6)
            band.shape_per_step = diff / (v / prof.step)
            print(f"  Målte båndform for {band.name} (satt til {v:+g})")
    else:
        print("MERK: båndformene er gjetninger. Mål dem med --reference og --band for best resultat.")

    shapes = [band_shape(prof, b) for b in prof.bands]
    lo = prof.fit_lo if a.fit_lo is None else a.fit_lo
    try:
        tgt, tgt_name = resolve_target(prof, a.target, a.bass, a.tilt)
    except (ValueError, OSError) as e:
        sys.exit(str(e))
    print(f"Målkurve: {tgt_name}")
    res = fit_eq(measured, tgt, shapes, prof.vmin, prof.vmax, prof.step, lo=lo, limits=prof.limits())

    print(f"\n{prof.title} – anbefalte innstillinger:")
    for b, v in zip(prof.bands, res["values"]):
        print(f"  {b.name:<16} {v:+g}")
    print(f"\nAvvik fra målkurven (RMS, {lo:.0f}–{FIT_HI/1000:.0f} kHz): "
          f"{res['rms_before_db']:.1f} dB -> {res['rms_after_db']:.1f} dB")

    after = None
    if a.after:
        after = smooth_db(power_average([_measure(p, cal) for p in a.after]), a.smoothing)
        ba = before_after(measured, after, tgt, lo)
        print(f"\nFør/etter (målt, {len(a.after)} opptak med EQ innstilt): "
              f"{ba['rms_before_db']:.1f} dB -> {ba['rms_after_db']:.1f} dB "
              f"(forventet {res['rms_after_db']:.1f} dB)")
        print("  Oktav      Før    Etter   (avvik fra målkurven, + = for sterkt)")
        for fc, b, e in zip(ba["octaves_hz"], ba["octave_before_db"], ba["octave_after_db"]):
            if b is None:
                continue
            name = f"{fc / 1000:g} kHz" if fc >= 1000 else f"{fc:g} Hz"
            print(f"  {name:<8} {b:+5.1f}  {e:+5.1f}")

    if a.json:
        out = {
            "profile": prof.key, "settings": dict(zip([b.name for b in prof.bands], res["values"])),
            "rms_before_db": res["rms_before_db"], "rms_after_db": res["rms_after_db"],
            "freqs": FREQS.tolist(), "measured_db": measured.tolist(),
            "corrected_db": res["corrected"].tolist(), "target_db": tgt.tolist(), "target": tgt_name,
        }
        if after is not None:
            out["after_db"] = after.tolist()
            out["before_after"] = ba
        with open(a.json, "w") as fh:
            json.dump(out, fh)
        print(f"Skrev {a.json}")
    if a.plot:
        _plot(a.plot, measured, res, tgt, prof.title, after)


def cmd_mikkal(a):
    cal = load_calibration(a.cal)
    ref = [_measure(p, cal) for p in a.ref]
    test = [_measure(p, None) for p in a.test]
    corr = derive_mic_calibration(ref, test)
    with open(a.out, "w", encoding="utf-8") as fh:
        fh.write(format_calibration(corr))
    print(f"Kalibrering for mikrofonen i --test ({len(a.test)} opptak mot {len(a.ref)} med kalibrert mikrofon):")
    for f in (40, 63, 100, 1000, 5000, 10000, 16000):
        i = int(np.argmin(np.abs(FREQS - f)))
        name = f"{f / 1000:g} kHz" if f >= 1000 else f"{f} Hz"
        print(f"  {name:<8} {corr[i]:+5.1f} dB")
    print(f"Skrev {a.out}. Bruk den med --cal {a.out} for opptak tatt med denne mikrofonen.")
    print("Ikke legg kalibreringsfila i repoet.")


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


def _plot(path, measured, res, tgt, title, after=None):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    sel = (FREQS >= FIT_LO) & (FREQS <= FIT_HI)
    off = np.mean((tgt - measured)[sel])
    fig, ax = plt.subplots(figsize=(9, 4.5))
    ax.semilogx(FREQS, measured + off, label="Målt (flat EQ)", color="#999")
    ax.semilogx(FREQS, res["corrected"] + res["level_offset_db"], label="Med anbefalt EQ", color="#1f6feb")
    if after is not None:
        ax.semilogx(FREQS, after + np.mean((tgt - after)[sel]), label="Etter (målt med EQ)", color="#2da44e", lw=2)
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


def add_common_commands(sub, profiles: dict[str, EQProfile], profile_flag: str, what: str) -> None:
    """Legger til sweep, fit og balance. profile_flag: «--car» (CarEQ) eller «--profile» (RoomEQ)."""
    s = sub.add_parser("sweep", help="lag målesignal (WAV)")
    s.add_argument("out")
    s.add_argument("--channel", choices=["both", "left", "right"], default="both")
    s.set_defaults(func=cmd_sweep)

    f = sub.add_parser("fit", help="beregn EQ-innstillinger fra opptak")
    f.add_argument(profile_flag, dest="profile", choices=list(profiles), required=len(profiles) > 1,
                   default=next(iter(profiles)) if len(profiles) == 1 else None)
    f.add_argument("--positions", nargs="+", required=True,
                   help="opptak med flat EQ, flere mikrofonplasseringer rundt hodet")
    f.add_argument("--cal", help="UMIK-1 kalibreringsfil (.txt)")
    f.add_argument("--reference", help="opptak med flat EQ på fast plass (for båndmåling)")
    f.add_argument("--band", nargs="+",
                   help="ett opptak per bånd i rekkefølge, samme plass som --reference, "
                        "f.eks. bass.wav@6 (verdien glidebryteren sto på; standard = maks)")
    f.add_argument("--range", nargs=3, type=float, metavar=("MIN", "MAX", "TRINN"),
                   help=f"glidebryterområde {what} for alle bånd, f.eks. -6 6 0.5 "
                        "(overstyrer egne områder per bånd i profilen)")
    f.add_argument("--target", metavar="NAVN|FIL",
                   help="målkurve: " + ", ".join(TARGET_PRESETS) + " (standard = profilens), "
                        "eller en fil med linjer «frekvens dB»")
    f.add_argument("--bass", type=float, help="bassløft i målkurven (dB); standard fra profilen")
    f.add_argument("--tilt", type=float, help="fall per oktav over 1 kHz (dB); standard fra profilen")
    f.add_argument("--fit-lo", type=float, help="laveste frekvens i tilpasningen (Hz)")
    f.add_argument("--after", nargs="+",
                   help="opptak med anbefalt EQ innstilt (samme plasser som --positions) for før/etter")
    f.add_argument("--smoothing", type=float, default=3.0, help="glatting, 1/N oktav")
    f.add_argument("--json")
    f.add_argument("--plot")
    f.set_defaults(func=cmd_fit, profiles=profiles)

    k = sub.add_parser("mikkal", help="lag kalibreringsfil for en ukalibrert mikrofon (f.eks. telefonens) "
                                      "mot en kalibrert (UMIK-1)")
    k.add_argument("--ref", nargs="+", required=True, help="opptak med den kalibrerte mikrofonen (UMIK-1)")
    k.add_argument("--cal", required=True, help="kalibreringsfila til den kalibrerte mikrofonen")
    k.add_argument("--test", nargs="+", required=True,
                   help="opptak med mikrofonen som skal kalibreres, samme plass og volum")
    k.add_argument("--out", required=True, help="kalibreringsfil som skrives (tekst, frekvens dB)")
    k.set_defaults(func=cmd_mikkal)

    b = sub.add_parser("balance", help="sammenlign venstre og høyre side")
    b.add_argument("--left", required=True)
    b.add_argument("--right", required=True)
    b.add_argument("--cal")
    b.set_defaults(func=cmd_balance)
