#!/usr/bin/env python3
"""
roomeq – RoomEQ (eksperimentelt): plassering og tonekontroller i stua.

Kommandoer:
  roomeq.py sweep   OUT.wav [--channel both|left|right]   Lag målesignal
  roomeq.py fit     [--profile powernode2] ...             Beregn bass/diskant
  roomeq.py balance --left L.wav --right R.wav             Sjekk venstre/høyre-balanse
  roomeq.py compare --setup NAVN opptak.wav ... [--setup …] Sammenlign plasseringer
  roomeq.py room    --dims L B H [...]                     Råd ut fra rommål
  roomeq.py scan    rom.json [...]                         Analyser romskanning fra appen
Felles målekjerne: eqcore.py. Bilene ligger i careq.py.
"""
from __future__ import annotations

import argparse
import sys

import numpy as np

from eqcore import (FIT_HI, FREQS, Band, EQProfile, _measure, add_common_commands, band_shape, fit_eq,
                    load_calibration, power_average, smooth_db, target_db)


def profiles() -> dict[str, EQProfile]:
    # BluOS: bass/diskant -6..+6 dB i trinn på 0,5. Slå på "Tone Controls" (0/0)
    # FØR referansemålingen: bryteren endrer nivået og kan endre grunnkurven.
    # Uten subwoofer ruller høyttalerne av i bunnen; ikke prøv å løfte under ca. 45 Hz.
    return {
        "powernode2": EQProfile(
            "powernode2", "Stue: Bluesound Powernode 2", -6, 6, 0.5, [
                Band("Bass", ("lowshelf", 100, 0.7)),
                Band("Diskant", ("highshelf", 6000, 0.7)),
            ], bass_default=3.0, tilt_default=0.8, fit_lo=45.0, room=True),
    }


# ---------------------------------------------------------------- plassering

SPEED_OF_SOUND = 343.0


def placement_score(positions: list[np.ndarray], profile: EQProfile,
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
    res = fit_eq(avg3, target, shapes, profile.vmin, profile.vmax, profile.step, lo=lo,
                 limits=profile.limits())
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


def cmd_scan(a):
    import roomscan
    args = [a.scan]
    for flag in ("left", "right", "listener"):
        v = getattr(a, flag)
        if v:
            args += [f"--{flag}", str(v[0]), str(v[1])]
    roomscan.main(args)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    add_common_commands(sub, profiles(), "--profile", "i BluOS")

    c = sub.add_parser("compare", help="sammenlign plasseringer")
    c.add_argument("--profile", choices=list(profiles()), default="powernode2")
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

    sc = sub.add_parser("scan", help="analyser romskanning (JSON fra appen)")
    sc.add_argument("scan")
    sc.add_argument("--left", nargs=2, type=float)
    sc.add_argument("--right", nargs=2, type=float)
    sc.add_argument("--listener", nargs=2, type=float)
    sc.set_defaults(func=cmd_scan)

    a = p.parse_args(argv)
    a.func(a)


if __name__ == "__main__":
    main()
