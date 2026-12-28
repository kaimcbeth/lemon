#!/bin/bash
cd "$(dirname "$0")/../.."
exec 3>&1 >/tmp/log 2>&1
D=/tmp/drive; swiftc -o $D tool/tmp_drag/drive.swift || true
mkdir -p /tmp/lemon-demo /tmp/out; for i in $(seq 1 80); do echo "song $i" > /tmp/lemon-demo/$i.mp3; done
APP=$(ls -d build/macos/Build/Products/Debug/*.app | head -1); BIN="$APP/Contents/MacOS/$(ls "$APP/Contents/MacOS" | grep -v dylib | head -1)"
bounds() { osascript -e "tell application \"Finder\" to set bounds of front Finder window to {$1}"; sleep 1; }
start() { LEMON_DEMO=$1 "$BIN" & sleep 12; open /tmp/out; sleep 3; osascript -e 'tell application "Finder" to activate'; bounds "$2"; }
state() { echo "== $1: out=[$(ls /tmp/out | tr '\n' ' ')] originals=$(ls /tmp/lemon-demo | wc -l) playlists=[$(sqlite3 "$DB" 'select p.name,count(t.track_id) from playlists p left join playlist_tracks t on t.playlist_id=p.id group by p.id' | tr '\n' ' ')]"; }
pic() { sips -s format jpeg -s formatOptions 35 -Z 900 "$1" --out /tmp/$2.jpg >/dev/null; }
system_profiler SPDisplaysDataType | grep -i resol
start playlist "620,430,1010,720"; pic /tmp/ocr.png x
DB=$(find ~/Library -name lemon.db 2>/dev/null | head -1); echo "db $DB"
S=$($D find "Wildflower"); P=$($D find "Rainy"); echo "song $S playlist $P"; pic /tmp/ocr.png start
state before
$D drag $S 800 640; state "song to Finder"; pic /tmp/way0.png song
$D drag $S 800 640 $P; state "out and back onto playlist (want Rainy +1)"; pic /tmp/way1.png back
$D drag $S 800 640 $P esc; state "Escape over playlist (want no change)"
rm -f /tmp/out/*; set -- $P
bounds "$(($1-60)),$(($2-90)),$(($1+330)),$(($2+200))"
$D drag $S $(($1+100)) $(($2+60)) $1 $2; state "Finder in front of playlist (want 1 file, no playlist change)"; pic /tmp/way1.png front
rm -f /tmp/out/*; pkill -f "$BIN"; sleep 2
start albums "620,430,1010,720"
A=$($D find "Golden Hour"); echo "album $A"
$D drag $A 800 640; state "album to Finder (want 7)"; pic /tmp/way0.png album
$D find "Golden" ; pic /tmp/ocr.png end
pkill -f "$BIN"
exec 1>&3 2>&3
m=$(tail -c 20000 /tmp/log); m="${m//'%'/%25}"; m="${m//$'\n'/%0A}"; echo "::notice title=log::$m"
k=0; for i in start song back front album end; do base64 -i /tmp/$i.jpg | tr -d '\n' | fold -w 40000 | { j=0; while read -r l || [ -n "$l" ]; do t=notice; [ $i = front -o $i = album -o $i = end ] && t=warning; echo "::$t title=$i-$j::$l"; j=$((j+1)); done; }; done
