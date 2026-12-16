#!/usr/bin/env python3
"""
Sjekker at fasitfila for Swift (swift/EQKit/Tests/EQCoreTests/Fixtures/paritet.json) stemmer med
dagens Python-kjerne. Feiler den etter en villet endring i algoritmen: kjør `python3 paritet.py --skriv`,
og sørg for at Swift-testene (ParityTests) også blir grønne – Python og Swift er samme algoritme.
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import paritet as P

TOL = 1e-7


def sammenlign(a, b, sti="$"):
    if isinstance(a, dict):
        assert isinstance(b, dict) and a.keys() == b.keys(), f"{sti}: ulike nøkler"
        for k in a:
            sammenlign(a[k], b[k], f"{sti}.{k}")
    elif isinstance(a, list):
        assert isinstance(b, list) and len(a) == len(b), f"{sti}: ulik lengde"
        for i, (x, y) in enumerate(zip(a, b)):
            sammenlign(x, y, f"{sti}[{i}]")
    elif isinstance(a, (int, float)) and not isinstance(a, bool):
        assert abs(a - b) <= TOL * max(1.0, abs(a)), f"{sti}: {a} != {b}"
    else:
        assert a == b, f"{sti}: {a!r} != {b!r}"


def main():
    if not os.path.exists(P.FIL):
        sys.exit("Fasitfila mangler. Kjør: python3 paritet.py --skriv")
    with open(P.FIL, encoding="utf-8") as fh:
        lagret = json.load(fh)
    na = json.loads(P.tekst())
    try:
        sammenlign(na, lagret)
    except AssertionError as e:
        sys.exit(f"Fasitfila er utdatert ({e}). Kjør: python3 paritet.py --skriv")
    print(f"[paritet] fasitfila stemmer ({len(lagret['tilpasning'])} tilpasninger, "
          f"{len(lagret['respons'])} responser, {len(lagret['biquad'])} biquad-kurver)")
    print("Paritetsfasit OK")


if __name__ == "__main__":
    main()
