# CarEQ – målt EQ-innstilling for bilen (POC)

> **Laget med AI.** Hele prosjektet – kode, tester, dokumentasjon og byggeoppsett – er skrevet av
> Claude (Anthropic) i samtale med eieren av repoet, som har styrt arbeidet og testet på egne enheter.
> Det er et hobbyprosjekt og et proof of concept: algoritmene er testet i simulering, men målingene er
> ikke verifisert mot profesjonelle verktøy. Bruk på eget ansvar.

Måler bilens frekvensrespons med en UMIK-1-mikrofon og regner ut de beste verdiene for bilens
**innebygde** equalizer. Ingen inngrep i bilen og ingen innkjøp, og innstillingene virker for alle
lydkilder (også Teslas egen Spotify).

## Status og prioritering

| Del | Status |
|---|---|
| **CarEQ** – Tesla Model Y (premium, 6 bånd) og VW e-Golf (Discover Pro, 3 bånd) | **Hovedsak.** Algoritmen er testet i simulering; appen bygger. Neste: første ekte måling i begge bilene. |
| **RoomEQ** – stua (Bluesound Powernode 2: bass/diskant, plassering, LiDAR-skanning) | **Eksperimentelt, på vent.** Koden er med og testes, men utvikles videre først når CarEQ er verifisert. Skjult i appen til det slås på. |

Begge bygger på samme målekjerne (EQCore). Når CarEQ virker i praksis, er kjernen bevist, og RoomEQ er
i hovedsak en egen profil pluss plasseringsverktøyene.

## Struktur

| Sti | Hva |
|---|---|
| `python/eqcore.py` | **Felles kjerne:** målesignal, dekonvolusjon, kalibrering, glatting, båndlæring, tilpasning. |
| `python/careq.py` | **CarEQ** (CLI): bilprofiler + `sweep`, `fit`, `balance`, `mikkal`. |
| `python/roomeq.py` | **RoomEQ** (CLI): stueprofil + `compare`, `room`, `scan` i tillegg. |
| `python/roomscan.py` | Analyse av romskanning (JSON fra appen). Brukes av `roomeq.py scan`. |
| `python/test_*.py` | Simuleringstester: bil (`test_sim`), stue (`test_room`), romskanning (`test_roomscan`). Enhetstester for kjernen (`test_fit`) og sjekk av paritetsfasiten (`test_paritet`). |
| `python/paritet.py` | Lager fasiten Swift sammenlignes mot (`swift/EQKit/Tests/EQCoreTests/Fixtures/paritet.json`). |
| `swift/EQKit/Tests` | Swift-tester: kjernen (`CoreTests`, også før/etter, målkurver og mikrofonkalibrering), samme svar som Python (`ParityTests`) og område per bånd (`FitLimitsTests`). Kjøres med `swift test` i CI. |
| `swift/EQKit` | Swift-pakke for appen: `EQCore` (kjerne + bilprofiler) og `RoomEQ` (stue). Kun Foundation. Kommandolinjeverktøyene er i Python. |
| `ios/` | SwiftUI-app for iPhone/iPad. Bilene først; stua under «Eksperimentelt». |
| `tools/` | Opptaksskript (Linux), sikkerhetssjekk, generering av Swift Playgrounds-versjon. |
| `docs/simulering.png` | Før/etter i simulert bil. |

## CarEQ – kom i gang på Linux

Se [BAZZITE.md](BAZZITE.md) for full veiledning (distrobox + PipeWire). Kort:

