# 🍋 Lemon

A Swinsian-style music player for Mac, Windows and Android that downloads from Soulseek (or grabs MP3s from YouTube links), converts to 128 kbps MP3, and rates songs out of 10 (with half points).

## Get the app

Every change pushed to `main` is built automatically. Download the newest build from the **Releases** page ("Lemon (latest build)"):

- **Mac:** `Lemon-mac.zip`. Unzip it and drag Lemon into Applications. The first time you open it, right-click → Open (it isn't signed by Apple yet).
- **Android:** `Lemon-android.apk`
- **Windows:** `Lemon-windows-setup.exe`. If Windows says it protected your PC, click More info → Run anyway (it isn't signed yet).

## Ratings

Ratings are stored **inside each MP3**, in a custom ID3v2 field: `TXXX:RATING10`, for example `7.5`. They travel with the file. No standard star rating is written.

Keyboard: select a song, press `1`–`9` (`0` = 10), then `.` straight after for a half point. `-` clears the rating. `Space` plays the selected song (press again to pause). `Cmd+A` selects every song in the list (an album's songs in the album view).

Mouse: drag a song's rating up or down, or double-click it to clear. With several songs selected, hold Shift while you do it to rate them all.

Rating progress: a ring on each album cover fills as you rate its songs, and the album's score appears once more than half are rated. Singles (one or two songs, three songs when the release is named after one of them, or a name ending in "- Single" or "(Single)"; two and three song releases named "… EP" don't count) don't get an album score or a place in rankings; their songs keep their own ratings. Select an album and the line under its songs says where it ranks among all your scored albums; turn on **Show rank on album covers** in Settings to see that number in the bottom left of every scored album's cover too. The Rated meter at the bottom of the sidebar shows how much of the whole library is rated, with a celebration at 10%, 25%, 50%, 75%, 90% and 100%.

Albums: Cmd-click (Ctrl-click on Windows) a cover to select more than one album, Shift-click to select a run of them; the songs underneath are all of theirs.

## Undo

`Cmd+Z` (`Ctrl+Z` on Windows) takes back the last thing you did, and says what it undid; press it again to go further back (up to 100 steps, until Lemon closes). It covers ratings, song info, genres, MusicBrainz matches, artwork, artist photos, everything about playlists, and songs moved to the Trash, which come back with their plays and playlist places. While you're typing it undoes the typing instead. Adding music and downloads aren't undone.

## Dragging songs out (Mac)

Drag songs, album covers or the playing song out of Lemon's window and into Finder, or any app that takes files, to get copies of the files. The originals always stay in your music folder. With several songs or albums selected, all of them come along.

## Skins

Settings → Appearance switches between Lemon's dark look and **Frutiger Aero** (glass, sky and wet grass). Colours that differ between them live in `lib/ui/skin.dart`.

## Artwork

Drop a picture on an album's cover (in the grid or on its page), or right-click songs or albums → **Paste Artwork**, to make it their artwork. With songs selected, `Cmd+V` (`Ctrl+V` on Windows) does the same. A playlist's picture works the same way: drop on it, right-click → Paste, or `Cmd+V` with the playlist open and no songs selected. The Edit Info and Playlist Details boxes take drops, right-click → Paste and `Cmd+V` too. A picture can be a file, an image copied from a browser, or a copied image link.

## Genres

Right-click songs or albums → **Fetch Genres…** finds one genre per album and puts it on every song on that album. It uses MusicBrainz's voted genres first, fills gaps with Last.fm's top tags (only those on MusicBrainz's official genre list), and settles ties with Discogs styles. Last.fm and Discogs need a free key each, entered in Settings → Genres. Nothing is written until you press Apply.

## Build plan

1. Mac player: library, playback and ratings ← *in progress*
2. Soulseek search and download, 128 kbps conversion, folder sharing
3. Smart playlists, tag editing, duplicates, Swinsian import
4. QNAP sync service
5. Android app
