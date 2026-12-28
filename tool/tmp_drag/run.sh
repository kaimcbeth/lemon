#!/bin/bash
cd "$(dirname "$0")/../.."
exec 3>&1 >/tmp/log 2>&1
D=/tmp/drive; swiftc -o $D tool/tmp_drag/drive.swift || true
mkdir -p /tmp/lemon-demo /tmp/out; for i in $(seq 1 80); do echo "song $i" > /tmp/lemon-demo/$i.mp3; done
APP=$(ls -d build/macos/Build/Products/Debug/*.app | head -1); BIN="$APP/Contents/MacOS/$(ls "$APP/Contents/MacOS" | grep -v dylib | head -1)"
bounds() { osascript -e "tell application \"Finder\" to set bounds of front Finder window to {$1}"; sleep 1; }
lemon() { osascript -e 'tell application "System Events" to tell process "Lemon"' -e 'set position of window 1 to {0, 30}' -e 'set size of window 1 to {700, 700}' -e 'get {position, size} of window 1' -e 'end tell'; }
start() { LEMON_DEMO=$1 "$BIN" & sleep 12; lemon; open /tmp/out; sleep 3; osascript -e 'tell application "Finder" to activate'; bounds "$2"; }
state() { echo "== $1: out=[$(ls /tmp/out | tr '\n' ' ')] originals=$(ls /tmp/lemon-demo | wc -l) playlists=[$(sqlite3 "$DB" 'select p.name,count(t.track_id) from playlists p left join playlist_tracks t on t.playlist_id=p.id group by p.id' | tr '\n' ' ')]"; }
pic() { sips -s format jpeg -s formatOptions 35 -Z 900 "$1" --out /tmp/$2.jpg >/dev/null; }
defaults write com.kaimcbeth.lemon SUEnableAutomaticChecks -bool false; defaults write com.kaimcbeth.lemon SUHasLaunchedBefore -bool true
system_profiler SPDisplaysDataType | grep -i resol
start playlist "710,100,1015,500"; pic /tmp/ocr.png x
DB=$(find ~/Library -name lemon.db 2>/dev/null | head -1); echo "db $DB"
S=$($D find "Wildflower"); P=$($D find "Rainy"); echo "song $S playlist $P"; pic /tmp/ocr.png start
state before
$D drag $S 960 400; state "song to Finder"; pic /tmp/way0.png song
$D drag $S 960 400 $P; state "out and back onto playlist (want Rainy +1)"; pic /tmp/way1.png back
$D drag $S 960 400 $P esc; state "Escape over playlist (want no change)"
rm -f /tmp/out/*; set -- $P
bounds "$(($1-60)),$(($2-90)),$(($1+430)),$(($2+170))"; osascript -e 'tell application "Finder" to activate'; sleep 1; $D find Rainy
$D drag $S $(($1+350)) $(($2+90)); state "Finder in front of Lemon, over it (want 1 file, no playlist change)"; pic /tmp/way0.png front
rm -f /tmp/out/*; pkill -f "$BIN"; sleep 2
start albums "710,100,1015,500"
A=$($D find "Golden Hour"); echo "album $A"
$D drag $A 960 400; state "album to Finder (want 7)"; pic /tmp/way0.png album
$D find "Golden" ; pic /tmp/ocr.png end
pkill -f "$BIN"
exec 1>&3 2>&3
m=$(grep -E "==|song|album|find|rror|, " /tmp/log | tail -c 4000); m="${m//'%'/%25}"; m="${m//$'\n'/%0A}"; echo "::notice title=log::$m"
for i in start song back front album end; do base64 -i /tmp/$i.jpg | tr -d '\n' > /tmp/b64; echo "::notice title=pic::$i $(gh api repos/$GITHUB_REPOSITORY/git/blobs -f encoding=base64 -F content=@/tmp/b64 --jq .sha)"; done