```bash
pip install numpy scipy matplotlib
python3 python/careq.py sweep sweep.wav                    # legg på USB-pinne, spill i bilen
python3 python/careq.py sweep left.wav --channel left      # for balansesjekk
python3 python/careq.py sweep right.wav --channel right
# Ta opp med UMIK-1 (48 kHz), f.eks. tools/opptak.sh pos1
python3 python/careq.py fit --car tesla-premium --cal 90deg.txt \
    --reference ref.wav --band sub.wav bass.wav lavmid.wav mid.wav hoymid.wav diskant.wav \
    --positions pos1.wav pos2.wav pos3.wav pos4.wav pos5.wav --plot resultat.png
# Før/etter: ta opp på nytt med de anbefalte verdiene innstilt, og legg til --after
python3 python/careq.py fit ... --after etter1.wav etter2.wav etter3.wav --plot for_etter.png
# Målkurve: standard (profilens), flat, litt-bass, eller en fil med «frekvens dB» per linje (f.eks. fra REW)
python3 python/careq.py fit ... --target flat
python3 python/careq.py fit ... --target min_kurve.txt
```
Telefonens egen mikrofon kan kalibreres mot UMIK-1: ta opp sweepen med UMIK-1 og med telefonen på samme
plass og med samme volum, og lag en kalibreringsfil for telefonen:
```bash
python3 python/careq.py mikkal --ref umik1.wav umik2.wav --cal 90deg.txt --test tlf1.wav tlf2.wav --out tlf_kal.txt
python3 python/careq.py fit ... --cal tlf_kal.txt     # opptak tatt med telefonen
```
Kalibreringsfila er personlig måledata – ikke legg den i repoet.

`--bass` og `--tilt` justerer en ferdig målkurve (f.eks. `--target flat --bass 2`), men kan ikke brukes
sammen med en egen kurve fra fil.
Opptaket kan startes når som helst før sporet; verktøyet finner sweepen selv.
Bruk UMIK-1-kalibreringsfilen for **90°** når mikrofonen peker mot taket.

## Måleprosedyre (bil)

1. Bilen parkert, stille omgivelser, klima av, dører lukket. Fast volum (ca. 70–80 dB i førersetet) – **ikke endre volumet underveis**.
2. Alle EQ-bånd på 0 (Tesla: ⟲ i Tone-menyen), balanse/fader midtstilt. Tesla: «Omsluttende lyd» på et
   fast trinn, **ikke Auto** (Auto endrer seg etter medietypen) – helst det trinnet du lytter med.
3. **Lær EQ-en:** mikrofonen fast ved nakkestøtten. Mål referanse (alt 0), deretter ett bånd om gangen på
   sin maks (Tesla: SUB +6, de andre +8).
4. **Posisjoner:** 5–8 målinger med flat EQ, mikrofonen spredt ca. ±15 cm rundt hodet, pekende mot taket.
5. **Før/etter:** still inn de anbefalte verdiene og mål 3 ganger til på de samme plassene, uten å endre
   volumet. Appen og `fit --after` viser kurven før (flat EQ), forventet og målt etter oppå hverandre,
   avviket fra målkurven før og etter, og avviket per oktav (63 Hz–8 kHz, + = for sterkt).
6. (Valgfritt) balanse: venstre/høyre-sweep, juster til forskjellen er under 1 dB.

**Glidebryterområder.** Hvert bånd kan ha sitt eget område. Tesla (sjekket i bilen): 6 bånd – SUB, BASS,
(lav mellomtone), MID, (høy mellomtone), DISK. SUB går fra −5,5 til +6 (under −5,5 står «Demp», som aldri
foreslås), de andre fra −8 til +8, i trinn på 0,5 (sjekket i bilen). Navnene på bånd 3 og 5 vises ikke i bilen, og
båndformene er gjetninger til de er målt. e-Golf (−9…+9, trinn 1) er fortsatt antatt – sjekk i bilen og
oppgi med `--range` (samme område for alle bånd) eller per bånd i appen.

## Appen (iPhone/iPad)

Mørkt «Cockpit»-tema med tre faner:

- **Måling:** bilen sett ovenfra med målepunktene rundt hodet, stegene og en stor måleknapp. Herfra åpnes
  **Anbefalt EQ** (kurve, glidebryterne slik de skal stå i bilen, valg av målkurve og før/etter)
  og balansemålingen. Glidebryterområder, kalibreringsfil, avspilling, eksport og eksperimentelt ligger
  under innstillingsknappen øverst til høyre.
- **Mikrofon:** velges øverst i Måling-fanen. «Automatisk» bruker UMIK-1 (USB) når den er tilkoblet og
  ellers telefonens egen mikrofon; en annen kan velges manuelt. Kalibreringsfila brukes bare med
  USB-mikrofonen.
