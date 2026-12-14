#!/usr/bin/env python3
"""
careq – CarEQ: tilpass bilens innebygde equalizer til en målt frekvensrespons.

Kommandoer:
  careq.py sweep  OUT.wav [--channel both|left|right]   Lag målesignal
  careq.py fit    --car tesla-premium|egolf ...           Beregn EQ-innstillinger
  careq.py balance --left L.wav --right R.wav             Sjekk venstre/høyre-balanse
Kjør med -h for detaljer. Stua (Powernode 2) ligger i roomeq.py.
Felles målekjerne: eqcore.py.
"""
from __future__ import annotations

import argparse
import sys

from eqcore import Band, EQProfile, add_common_commands


def profiles() -> dict[str, EQProfile]:
    """Bilprofiler. NB: glidebryterområdene er antatt og MÅ sjekkes i bilen (--range).
    Båndformene er gjetninger; mål dem med --reference og --band for et godt resultat."""
    return {
        "tesla-premium": EQProfile(
            "tesla-premium", "Tesla Model Y (premium lyd)", -6, 6, 0.5, [
                Band("Bass", ("lowshelf", 80, 0.7)),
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
