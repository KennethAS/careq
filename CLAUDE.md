# Arbeidsregler for dette repoet

Repoet er offentlig, og koden skrives av Claude på vegne av eieren. Disse reglene gjelder alle endringer.

1. **Spør før du handler** når det dukker opp en problemstilling, et valg med flere rimelige løsninger,
   eller noe du er usikker på. Ikke gjett og gjennomfør.
2. **Ingenting sensitivt ut.** Kjør `python3 tools/sjekk_sensitivt.py` før hver commit; pre-push-kroken
   (`git config core.hooksPath .githooks`) kjører den igjen på filer og commit-meldinger. Er du i tvil om
   noe er sensitivt: spør eieren før det lastes opp. Ingen lydopptak, kalibreringsfiler, romskanninger,
   serienumre, lenker til private samtaler eller personopplysninger.
3. **Dokumentasjon i samme endring.** README.md (og BAZZITE.md ved endringer i Linux-flyten) oppdateres
   i samme commit som koden.
4. **Verifiser før eieren tester.** Etter en vesentlig endring, eller før eieren må gjøre noe: kjør
   testene lokalt, vent på grønt bygg i GitHub Actions, og gå gjennom at løsningen faktisk gjør det som er
   tiltenkt. Først da får eieren beskjed om å teste.
5. **Prioritering:** CarEQ (Tesla og e-Golf) først. RoomEQ (stua) er eksperimentelt og utvikles videre
   først når CarEQ er verifisert.
6. Python (`python/eqcore.py`) og Swift (`swift/EQKit`) er samme algoritme – endres de, endres begge.