- **Kalibrer telefonens mikrofon** (Innstillinger): mål 2–3 ganger med UMIK-1 på et fast sted, legg
  telefonens bunnmikrofon på samme sted og mål like mange ganger med den (samme volum). Forskjellen
  (glattet 1/6 oktav, 0 dB i snitt ved 200 Hz–2 kHz, begrenset til ±15 dB) lagres på telefonen og trekkes fra
  alle senere målinger med telefonens egen mikrofon. Uten kalibrering gir telefonen grovere svar, særlig i
  bass og diskant. Kalibreringen kan slettes og tas på nytt.
- **Nivåsjekk** (bølgeknappen ved mikrofonvelgeren): spiller sweepen i loop og viser nivået fra mikrofonen,
  så volumet kan stilles før måling. Grønt felt (−30 til −6 dBFS) er målet; under −50 dBFS er for svakt og
  nær 0 dBFS er overstyrt – de samme grensene som målingen sjekker.
- **Avbryt:** en sweep som pågår kan avbrytes; ingenting lagres fra den.
- **Målkurve** (i Anbefalt EQ): Standard (profilens bassløft og diskantfall), Flat, Litt bass (+3 dB,
  −0,5 dB/okt) eller Egen. Bassløft og diskantfall kan justeres fritt («Justert»). En egen kurve tegnes
  punkt for punkt (frekvens og dB, flat utenfor endepunktene) eller importeres fra en tekstfil med
  «frekvens dB» per linje, som en REW-målkurve. Valget lagres per bil og står i historikken.
- **Før og etter** (i Anbefalt EQ): mål 3 ganger med de anbefalte verdiene innstilt. Kurvene før, forventet
  og målt etter vises oppå hverandre, med avviket per oktav. Endres anbefalingen etterpå (ny målkurve eller
  nye målinger), varsler appen om at etter-målingene gjelder de gamle verdiene, og neste måling starter på nytt.
- **Lær bilens EQ:** referanse og ett bånd om gangen med mikrofonen i ro, med formen på hvert bånd.
  «Nullstill og lær på nytt» sletter referansen og båndmålingene (posisjonene rundt hodet beholdes).
- **Historikk:** tidligere måleøkter (avvik før/etter, anbefalte verdier og kurvene, også målt etter), «lær EQ-en» og
  romskanninger, med utviklingen i avvik over tid. Lagres lokalt i `historikk.json` i appens Dokumenter;
  sveip for å slette en oppføring.

Under oppsett kan min/maks settes per bånd, og trinnet felles. En lagret økt fra en eldre profil (f.eks.
Tesla med 5 bånd) byttes automatisk til gjeldende profil; båndmålingene må da tas på nytt, mens referanse
og posisjoner beholdes.

**Installer:** GitHub Actions bygger en usignert `CarEQ.ipa` ved hver endring (Actions → siste kjøring →
Artifacts → `CarEQ-ipa`). Installer med Sideloadly fra en Mac eller Windows-PC via kabel. Første gang:
slå på Utviklermodus (Innstillinger → Personvern og sikkerhet) og godkjenn Apple-ID-en under
Innstillinger → Generelt → VPN og enhetsadministrering. Med gratis Apple-ID må appen installeres på nytt
hver 7. dag.

**Bygg selv (Mac med ny nok Xcode):** `brew install xcodegen && cd ios && xcodegen && open CarEQ.xcodeproj`.

**Swift Playgrounds:** `python3 tools/make_single.py` lager én fil som kan limes inn i en ny app.
Merk: Swift Playground 4.7 på iPadOS 27 har en kjent feil («Prewarm failed … CurrentUser.txt») som
stopper apper med kamera/mikrofon – bruk .ipa-filen inntil Apple retter det.

Opptak (WAV) og romskanninger kan deles ut av appen under **Eksport** og analyseres med Python-verktøyet.

## RoomEQ – stua (eksperimentelt)

Slås på i appen under **Eksperimentelt → Stue (RoomEQ)**. På Linux: `python/roomeq.py`.

