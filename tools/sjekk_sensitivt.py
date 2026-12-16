#!/usr/bin/env python3
"""
Sjekker at ingenting sensitivt er i ferd med å havne i det offentlige repoet.
Kjøres automatisk før hver push (.githooks/pre-push) og i GitHub Actions.

    python3 tools/sjekk_sensitivt.py            # sjekk filene git sporer + filer som står klare (staged)
    python3 tools/sjekk_sensitivt.py --alle     # sjekk alle filer i mappen (før første commit)
    python3 tools/sjekk_sensitivt.py --commits A..B   # også commit-meldinger og forfattere

Avslutter med kode 1 hvis noe blir funnet. Ord du ikke vil skal lekke (navn, adresse,
serienummer o.l.) legges i .git/info/sensitive-ord (én per linje). Den fila ligger
utenfor repoet og blir aldri lastet opp.
"""
from __future__ import annotations

import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MAX_BYTES = 2_000_000

FORBUDTE_FILER = [
    (r"\.(wav|flac|mp3|m4a|aiff?)$", "lydopptak"),
    (r"(^|/)opptak/", "opptaksmappe"),
    (r"(^|/)rom[^/]*\.json$", "romskanning (kan vise planløsningen i hjemmet)"),
    (r"\.(ipa|mobileprovision|p12|pem|key|cer|keystore|jks)$", "app-pakke eller nøkkel/sertifikat"),
    (r"(^|/)\.env(\.|$)", "miljøfil"),
    (r"(^|/)(id_rsa|id_ed25519)", "SSH-nøkkel"),
    (r"(^|/)\.DS_Store$", "macOS-metadata"),
    (r"\.xcuserdata(/|$)|xcuserdata/", "Xcode-brukerdata"),
]

MONSTRE = [
    (r"-----BEGIN [A-Z ]*PRIVATE KEY-----", "privat nøkkel"),
    (r"\bgh[pousr]_[A-Za-z0-9]{30,}", "GitHub-token"),
    (r"\bgithub_pat_[A-Za-z0-9_]{30,}", "GitHub-token"),
    (r"\bsk-[A-Za-z0-9_\-]{20,}", "API-nøkkel (sk-)"),
    (r"\bAKIA[0-9A-Z]{16}\b", "AWS-nøkkel"),
    (r"\bAIza[0-9A-Za-z_\-]{30,}", "Google-nøkkel"),
    (r"\bxox[abprs]-[A-Za-z0-9\-]{10,}", "Slack-token"),
    (r"(?i)\b(password|passord|secret|api[_-]?key|token)\s*[:=]\s*['\"][^'\"]{6,}['\"]", "hemmelighet i kode"),
    (r"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}", "e-postadresse"),
    (r"(?<![\w/])/(home|root|Users|mnt/user-data|private/var)/[^\s'\"]*", "absolutt sti fra en maskin"),
    (r"\b(?:\d{1,3}\.){3}\d{1,3}\b", "IP-adresse"),
    (r"(?i)\bSens Factor\b|\bSERNO:\s*\d{6,}", "mikrofonkalibrering med serienummer"),
    (r"\b[A-HJ-NPR-Z0-9]{17}\b", "mulig VIN (bilens understellsnummer)"),
    (r"(?<!\d)(?:\+47\s?)?[49]\d{2}\s?\d{2}\s?\d{3}(?!\d)", "mulig norsk mobilnummer"),
    (r"(?i)\bclaude\.ai/(code|chat|share)/", "lenke til privat samtale"),
]

# Kjente, ufarlige treff (filsti-regex, tekst-regex)
TILLATT = [
    (r"tools/sjekk_sensitivt\.py$", r".*"),                       # denne fila definerer mønstrene
    (r"python/test_sim\.py$", r"SERNO: 7000000|Sens Factor"),       # oppdiktet testfil
    (r".*", r"noreply@(anthropic\.com|github\.com)"),
    (r".*", r"@users\.noreply\.github\.com"),                     # GitHubs anonyme adresse (f.eks. merge-commits)
    (r".*", r"\b(?:0|1|2)\.\d+\.\d+\.\d+\b"),                        # versjonsnumre som ligner IP
    (r"BAZZITE\.md$", r"registry\.fedoraproject\.org"),
]


def tekstfil(data: bytes) -> bool:
    return b"\x00" not in data[:8000]


