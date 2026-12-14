#!/usr/bin/env python3
"""
Lager CarEQ.swiftpm (App Playground for Swift Playgrounds på iPad) fra kildene i swift/ og ios/.
Kjerne og app slås sammen til én modul, fordi Swift Playgrounds ikke håndterer lokale pakker godt.

    python3 tools/make_swiftpm.py            -> build/CarEQ.swiftpm
"""
import pathlib
import re
import shutil

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "build" / "CarEQ.swiftpm"
CORE_DIRS = [ROOT / "swift" / "EQKit" / "Sources" / "EQCore", ROOT / "swift" / "EQKit" / "Sources" / "RoomEQ"]
APP = ROOT / "ios" / "CarEQ"

PACKAGE = '''// swift-tools-version: 5.9
// App Playground for Swift Playgrounds (iPad). Generert av tools/make_swiftpm.py – ikke rediger her.
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "CarEQ",
    platforms: [
        .iOS("17.0")
    ],
    products: [
        .iOSApplication(
            name: "CarEQ",
            targets: ["AppModule"],
            bundleIdentifier: "no.careq.app",
            displayVersion: "0.3",
            bundleVersion: "3",
            supportedDeviceFamilies: [
                .pad,
                .phone
            ],
            supportedInterfaceOrientations: [
                .portrait,
                .landscapeRight,
                .landscapeLeft,
                .portraitUpsideDown(.when(deviceFamilies: [.pad]))
            ],
            capabilities: [
                .camera(purposeString: "Kamera og LiDAR brukes til å skanne rommet (RoomPlan)."),
                .microphone(purposeString: "Brukes til å måle lyden i bilen og stua med UMIK-1.")
            ]
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: "."
        )
    ]
)
'''

README = '''CarEQ for Swift Playgrounds (iPad)
==================================

1. Legg hele mappen CarEQ.swiftpm i iCloud Drive (eller «På min iPad») via Filer-appen.
2. Trykk på CarEQ.swiftpm i Filer – den åpnes i Swift Playgrounds (gratis i App Store).
3. Trykk ▶ (Kjør). Godta tilgang til mikrofon og kamera.
4. Koble UMIK-1 til USB-C-porten før du måler.

Feilmeldinger: trykk på den røde markeringen i Playgrounds, ta skjermbilde og send det.
Opptak og skanninger deles ut via «Eksport» nederst i appen (Arkiver i Filer / AirDrop).
'''


def main():
    if OUT.exists():
        shutil.rmtree(OUT)
    OUT.mkdir(parents=True)
    (OUT / "Package.swift").write_text(PACKAGE, encoding="utf-8")
    # Utenfor .swiftpm-mappen: Playgrounds klager på ukjente filer i app-modulen
    (OUT.parent / "LESMEG_iPad.txt").write_text(README, encoding="utf-8")
    n = 0
    for src in [f for d in CORE_DIRS for f in sorted(d.glob("*.swift"))] + sorted(APP.glob("*.swift")):
        text = src.read_text(encoding="utf-8")
        text = re.sub(r"^import (EQCore|RoomEQ)\s*\n", "", text, flags=re.M)
        (OUT / src.name).write_text(text, encoding="utf-8")
        n += 1
    names = [p.name for p in OUT.glob("*.swift") if p.name != "Package.swift"]
    assert len(names) == len(set(names)) == n, "to filer med samme navn"
    print(f"Skrev {OUT} ({n} Swift-filer)")


if __name__ == "__main__":
    main()