Profil `powernode2` bruker BluOS sine bass/diskant-kontroller (−6…+6 dB, trinn 0,5). Målkurven er slakere
enn i bil (+3 dB bass, −0,8 dB/okt), og ingenting under 45 Hz løftes (høyttalerne ruller av der uten
subwoofer). **Før du måler:** slå på *Tone Controls* i BluOS med bass og diskant på 0 – bryteren senker
nivået ca. 6 dB, så referansen må tas med den påslått. Powernode 2 har ikke AirPlay 2; spill sweepen over
Bluetooth eller fra USB/musikkbiblioteket.

```bash
python3 python/roomeq.py room --dims 6.0 4.2 2.5 --speaker-wall 0.6 --side-wall 0.9 --listener-wall 1.0
python3 python/roomeq.py compare --cal 90deg.txt \
    --setup "Vegg 0,25 m" a1.wav a2.wav a3.wav --setup "Vegg 0,6 m" b1.wav b2.wav b3.wav
python3 python/roomeq.py fit --cal 90deg.txt --reference ref.wav --band bass6.wav diskant6.wav \
    --positions a1.wav a2.wav a3.wav a4.wav a5.wav
python3 python/roomeq.py scan rom_siste.json            # romskanning eksportert fra appen
```
`compare` rangerer etter det EQ-en *ikke* kan rette: ujevn bass (45–300 Hz) og dype hakk.

**LiDAR-skanning** (iPhone/iPad Pro): Apples RoomPlan gir vegger, åpninger, dører, vinduer og møbler; på
plantegningen drar du høyttalerne (V, H) og lytteplassen (●) på plass. Knip for å zoome (opptil 15×), dra på tomt
område for å flytte utsnittet, eller bruk knappene (+, −, tilbakestill, fullskjerm) for nøyaktig plassering i store
rom. Har skanningen tatt feil av en vegg, trykker du på den for å bytte mellom heltrukken (vegg) og stiplet
(åpning); rettelsen lagres i skanne-JSON-en med «Bruk mål». Åpne løsninger håndteres: en retning
regnes som åpen når en åpning treffes først eller ingen vegg finnes innen 15 m; vegger lenger unna enn 4 m
gir ingen merkbar veggrefleks. Appen varsler om asymmetri (vegg på én side, åpent på den andre).

## Sikkerhet (offentlig repo)

- `tools/sjekk_sensitivt.py` stopper hemmeligheter, e-post, maskinstier, IP-adresser, serienumre,
  telefonnumre, VIN, lydopptak, romskanninger og PNG-metadata – i filer og i commit-meldinger.
  GitHubs anonyme noreply-adresser (`…@users.noreply.github.com`, f.eks. i merge-commits fra GitHub) er godkjent.
- Kjøres automatisk før hver push (`.githooks/pre-push`, aktiveres med `git config core.hooksPath .githooks`)
  og i GitHub Actions.
- Egne ord som aldri skal ut (navn, adresse …): legg dem i `.git/info/sensitive-ord`, én per linje.
  Fila ligger utenfor repoet.
- `.gitignore` holder opptak, kalibreringsfiler, romskanninger og app-pakker utenfor.

## Bygging i skyen

`.github/workflows/bygg.yml` kjører sikkerhetssjekken, alle Python-testene og bygger appen med Xcode på
macOS (med varsel om tunge Swift-uttrykk). Swift-testene i `swift/EQKit` kjøres på macOS før app-bygget.

Python og Swift er samme algoritme. `python/paritet.py` regner ut svaret for syntetiske inndata (sweep,
biquad, målkurve, glatting, kalibreringsfil, dekonvolusjon og ni tilpasninger for Tesla og e-Golf), og
`ParityTests` i Swift sjekker at appen gir det samme. Endres algoritmen med vilje: kjør
`python3 python/paritet.py --skriv`, og sørg for at begge språk blir grønne. `test_paritet.py` feiler hvis
fasiten er utdatert. Begge språk runder av «half to even» (som `round()` i Python), slik at
glatting på 1/48 oktav betyr ingen glatting i begge. Arbeidsreglene for endringer står i [CLAUDE.md](CLAUDE.md).
