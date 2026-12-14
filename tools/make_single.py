#!/usr/bin/env python3
"""
Slår sammen all Swift-kode til én fil som limes inn i ContentView.swift i en ny
Swift Playgrounds-app («Min app»). Malens egen MyApp.swift (@main) beholdes, derfor
tas CarEQApp.swift ikke med.

    python3 tools/make_single.py   -> build/CarEQ_ContentView.swift og build/kopier.html
"""
import html
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
CORE_DIRS = [ROOT / "swift" / "EQKit" / "Sources" / "EQCore", ROOT / "swift" / "EQKit" / "Sources" / "RoomEQ"]
APP = ROOT / "ios" / "CarEQ"
OUT = ROOT / "build"

files = [f for d in CORE_DIRS for f in sorted(d.glob("*.swift"))] + [p for p in sorted(APP.glob("*.swift")) if p.name != "CarEQApp.swift"]
imports, bodies = [], []
for f in files:
    text = f.read_text(encoding="utf-8")
    for m in re.findall(r"^import (\w+)\s*$", text, flags=re.M):
        if m not in ("EQCore", "RoomEQ") and m not in imports:
            imports.append(m)
    body = re.sub(r"^import \w+\s*\n", "", text, flags=re.M).strip()
    bodies.append(f"// MARK: - ===== {f.name} =====\n\n{body}\n")

order = ["Foundation", "SwiftUI", "Charts", "UniformTypeIdentifiers", "AVFoundation", "RoomPlan"]
imports.sort(key=lambda m: order.index(m) if m in order else 99)
src = ("// CarEQ – hele appen i én fil. Lim inn i ContentView.swift i en ny Swift Playgrounds-app.\n"
       "// Behold malens MyApp.swift (den starter ContentView()). Generert av tools/make_single.py.\n\n"
       + "\n".join(f"import {m}" for m in imports) + "\n\n" + "\n".join(bodies))
OUT.mkdir(exist_ok=True)
(OUT / "CarEQ_ContentView.swift").write_text(src, encoding="utf-8")

page = f"""<!DOCTYPE html>
<html lang="no"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>CarEQ – kode til Swift Playgrounds</title>
<meta name="claude:search" content="En side med kildekoden til en lydmålingsapp, samlet i én Swift-fil. Leseren kopierer koden med én knapp og limer den inn i Swift Playgrounds på iPad. Enkel side med nummererte steg, stor kopieringsknapp og kodevisning.">
<style>
*{{box-sizing:border-box}}:root[data-theme=light]{{color-scheme:light}}:root[data-theme=dark]{{color-scheme:dark}}
:root{{color-scheme:light dark;--bg:#fff;--fg:#1a1a1a;--mut:#666;--card:#f4f4f5;--acc:#2563eb}}
@media (prefers-color-scheme:dark){{:root{{--bg:#111;--fg:#eee;--mut:#9a9a9a;--card:#1c1c1e;--acc:#4f8cff}}}}
body{{margin:0;font:16px/1.5 -apple-system,system-ui,sans-serif;background:var(--bg);color:var(--fg)}}
main{{max-width:760px;margin:0 auto;padding:24px 18px 48px}}
h1{{font-size:22px;margin:0 0 4px}} p.sub{{color:var(--mut);margin:0 0 18px}}
ol{{padding-left:22px}} li{{margin:6px 0}}
button{{font:600 17px -apple-system,system-ui;background:var(--acc);color:#fff;border:0;border-radius:12px;padding:14px 20px;width:100%;margin:12px 0}}
#ok{{color:#16a34a;font-weight:600;min-height:1.5em;text-align:center}}
pre{{background:var(--card);border-radius:12px;padding:12px;max-height:260px;overflow:auto;font-size:12px}}
code{{font-family:ui-monospace,Menlo,monospace}}
</style></head><body><main>
<h1>CarEQ → Swift Playgrounds</h1>
<p class="sub">Hele appen i én fil ({len(src.splitlines())} linjer).</p>
<ol>
<li>Åpne <b>Min app</b> i Swift Playgrounds.</li>
<li>Trykk på knappen under for å kopiere koden.</li>
<li>Åpne <code>ContentView.swift</code>, merk alt (trykk lenge → Marker alt) og lim inn, slik at den gamle koden erstattes.</li>
<li>La <code>MyApp.swift</code> være som den er.</li>
<li>Trykk på appnavnet øverst → <b>Appinnstillinger → Funksjoner</b> → legg til <b>Kamera</b> og <b>Mikrofon</b> med en kort forklaring.</li>
<li>Trykk ▶.</li>
</ol>
<button id="copy">Kopier koden</button>
<div id="ok"></div>
<pre><code id="src">{html.escape(src)}</code></pre>
</main>
<script>
document.getElementById('copy').onclick = async () => {{
  const t = document.getElementById('src').textContent, ok = document.getElementById('ok');
  try {{ await navigator.clipboard.writeText(t); ok.textContent = 'Kopiert – lim inn i ContentView.swift'; }}
  catch (e) {{
    const r = document.createRange(); r.selectNodeContents(document.getElementById('src'));
    const s = getSelection(); s.removeAllRanges(); s.addRange(r);
    try {{ document.execCommand('copy'); ok.textContent = 'Kopiert – lim inn i ContentView.swift'; }}
    catch (e2) {{ ok.textContent = 'Koden er merket – trykk Kopier i menyen.'; }}
  }}
}};
</script></body></html>"""
(OUT / "kopier.html").write_text(page, encoding="utf-8")
print(f"Skrev {OUT/'CarEQ_ContentView.swift'} ({len(src.splitlines())} linjer) og {OUT/'kopier.html'}")
