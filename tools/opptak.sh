#!/usr/bin/env bash
# Tar opp én måling med UMIK-1 via PipeWire (Bazzite/Fedora). Kjøres på verten, ikke i distrobox.
#
#   tools/opptak.sh NAVN [SEKUNDER] [--play FIL.wav]
#
# Eksempler:
#   tools/opptak.sh pos1                       # 15 s – start sweep-sporet i bilen/Powernode selv
#   tools/opptak.sh stue_a1 15 --play sweep.wav   # spiller sweepen fra PC-en samtidig (f.eks. Bluetooth til Powernode)
#
# Velg UMIK-1 som standard inngang (Innstillinger → Lyd), inngangsvolum 100 %, og ikke endre det underveis.
# Alternativt: CAREQ_TARGET=<id fra «wpctl status»> tools/opptak.sh ...
set -euo pipefail

name="${1:?Bruk: opptak.sh NAVN [SEKUNDER] [--play FIL.wav]}"
secs="15"
play=""
shift
while [[ $# -gt 0 ]]; do
  case "$1" in
    --play) play="${2:?--play trenger en fil}"; shift 2 ;;
    *) secs="$1"; shift ;;
  esac
done

mkdir -p opptak
out="opptak/${name}.wav"
target=()
[[ -n "${CAREQ_TARGET:-}" ]] && target=(--target "$CAREQ_TARGET")

echo "Tar opp ${secs} s til ${out} …"
pw-record "${target[@]}" --rate 48000 --channels 1 --format s24 "$out" &
rec=$!
sleep 0.5
if [[ -n "$play" ]]; then
  pw-play "$play" &
else
  echo ">>> Start sweep-sporet nå."
fi
sleep "$secs"
kill -INT "$rec" 2>/dev/null || true
wait "$rec" 2>/dev/null || true
echo "Ferdig: ${out}"