def filer(alle: bool) -> list[str]:
    if alle:
        ut = []
        for p in ROOT.rglob("*"):
            rel = p.relative_to(ROOT).as_posix()
            if p.is_file() and not rel.startswith((".git/", "build/")) and "__pycache__" not in rel:
                ut.append(rel)
        return sorted(ut)
    spor = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, capture_output=True, check=True).stdout
    staged = subprocess.run(["git", "diff", "--cached", "--name-only", "-z"], cwd=ROOT,
                            capture_output=True, check=True).stdout
    navn = {n.decode() for n in (spor + staged).split(b"\0") if n}
    return sorted(n for n in navn if (ROOT / n).is_file())


def lokale_ord() -> list[str]:
    p = ROOT / ".git" / "info" / "sensitive-ord"
    if not p.exists():
        return []
    return [l.strip() for l in p.read_text(encoding="utf-8").splitlines() if l.strip() and not l.startswith("#")]


def png_tekst(data: bytes) -> list[str]:
    """Tekstbiter i PNG (tEXt/iTXt/zTXt) – kan inneholde brukernavn, stier o.l."""
    ut, i = [], 8
    while i + 8 <= len(data):
        n = int.from_bytes(data[i:i + 4], "big")
        typ = data[i + 4:i + 8]
        if typ in (b"tEXt", b"iTXt", b"zTXt"):
            ut.append(data[i + 8:i + 8 + min(n, 200)].decode("latin-1", "replace").replace("\0", "="))
        i += 12 + n
    return ut


def sjekk_meldinger(omfang: str, ord_: list[str]) -> list[str]:
    """Sjekker forfatter, e-post og meldingstekst i commitene som skal pushes."""
    logg = subprocess.run(["git", "log", "--format=%H%x00%an%x00%ae%x00%cn%x00%ce%x00%B%x1e", omfang],
                          cwd=ROOT, capture_output=True, text=True).stdout
    funn = []
    for post in filter(None, (x.strip() for x in logg.split("\x1e"))):
        h, *felt = post.split("\x00")
        tekst = "\n".join(felt)
        for rx, hva in MONSTRE:
            for m in re.finditer(rx, tekst):
                if any(re.search(tp, m.group(0)) for fp, tp in TILLATT if fp == r".*"):
                    continue
                funn.append(f"commit {h[:8]}: {hva} «{m.group(0)[:60]}»")
        for o in ord_:
            if o.lower() in tekst.lower():
                funn.append(f"commit {h[:8]}: lokalt sensitivt ord «{o}»")
    return funn


def main() -> int:
    alle = "--alle" in sys.argv
    funn = []
    ord_ = lokale_ord()
    if "--commits" in sys.argv:
        funn += sjekk_meldinger(sys.argv[sys.argv.index("--commits") + 1], ord_)
    for rel in filer(alle):
        p = ROOT / rel
        data = p.read_bytes()
        for rx, hva in FORBUDTE_FILER:
            if re.search(rx, rel, flags=re.I):
                funn.append(f"{rel}: forbudt filtype – {hva}")
        if len(data) > MAX_BYTES:
            funn.append(f"{rel}: stor fil ({len(data)//1000} kB) – sjekk at den skal med")
        if rel.lower().endswith(".png"):
            for t in png_tekst(data):
                if not re.match(r"(Software=matplotlib|Software=Matplotlib)", t):
                    funn.append(f"{rel}: PNG-metadata «{t[:80]}»")
            continue
        if rel.lower().endswith((".jpg", ".jpeg", ".heic")):
            funn.append(f"{rel}: bilde med mulig EXIF/GPS – fjern metadata først")
            continue
        if not tekstfil(data):
            funn.append(f"{rel}: binærfil – sjekk manuelt")
            continue
        tekst = data.decode("utf-8", "replace")
        for nr, linje in enumerate(tekst.splitlines(), 1):
            for rx, hva in MONSTRE:
                for m in re.finditer(rx, linje):
                    treff = m.group(0)
                    if any(re.search(fp, rel) and re.search(tp, treff) for fp, tp in TILLATT):
                        continue
                    funn.append(f"{rel}:{nr}: {hva} «{treff[:60]}»")
            for o in ord_:
                if o.lower() in linje.lower():
                    funn.append(f"{rel}:{nr}: lokalt sensitivt ord «{o}»")
    if funn:
        print("STOPP – mulig sensitiv informasjon:\n")
        for f in funn:
            print("  " + f)
        print("\nRett opp, eller legg et kjent ufarlig treff i TILLATT i tools/sjekk_sensitivt.py.")
        return 1
    print(f"OK – ingen sensitive funn ({'alle filer' if alle else 'sporede filer'}).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
