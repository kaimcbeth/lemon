#!/usr/bin/env bash
# Stands in for yt-dlp in tests: answers like the real one for a few videos.
args="$*"
out=""; prev=""
for a in "$@"; do
  [ "$prev" = "-o" ] && out="$a"
  prev="$a"
done
case "$args" in
  *privatevid1*) echo "ERROR: [youtube] privatevid1: Private video. Sign in if you've been granted access to this video" >&2; exit 1 ;;
  *stuckvideo1*) sleep 30; exit 0 ;;
  *--flat-playlist*) printf 'aaaaaaaaaaa\nbbbbbbbbbbb\n'; exit 0 ;;
  *--load-info-json*)
    f="${out//%(ext)s/m4a}"
    head -c 3000 /dev/zero > "$f"
    echo "LEMON 1500 3000 NA"; echo "LEMON 3000 3000 NA"; exit 0 ;;
  *-J*)
    echo '{"id":"sZALWV6Af_A","title":"Velvet Harbor - Half Light (Official Video)","channel":"VelvetHarborVEVO","uploader":"VelvetHarborVEVO","ext":"m4a","filesize":3000}'
    exit 0 ;;
esac
echo "ERROR: unexpected arguments: $args" >&2; exit 2
