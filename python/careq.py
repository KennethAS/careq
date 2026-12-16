#!/usr/bin/env python3
"""
careq – CarEQ: tilpass bilens innebygde equalizer til en målt frekvensrespons.

Kommandoer:
  careq.py sweep  OUT.wav [--channel both|left|right]   Lag målesignal
  careq.py fit    --car tesla-premium|egolf ...           Beregn EQ-innstillinger
  careq.py balance --left L.wav --right R.wav             Sjekk venstre/høyre-balanse
  careq.py mikkal --ref U.wav --cal K.txt --test T.wav --out F.txt  Kalibrer telefonens mikrofon mot UMIK-1
Kjør med -h for detaljer. Stua (Powernode 2) ligger i roomeq.py.
Felles målekjerne: eqcore.py.
"""
from __future__ import annotations

import argparse
import sys

from eqcore import Band, EQProfile, add_common_commands


def profiles() -> dict[str, EQProfile]:
    """Bilprofiler. NB: e-Golf-området er antatt og MÅ sjekkes i bilen (--range).
    Båndformene er gjetninger; mål dem med --reference og --band for et godt resultat."""
    return {
        # Tesla: 6 bånd (sjekket i bilen 14.12.2026). SUB går fra −5,5 til +6 (under −5,5 er «Demp»,
        # som aldri brukes); de andre −8 til +8, trinn 0,5 (sjekket). Navnene på bånd 3 og 5 vises
        # ikke i bilen, og alle båndformene er gjetninger til de er målt.
        "tesla-premium": EQProfile(
            "tesla-premium", "Tesla Model Y (premium lyd)", -8, 8, 0.5, [
                Band("Sub", ("lowshelf", 50, 0.7), vmin=-5.5, vmax=6),
                Band("Bass", ("lowshelf", 100, 0.7)),
                Band("Lav mellomtone", ("peak", 250, 0.9)),
                Band("Mellomtone", ("peak", 1000, 0.9)),
                Band("Høy mellomtone", ("peak", 3500, 0.9)),
                Band("Diskant", ("highshelf", 10000, 0.7)),
            ]),
        "egolf": EQProfile(
            "egolf", "VW e-Golf (Discover Pro)", -9, 9, 1, [
                Band("Bass", ("lowshelf", 100, 0.7)),
                Band("Mellomtone", ("peak", 1000, 0.5)),
                Band("Diskant", ("highshelf", 8000, 0.7)),
            ]),
    }


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if "powernode2" in argv:
        sys.exit("Stueprofilen er flyttet til roomeq.py: python3 roomeq.py fit --profile powernode2 ...")
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    add_common_commands(sub, profiles(), "--car", "i bilen")
    a = p.parse_args(argv)
    a.func(a)


if __name__ == "__main__":
    main()
