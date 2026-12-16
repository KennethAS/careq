# CarEQ på Bazzite (Linux)

Bilen (CarEQ, `python/careq.py`) er hovedsaken. Stua (RoomEQ, `python/roomeq.py`) er eksperimentell.

Bazzite er et «atomisk» system, så Python-pakkene legges i en distrobox. Opptak gjøres på verten med
PipeWire (`pw-record`), siden PipeWire eier lydkortene.

## Oppsett (én gang)

I en terminal (Konsole) på Bazzite:

```bash
git clone https://github.com/KennethAS/careq.git ~/careq
cd ~/careq
distrobox create -n careq -i registry.fedoraproject.org/fedora:latest
distrobox enter careq -- sudo dnf install -y python3-numpy python3-scipy python3-matplotlib
chmod +x tools/opptak.sh
```

Senere oppdateringer: `cd ~/careq && git pull`.

## Sjekk at alt virker (uten mikrofon, ca. 1 minutt)

```bash
cd ~/careq/python
distrobox enter careq -- python3 test_sim.py        # skal ende med «Alle tester OK»
distrobox enter careq -- python3 test_room.py       # «Alle stuetester OK»
distrobox enter careq -- python3 test_roomscan.py   # «Alle romskanningstester OK»
cd ~/careq
```

## Sjekk mikrofonen (ca. 1 minutt)

```bash
wpctl status                       # UMIK-1 skal stå under «Sources», med * foran (standard)
tools/opptak.sh mikrotest 5        # snakk eller klapp litt
pw-play opptak/mikrotest.wav       # hører du deg selv, virker opptaket
```
Mappen `opptak/` og kalibreringsfiler lastes aldri opp til GitHub (står i `.gitignore`).

Last ned kalibreringsfilen for din UMIK-1 fra miniDSP (oppgi serienummeret).
Bruk **90°-filen** når mikrofonen peker mot taket (slik prosedyren sier), 0°-filen bare når den peker rett mot høyttaleren.

Koble til UMIK-1 og velg den som standard inngang i Innstillinger → Lyd, med inngangsvolum 100 %.
Sjekk at den finnes: `wpctl status` (se under «Sources»).

## Lag målesignalene

```bash
distrobox enter careq -- python3 python/careq.py sweep sweep.wav
distrobox enter careq -- python3 python/careq.py sweep left.wav --channel left
distrobox enter careq -- python3 python/careq.py sweep right.wav --channel right
```
Legg dem på en USB-pinne (FAT32) for bilen eller Powernode-en.

## Bilen – CarEQ (hovedsak)

Bilen spiller fra USB-pinnen; start sporet når skriptet sier fra (eller rett før).

Før måling i Teslaen: trykk ⟲ i Tone-menyen så alle bånd står på 0, balanse/fader i midten, og sett
«Omsluttende lyd» på et fast trinn (ikke Auto – Auto endrer seg etter medietypen). Bruk samme trinn
som du lytter med til vanlig.

```bash
tools/opptak.sh tesla_ref            # alle bånd 0, mikrofon fast ved nakkestøtten
tools/opptak.sh tesla_sub            # SUB på maks (+6), resten 0
tools/opptak.sh tesla_bass           # BASS på maks (+8), resten 0 – osv. for alle 6 bånd
...
tools/opptak.sh tesla_pos1           # alt 0, 5–8 posisjoner rundt hodet
...
distrobox enter careq -- python3 python/careq.py fit --car tesla-premium --cal 90deg.txt \
    --reference opptak/tesla_ref.wav \
    --band opptak/tesla_sub.wav opptak/tesla_bass.wav opptak/tesla_lavmid.wav opptak/tesla_mid.wav \
           opptak/tesla_hoymid.wav opptak/tesla_diskant.wav \
    --positions opptak/tesla_pos*.wav --plot tesla.png
```
Teslaen har 6 bånd i denne rekkefølgen: SUB, BASS, (lav mellomtone), MID, (høy mellomtone), DISK.
Profilen kjenner områdene: SUB −5,5…+6 (under −5,5 er «Demp», som aldri foreslås), de andre −8…+8,
trinn 0,5. Hvert bånd måles på sin egen maks. Står et bånd på noe annet enn maks under båndmålingen,
oppgi verdien slik: `tesla_sub.wav@4`.

