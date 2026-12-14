# CarEQ – målt EQ-innstilling for bil og stue (POC)

> **Laget med AI.** Hele prosjektet – kode, tester, dokumentasjon og byggeoppsett – er skrevet av
> Claude (Anthropic) i samtale med eieren av repoet, som har styrt arbeidet og testet på egne enheter.
> Det er et hobbyprosjekt og et proof of concept: algoritmene er testet i simulering, men målingene er
> ikke verifisert mot profesjonelle verktøy. Bruk på eget ansvar.

Måler bilens frekvensrespons med UMIK-1 og regner ut de beste verdiene for bilens
**innebygde** equalizer (Tesla: 5 bånd, e-Golf: bass/mellomtone/diskant).
Ingen inngrep i bilen, ingen innkjøp. Virker for alle lydkilder, også Teslas egen Spotify.

## Innhold

| Mappe | Hva |
|---|---|
| `python/careq.py` | Referanseimplementasjon + CLI (Linux/macOS). Kun numpy+scipy. **Testet.** |
| `python/test_sim.py` | Simulert bil: tester hele kjeden ende-til-ende. `python3 test_sim.py` |
| `python/roomscan.py` | Analyse av romskanning (JSON fra appen): avstander, åpne sider, stereotrekant, råd. |
| `python/test_roomscan.py` | Syntetisk åpen stue: tester romskanningsanalysen. |
| `python/test_room.py` | Simulert stue (Powernode 2): plassering + bass/diskant. `python3 test_room.py` |
| `swift/CarEQCore` | Samme algoritme i ren Swift (kun Foundation) – bygger på iOS og Linux. Bygges i GitHub Actions. |
| `ios/` | SwiftUI-app for iPhone/iPad (UMIK-1 i USB-C, LiDAR-skanning). Bygges i GitHub Actions; ikke testet på enhet ennå. |
| `docs/simulering.png` | Før/etter i simulert bil |

## Sikkerhet (offentlig repo)

- `tools/sjekk_sensitivt.py` stopper hemmeligheter, e-post, maskinstier, IP-adresser, serienumre,
  telefonnumre, VIN, lydopptak, romskanninger og PNG-metadata – i filer og i commit-meldinger.
- Kjøres automatisk før hver push (`.githooks/pre-push`, aktiveres med `git config core.hooksPath .githooks`)
  og i GitHub Actions.
- Egne ord som aldri skal ut (navn, adresse …): legg dem i `.git/info/sensitive-ord`, én per linje.
  Fila ligger utenfor repoet.
- `.gitignore` holder opptak, kalibreringsfiler, romskanninger og app-pakker utenfor.

## Bygging i skyen

GitHub Actions (`.github/workflows/bygg.yml`) kjører sjekken, Python-testene og bygger en usignert
`CarEQ.ipa` på macOS. Last den ned fra byggets «Artifacts» og installer med Sideloadly.

## Teste nå

- **iPad (Swift Playgrounds):** `build/CarEQ.swiftpm` – se `build/LESMEG_iPad.txt`. Lages på nytt med `python3 tools/make_swiftpm.py` etter endringer i Swift-koden.
- **Bazzite/Linux:** se [BAZZITE.md](BAZZITE.md) (distrobox + `tools/opptak.sh`).
- **Kalibreringsfil:** bruk UMIK-1-filen for **90°** når mikrofonen peker mot taket.

## Kom i gang – Linux (nå)

```bash
pip install numpy scipy matplotlib
python3 python/careq.py sweep sweep.wav                    # legg på USB-pinne, spill i bilen
python3 python/careq.py sweep left.wav --channel left      # for balansesjekk
python3 python/careq.py sweep right.wav --channel right
# Ta opp med UMIK-1 på laptop, 48 kHz, f.eks.:
arecord -D plughw:CARD=U18dB -f S24_3LE -r 48000 -c 2 -d 15 pos1.wav
python3 python/careq.py fit --car tesla-premium --cal 7xxxxxx.txt \
    --reference ref.wav --band bass.wav lowmid.wav mid.wav highmid.wav treble.wav \
    --positions pos1.wav pos2.wav pos3.wav pos4.wav pos5.wav --plot resultat.png
```
Opptaket kan startes når som helst før sporet; appen finner sweepen selv.

## Kom i gang – iPhone

