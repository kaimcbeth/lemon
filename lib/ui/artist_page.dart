// A whole page for one artist, opened by double-clicking them in the Artists view:
// a big photo and their numbers, a row of their albums, and their songs underneath.
// (The song list itself is the same table as everywhere else, built in home.dart.)
import 'package:flutter/material.dart';

import '../library.dart';
import 'album_grid.dart';
import 'artist_photo.dart';
import 'widgets.dart';

/// The facts under an artist's name, e.g. "3 albums · 42 songs · 1 h 52 min · 310 plays".
String artistPageFacts(Album artist) {
  final secs = artist.tracks.fold<int>(0, (a, t) => a + t.durationMs) ~/ 1000;
  final h = secs ~/ 3600, m = (secs % 3600) ~/ 60;
  return [
    artistSummary(artist),
    if (secs > 0) h > 0 ? '$h h $m min' : '$m min',
    if (artist.plays > 0) '${artist.plays} play${artist.plays == 1 ? '' : 's'}',
  ].join(' · ');
}

/// The artist's albums for the row on their page: oldest first, undated ones after.
List<Album> artistPageAlbums(Album artist, RatingPrior prior) {
  final albums = groupAlbums(artist.tracks, AlbumSort.year, true, prior: prior);
  final dated = albums.where((a) => a.year.isNotEmpty).toList();
  return [...dated, ...albums.where((a) => a.year.isEmpty)];
}

class ArtistPage extends StatefulWidget {
  const ArtistPage({
    super.key,
    required this.artist,
    required this.albums,
    required this.selectedAlbum,
    required this.onSelectAlbum,
    required this.onPlayAlbum,
    required this.onAlbumMenu,
    required this.onBack,
    required this.onPlay,
    required this.onShuffle,
    required this.onPhotoMenu,
    required this.songs,
    this.newSince,
  });

  final Album artist;

  /// Their albums, in the order shown (see [artistPageAlbums]).
  final List<Album> albums;

  /// The album whose songs are listed, or null for all of them.
  final String? selectedAlbum;
  final ValueChanged<Album?> onSelectAlbum;
  final ValueChanged<Album> onPlayAlbum;
  final void Function(Album album, Offset position) onAlbumMenu;
  final VoidCallback onBack, onPlay, onShuffle;
  final ValueChanged<Offset> onPhotoMenu;

  /// The song table (and anything under it).
  final Widget songs;
  final int? newSince;

  @override
  State<ArtistPage> createState() => _ArtistPageState();
}

class _ArtistPageState extends State<ArtistPage> {
  final _albumScroll = ScrollController();
  DateTime _lastClick = DateTime(0);
  String? _lastClickKey;

  @override
  void dispose() {
    _albumScroll.dispose();
    super.dispose();
  }