**Før/etter:** still inn verdiene som ble anbefalt, ta opp 3 posisjoner til (samme volum) og kjør `fit`
på nytt med `--after`. Da skrives avviket før og etter (målt og forventet) og en tabell per oktav, og
`--plot` tegner begge kurvene oppå hverandre:

```bash
tools/opptak.sh tesla_etter1         # anbefalt EQ innstilt, samme plasser som posisjonene
...
distrobox enter careq -- python3 python/careq.py fit --car tesla-premium --cal 90deg.txt \
    --reference opptak/tesla_ref.wav --band ... --positions opptak/tesla_pos*.wav \
    --after opptak/tesla_etter*.wav --plot tesla_for_etter.png
```

`--range MIN MAKS TRINN` setter samme område for alle bånd (overstyrer områdene i profilen). Bruk det for
e-Golf når du har sjekket bilen, f.eks. `--range -9 9 1`.

## Kalibrer telefonens mikrofon mot UMIK-1

For å kunne måle bare med telefonen senere: spill sweepen, ta opp med UMIK-1 på et fast sted og deretter
med telefonen (appens «Eksport» gir WAV-filene) med bunnmikrofonen på samme sted og samme volum.

```bash
distrobox enter careq -- python3 python/careq.py mikkal --cal 90deg.txt \
    --ref opptak/kal_umik1.wav opptak/kal_umik2.wav --test tlf_1.wav tlf_2.wav --out tlf_kal.txt
```
Bruk `--cal tlf_kal.txt` for opptak tatt med telefonen. Ikke legg kalibreringsfila i repoet.

## Stua – RoomEQ (eksperimentelt, Powernode 2)

PC-en kan spille sweepen selv over Bluetooth til Powernode-en mens den tar opp (`--play`),
eller du spiller filen fra USB-pinnen i BluOS-appen og bruker vanlig opptak.

```bash
# 0) Tone Controls PÅ i BluOS, bass og diskant 0. Fast volum.
# 1) Råd ut fra rommål
distrobox enter careq -- python3 python/roomeq.py room --dims 6.0 4.2 2.5 --speaker-wall 0.6 --side-wall 0.9 --listener-wall 1.0
# 2) Sammenlign plasseringer (3–5 punkter per oppsett)
tools/opptak.sh a1 15 --play sweep.wav ; tools/opptak.sh a2 15 --play sweep.wav ; tools/opptak.sh a3 15 --play sweep.wav
#    … flytt høyttalere/sofa …
tools/opptak.sh b1 15 --play sweep.wav ; tools/opptak.sh b2 15 --play sweep.wav ; tools/opptak.sh b3 15 --play sweep.wav
distrobox enter careq -- python3 python/roomeq.py compare --cal 90deg.txt \
    --setup "Oppsett A" opptak/a1.wav opptak/a2.wav opptak/a3.wav \
    --setup "Oppsett B" opptak/b1.wav opptak/b2.wav opptak/b3.wav
# 3) Lær tonekontrollene (mikrofonen helt i ro): ref = 0/0, bass = bass +6, diskant = diskant +6
tools/opptak.sh ref 15 --play sweep.wav
tools/opptak.sh bass6 15 --play sweep.wav      # bass på +6, diskant 0
tools/opptak.sh diskant6 15 --play sweep.wav   # bass 0, diskant +6
# 4) Beregn (bruk posisjonsopptakene fra beste oppsett)
distrobox enter careq -- python3 python/roomeq.py fit --cal 90deg.txt \
    --reference opptak/ref.wav --band opptak/bass6.wav opptak/diskant6.wav \
    --positions opptak/a1.wav opptak/a2.wav opptak/a3.wav --plot stue.png
```

### Romskanning fra appen

Del `rom_siste.json` fra appen (Eksport) til PC-en og kjør
`distrobox enter careq -- python3 python/roomeq.py scan rom_siste.json`.

## Feilsøking

- «Opptaket er for svakt»/rare kurver: sjekk at UMIK-1 faktisk er valgt (`wpctl status`, stjerne ved kilden).
- Overstyrt: skru ned volumet på høyttalerne, ikke inngangsvolumet.
- `pw-record` finnes ikke: `rpm-ostree install pipewire-utils` og omstart (sjelden nødvendig på Bazzite).