```bash
brew install xcodegen
cd ios && xcodegen && open CarEQ.xcodeproj
```
Velg ditt Apple-team under Signing, koble til iPhonen og kjør. Gratis Apple-ID holder
(appen må da signeres på nytt hver 7. dag). Opptakene lagres som WAV i Filer-appen
(På min iPhone → CarEQ → opptak), så de kan analyseres på nytt med Python-verktøyet.

## Stue: Bluesound Powernode 2

Profil `powernode2` bruker BluOS sine bass/diskant-kontroller (-6 til +6 dB, trinn 0,5).
Målkurven er slakere enn i bil (+3 dB bass, -0,8 dB/okt), og ingenting under 45 Hz løftes
(høyttalerne ruller av der uten subwoofer).

**Før du måler:** slå på *Tone Controls* i BluOS med bass og diskant på 0. Bryteren senker nivået
ca. 6 dB og kan endre grunnkurven, så referansen må tas med den påslått.
Spill sweepen via Bluetooth fra iPhonen til Powernode-en, eller legg `sweep.wav` på en USB-pinne i Powernode-en.

```bash
# 1) Startråd ut fra rommål (lengde bredde høyde) og avstander
python3 python/careq.py room --dims 6.0 4.2 2.5 --speaker-wall 0.6 --side-wall 0.9 --listener-wall 1.0
# 2) Sammenlign plasseringer: 3–5 opptak rundt hodet per oppsett, bass/diskant på 0
python3 python/careq.py compare --cal cal.txt \
    --setup "Vegg 0,25 m" a1.wav a2.wav a3.wav \
    --setup "Vegg 0,6 m"  b1.wav b2.wav b3.wav
# 3) Beste oppsett: lær tonekontrollene og beregn innstillinger
python3 python/careq.py fit --car powernode2 --cal cal.txt --reference ref.wav \
    --band bass6.wav diskant6.wav --positions a1.wav a2.wav a3.wav a4.wav a5.wav
```
`compare` rangerer etter det EQ-en *ikke* kan rette: ujevn bass (45–300 Hz) og dype hakk.
I appen finnes det samme under «Plassering» når profilen «Stue: Bluesound Powernode 2» er valgt.

### Romskanning med LiDAR (iPhone Pro)

Under «Plassering» i stueprofilen: **Skann rommet** bruker Apples RoomPlan og gir vegger, åpninger,
dører, vinduer og møbler. Deretter åpnes en plantegning der du drar **V**, **H** (høyttalerne) og
**●** (hodet ditt) på plass. Appen regner ut avstand til vegg bak og ved siden, rommål gjennom
lytteplassen, stereotrekanten og gir råd. **Bruk mål** fyller inn feltene i stueprofilen.

Åpne løsninger: en retning regnes som *åpen* når strålen fra høyttaleren/lytteren treffer en åpning
(eller åpen dør) først, eller ingen vegg innen 15 m. Vegger lenger unna enn 4 m regnes som «langt unna»
(veggrefleksen havner under 21 Hz). Åpne retninger gir ingen rom-modus og ingen veggrefleks, og appen
varsler om asymmetri (vegg på én side, åpent på den andre). Ta med hele det åpne området når du skanner.

Skanningen lagres også som `rom_*.json` i Filer-appen og kan analyseres på Linux:
```bash
python3 python/roomscan.py rom_siste.json                 # bruker markørene fra appen
python3 python/roomscan.py rom.json --listener 2.1 3.0    # prøv en annen lytteplass
```

## Måleprosedyre (kort)

1. Bilen parkert, stille omgivelser, klima av, dører lukket. Volum fast (ca. 70–80 dB i førersetet) – **ikke endre volumet underveis**.
2. Alle EQ-bånd på 0, balanse/fader midtstilt, surround/immersive av.
3. **Lær EQ-en:** mikrofonen fast ved hodestøtten. Mål referanse (alt 0), deretter ett bånd om gangen på maks.
4. **Posisjoner:** 5–8 målinger med flat EQ, mikrofonen spredt ca. ±15 cm rundt hodet, pekende mot taket.
5. Les av anbefalte verdier, still dem inn i bilen, mål 3 ganger til for å verifisere.
6. (Valgfritt) balanse: venstre/høyre-sweep, juster balansen til forskjellen er under 1 dB.