  void _down(Album a, PointerDownEvent e) {
    if (isSecondaryClick(e)) {
      widget.onAlbumMenu(a, e.position);
      return;
    }
    final now = DateTime.now();
    if (_lastClickKey == a.key && now.difference(_lastClick) < const Duration(milliseconds: 400)) {
      _lastClickKey = null;
      widget.onPlayAlbum(a);
      return;
    }
    _lastClick = now;
    _lastClickKey = a.key;
    // Clicking the chosen album again goes back to all their songs.
    widget.onSelectAlbum(widget.selectedAlbum == a.key ? null : a);
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.artist;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _header(a),
      if (widget.albums.isNotEmpty) _albumRow(),
      const Divider(height: 1),
      _songsBar(),
      const Divider(height: 1),
      Expanded(child: widget.songs),
    ]);
  }

  Widget _header(Album a) {
    return LayoutBuilder(builder: (context, box) {
      final small = box.maxWidth < 640;
      final photo = small ? 96.0 : 150.0;
      return Container(
        key: const ValueKey('artist-page-header'),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF3A3726), Color(0xFF232325)],
          ),
        ),
        padding: const EdgeInsets.fromLTRB(10, 8, 20, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Tooltip(
            message: 'Back to Artists (Esc)',
            waitDuration: const Duration(milliseconds: 500),
            child: TextButton.icon(
              key: const ValueKey('artist-page-back'),
              onPressed: widget.onBack,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white70,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 28),
                textStyle: const TextStyle(fontSize: 12.5),
              ),
              icon: const Icon(Icons.chevron_left, size: 18),
              label: const Text('Artists'),
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(left: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              GestureDetector(
                onSecondaryTapDown: (d) => widget.onPhotoMenu(d.globalPosition),
                child: Container(
                  decoration: const BoxDecoration(shape: BoxShape.circle, boxShadow: [
                    BoxShadow(color: Colors.black54, blurRadius: 14, offset: Offset(0, 4)),
                  ]),
                  child: ArtistPhoto(artist: a.title, size: photo, coverPath: a.coverPath),
                ),
              ),
              SizedBox(width: small ? 16 : 26),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  const Text('ARTIST',
                      style: TextStyle(
                          fontSize: 11, letterSpacing: 1.5, fontWeight: FontWeight.w600, color: Colors.white54)),
                  const SizedBox(height: 4),
                  Text(a.title,
                      key: const ValueKey('artist-page-name'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: small ? 26 : 38, fontWeight: FontWeight.w800, height: 1.1)),
                  const SizedBox(height: 8),
                  Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 4, children: [
                    if (a.hasScore)
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.star_rounded, size: 16, color: kLemonColor),
                        const SizedBox(width: 3),
                        Text(a.score.toStringAsFixed(1),
                            key: const ValueKey('artist-page-score'),
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: kLemonColor)),
                      ]),
                    Text(artistPageFacts(a), style: const TextStyle(fontSize: 13, color: Colors.white60)),
                  ]),
                  const SizedBox(height: 14),
                  Row(children: [
                    FilledButton.icon(
                      onPressed: widget.onPlay,
                      icon: const Icon(Icons.play_arrow, size: 18),
                      label: const Text('Play'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: widget.onShuffle,
                      icon: const Icon(Icons.shuffle, size: 16),
                      label: const Text('Shuffle'),
                    ),
                    const SizedBox(width: 2),
                    Builder(
                      builder: (button) => IconButton(
                        tooltip: 'Artist photo',
                        icon: const Icon(Icons.more_horiz, size: 18),
                        onPressed: () {
                          final box = button.findRenderObject() as RenderBox;
                          widget.onPhotoMenu(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                        },
                      ),
                    ),
                  ]),
                ]),
              ),
            ]),
          ),
        ]),
      );
    });
  }

  static const _cover = 118.0;

  Widget _albumRow() {
    return Container(
      color: const Color(0xFF232325),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
          child: Text('Albums', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        ),
        SizedBox(
          height: _cover + 58,
          child: Scrollbar(
            controller: _albumScroll,
            child: ListView.separated(
              key: const ValueKey('artist-page-albums'),
              controller: _albumScroll,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: widget.albums.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (context, i) {
                final al = widget.albums[i];
                return Listener(
                  onPointerDown: (e) => _down(al, e),
                  child: AlbumTile(
                    key: ValueKey('artist-album-${al.key}'),
                    album: al,
                    size: _cover,
                    selected: al.key == widget.selectedAlbum,
                    isNew: widget.newSince != null && al.isNewSince(widget.newSince!),
                    rating: ratingBadge(al),
                    detail: al.year.isEmpty ? ' ' : al.year,
                    detailMuted: true,
                  ),
                );
              },
            ),
          ),
        ),
      ]),
    );
  }

  Widget _songsBar() {
    final sel = widget.albums.where((x) => x.key == widget.selectedAlbum).firstOrNull;
    final n = sel?.tracks.length ?? widget.artist.tracks.length;
    return Container(
      height: 32,
      color: const Color(0xFF262628),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(children: [
        Text(sel == null ? 'All songs' : sel.title,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
        const SizedBox(width: 8),
        Text('$n song${n == 1 ? '' : 's'}', style: const TextStyle(fontSize: 11.5, color: Colors.white38)),
        const Spacer(),
        if (sel != null)
          TextButton(
            key: const ValueKey('artist-page-all-songs'),
            onPressed: () => widget.onSelectAlbum(null),
            style: TextButton.styleFrom(minimumSize: const Size(0, 24), textStyle: const TextStyle(fontSize: 12)),
            child: const Text('Show all songs'),
          ),
      ]),
    );
  }
}
