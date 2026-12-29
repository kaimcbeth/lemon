// A whole page for one artist, album or genre. Opened by double-clicking an artist in the Artists view, a genre in
// the Genres view, an album in an artist's or genre's row of albums, or an artist, album or genre name in any song list.
// The top has a big picture and the numbers; artists and genres then get a row of their albums; the songs go
// underneath. (The song list itself is the same table as everywhere else, built in home.dart.)
import 'package:flutter/material.dart';

import '../id3.dart';
import '../library.dart';
import 'album_grid.dart';
import 'art_drop.dart';
import 'artist_photo.dart';
import 'track_drag.dart';
import 'widgets.dart';
import 'skin.dart';

/// What a page is about.
enum PageKind {
  artist('ARTIST'),
  album('ALBUM'),
  genre('GENRE');

  const PageKind(this.label);

  /// The small word above the name.
  final String label;
}

String _plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

String _duration(List<Track> tracks) {
  final secs = tracks.fold<int>(0, (a, t) => a + t.durationMs) ~/ 1000;
  if (secs <= 0) return '';
  final h = secs ~/ 3600, m = (secs % 3600) ~/ 60;
  return h > 0 ? '$h h $m min' : '$m min';
}

String _facts(Album a, List<String> counts) => [
      ...counts,
      if (_duration(a.tracks) case final d when d.isNotEmpty) d,
      if (a.plays > 0) _plural(a.plays, 'play'),
    ].join(' · ');

/// The facts under an artist's name, e.g. "3 albums · 42 songs · 1 h 52 min · 310 plays".
String artistPageFacts(Album artist) => _facts(artist, [artistSummary(artist)]);

/// The facts under an album's name, e.g. "2004 · 11 songs · 35 min · 12 plays".
String albumPageFacts(Album album) =>
    _facts(album, [if (album.year.isNotEmpty) album.year, _plural(album.tracks.length, 'song')]);

/// The facts under a genre's name, e.g. "12 artists · 30 albums · 410 songs · 26 h 3 min".
String genrePageFacts(Album genre) => _facts(genre, [
      _plural(genre.artistCount, 'artist'),
      _plural(genre.albumCount, 'album'),
      _plural(genre.tracks.length, 'song'),
    ]);

/// The artist's albums for the row on their page: oldest first, undated ones after.
List<Album> artistPageAlbums(Album artist, RatingPrior prior, {Set<String>? singles}) {
  final albums = groupAlbums(artist.tracks, AlbumSort.year, true, prior: prior, singles: singles);
  final dated = albums.where((a) => a.year.isNotEmpty).toList();
  return [...dated, ...albums.where((a) => a.year.isEmpty)];
}

/// A genre's albums for the row on its page: by artist, then oldest first.
List<Album> genrePageAlbums(Album genre, RatingPrior prior, {Set<String>? singles}) {
  final albums = groupAlbums(genre.tracks, AlbumSort.artist, true, prior: prior, singles: singles);
  albums.sort((a, b) {
    final c = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
    if (c != 0) return c;
    if (a.year.isEmpty != b.year.isEmpty) return a.year.isEmpty ? 1 : -1;
    return a.year.compareTo(b.year);
  });
  return albums;
}

class CollectionPage extends StatefulWidget {
  const CollectionPage({
    super.key,
    required this.kind,
    required this.collection,
    this.albums = const [],
    this.selectedAlbum,
    this.onSelectAlbum,
    this.onOpenAlbum,
    this.onAlbumMenu,
    required this.onBack,
    this.backLabel = 'Back',
    required this.onPlay,
    required this.onShuffle,
    this.onMenu,
    this.menuTooltip = 'More',
    this.onOpenArtist,
    this.onArt,
    required this.songs,
    this.newSince,
    this.ranks = const {},
    this.minRating,
    this.onMinRating,
  });

  final PageKind kind;

  /// Every song on the page, grouped: the artist, the album or the genre.
  final Album collection;

  /// The row of albums (artists and genres), in the order shown. Empty: no row.
  final List<Album> albums;

  /// The album whose songs are listed, or null for all of them.
  final String? selectedAlbum;
  final ValueChanged<Album?>? onSelectAlbum;
  /// Double-click on an album in the row: opens the album's own page.
  final ValueChanged<Album>? onOpenAlbum;
  final void Function(Album album, Offset position)? onAlbumMenu;

  /// Back to where the page was opened from; [backLabel] names that place.
  final VoidCallback onBack;
  final String backLabel;
  final VoidCallback onPlay, onShuffle;

  /// The "…" button and a right-click on the picture (an artist's photo menu, an album's or genre's menu).
  final ValueChanged<Offset>? onMenu;
  final String menuTooltip;

  /// On an album's page: open its artist's page (their name under the title).
  final VoidCallback? onOpenArtist;

  /// On an album's page: a picture dropped on the cover becomes the album's artwork.
  final ValueChanged<PickedArt>? onArt;

  /// The song table (and anything under it).
  final Widget songs;
  final int? newSince;

  /// Each album's rank by key, shown on the covers in the row of albums. Empty: no ranks.
  final Map<String, int> ranks;

  /// The quick filter over the songs (artists and genres): only songs rated at least this, or null for all of them.
  final double? minRating;
  final ValueChanged<double?>? onMinRating;

  @override
  State<CollectionPage> createState() => _CollectionPageState();
}

class _CollectionPageState extends State<CollectionPage> {
  final _albumScroll = ScrollController();
  DateTime _lastClick = DateTime(0);
  String? _lastClickKey;

  String get _prefix => widget.kind.name;

  @override
  void dispose() {
    _albumScroll.dispose();
    super.dispose();
  }

  void _down(Album a, PointerDownEvent e) {
    if (isSecondaryClick(e)) {
      widget.onAlbumMenu?.call(a, e.position);
      return;
    }
    final now = DateTime.now();
    if (_lastClickKey == a.key && now.difference(_lastClick) < const Duration(milliseconds: 400)) {
      _lastClickKey = null;
      widget.onOpenAlbum?.call(a);
      return;
    }
    _lastClick = now;
    _lastClickKey = a.key;
    // Clicking the chosen album again goes back to all the songs.
    widget.onSelectAlbum?.call(widget.selectedAlbum == a.key ? null : a);
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.albums.isNotEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _header(widget.collection),
      if (rows) _albumRow(),
      const Divider(height: 1),
      if (rows) ...[_songsBar(), const Divider(height: 1)],
      Expanded(child: widget.songs),
    ]);
  }

  Widget _picture(Album a, double size) => switch (widget.kind) {
        PageKind.artist => Container(
            decoration: const BoxDecoration(shape: BoxShape.circle, boxShadow: [
              BoxShadow(color: Colors.black54, blurRadius: 14, offset: Offset(0, 4)),
            ]),
            child: ArtistPhoto(artist: a.title, size: size, coverPath: a.coverPath),
          ),
        PageKind.album => Container(
            decoration: const BoxDecoration(boxShadow: [
              BoxShadow(color: Colors.black54, blurRadius: 14, offset: Offset(0, 4)),
            ]),
            child: widget.onArt == null
                ? ArtworkThumb(path: a.coverPath, size: size, radius: 4)
                : ArtDropZone(
                    onArt: widget.onArt!,
                    contextMenu: false, // The album's own menu has Paste Artwork.
                    radius: 4,
                    child: ArtworkThumb(path: a.coverPath, size: size, radius: 4),
                  ),
          ),
        PageKind.genre => Container(
            decoration: const BoxDecoration(boxShadow: [
              BoxShadow(color: Colors.black54, blurRadius: 14, offset: Offset(0, 4)),
            ]),
            child: CoverMosaic(album: a, size: size, radius: 4),
          ),
      };

  String get _factsLine => switch (widget.kind) {
        PageKind.artist => artistPageFacts(widget.collection),
        PageKind.album => albumPageFacts(widget.collection),
        PageKind.genre => genrePageFacts(widget.collection),
      };

  Widget _header(Album a) {
    return LayoutBuilder(builder: (context, box) {
      final small = box.maxWidth < 640;
      final photo = small ? 96.0 : 150.0;
      return Container(
        key: ValueKey('$_prefix-page-header'),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: Skin.pageHeader,
          ),
        ),
        padding: const EdgeInsets.fromLTRB(10, 8, 20, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Tooltip(
            message: 'Back to ${widget.backLabel} (Esc)',
            waitDuration: const Duration(milliseconds: 500),
            child: TextButton.icon(
              key: ValueKey('$_prefix-page-back'),
              onPressed: widget.onBack,
              style: TextButton.styleFrom(
                foregroundColor: Skin.white70,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 28),
                textStyle: const TextStyle(fontSize: 12.5),
              ),
              icon: const Icon(Icons.chevron_left, size: 18),
              label: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: Text(widget.backLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(left: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              GestureDetector(
                onSecondaryTapDown: widget.onMenu == null ? null : (d) => widget.onMenu!(d.globalPosition),
                child: _picture(a, photo),
              ),
              SizedBox(width: small ? 16 : 26),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(widget.kind.label,
                      style: TextStyle(
                          fontSize: 11, letterSpacing: 1.5, fontWeight: FontWeight.w600, color: Skin.white54)),
                  const SizedBox(height: 4),
                  Text(a.title,
                      key: ValueKey('$_prefix-page-name'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: small ? 26 : 38, fontWeight: FontWeight.w800, height: 1.1)),
                  if (widget.kind == PageKind.album) ...[
                    const SizedBox(height: 4),
                    _ArtistLink(name: a.artist, onTap: widget.onOpenArtist),
                  ],
                  const SizedBox(height: 8),
                  Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 4, children: [
                    if (a.hasScore)
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.star_rounded, size: 16, color: Skin.accent),
                        const SizedBox(width: 3),
                        Text(a.score.toStringAsFixed(1),
                            key: ValueKey('$_prefix-page-score'),
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Skin.accent)),
                      ]),
                    Text(_factsLine, style: TextStyle(fontSize: 13, color: Skin.white60)),
                    if (a.tracks.isNotEmpty)
                      Row(key: ValueKey('$_prefix-page-completion'), mainAxisSize: MainAxisSize.min, children: [
                        RatingCompletionBar(album: a, width: 90, height: 4),
                        const SizedBox(width: 6),
                        Text('${a.ratedCount * 100 ~/ a.tracks.length}% rated',
                            style: TextStyle(fontSize: 12, color: Skin.white54)),
                      ]),
                  ]),
                  const SizedBox(height: 14),
                  Row(children: [
                    FilledButton.icon(
                      key: ValueKey('$_prefix-page-play'),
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
                    if (widget.onMenu != null) ...[
                      const SizedBox(width: 2),
                      Builder(
                        builder: (button) => IconButton(
                          tooltip: widget.menuTooltip,
                          icon: const Icon(Icons.more_horiz, size: 18),
                          onPressed: () {
                            final box = button.findRenderObject() as RenderBox;
                            widget.onMenu!(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                          },
                        ),
                      ),
                    ],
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
    final genre = widget.kind == PageKind.genre;
    return Container(
      color: Skin.strip(const Color(0xFF232325)),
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
              key: ValueKey('$_prefix-page-albums'),
              controller: _albumScroll,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: widget.albums.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (context, i) {
                final al = widget.albums[i];
                // Drag a cover onto a playlist to add the album's songs.
                return TrackDraggable(
                  tracks: () => al.tracks,
                  child: Listener(
                  onPointerDown: (e) => _down(al, e),
                  child: AlbumTile(
                    key: ValueKey('$_prefix-album-${al.key}'),
                    album: al,
                    size: _cover,
                    selected: al.key == widget.selectedAlbum,
                    isNew: widget.newSince != null && al.isNewSince(widget.newSince!),
                    rating: ratingBadge(al),
                    rank: widget.ranks[al.key],
                    // On a genre's page the albums are by many artists, so say whose each one is.
                    detail: genre ? al.artist : (al.year.isEmpty ? ' ' : al.year),
                    detailMuted: true,
                  ),
                ));
              },
            ),
          ),
        ),
      ]),
    );
  }

  Widget _songsBar() {
    final sel = widget.albums.where((x) => x.key == widget.selectedAlbum).firstOrNull;
    final songs = sel?.tracks ?? widget.collection.tracks;
    final min = widget.minRating;
    final n = songs.length;
    final shown = min == null ? n : songs.where((t) => passesMinRating(t, min)).length;
    return Container(
      height: 36,
      color: Skin.strip(const Color(0xFF262628)),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(children: [
        // The name and count take the room on the left; the quick filter keeps to the far right.
        Expanded(
          child: Row(children: [
            Flexible(
              child: Text(sel == null ? 'All songs' : sel.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 8),
            Text(min == null ? _plural(n, 'song') : '$shown of ${_plural(n, 'song')}',
                key: ValueKey('$_prefix-page-song-count'),
                style: TextStyle(fontSize: 11.5, color: Skin.white38)),
            if (sel != null) ...[
              const SizedBox(width: 6),
              TextButton(
                key: ValueKey('$_prefix-page-all-songs'),
                onPressed: () => widget.onSelectAlbum?.call(null),
                style: TextButton.styleFrom(minimumSize: const Size(0, 24), textStyle: const TextStyle(fontSize: 12)),
                child: const Text('Show all songs'),
              ),
            ],
          ]),
        ),
        if (widget.onMinRating != null)
          RatingQuickFilter(keyPrefix: _prefix, value: min, onChanged: widget.onMinRating!),
      ]),
    );
  }
}

/// The artist under an album's name: click it to go to their page.
class _ArtistLink extends StatefulWidget {
  const _ArtistLink({required this.name, this.onTap});
  final String name;
  final VoidCallback? onTap;

  @override
  State<_ArtistLink> createState() => _ArtistLinkState();
}

class _ArtistLinkState extends State<_ArtistLink> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: widget.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        key: const ValueKey('album-page-artist'),
        onTap: widget.onTap,
        child: Text(widget.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: _hover && widget.onTap != null ? Skin.accent : Colors.white,
              decoration: _hover && widget.onTap != null ? TextDecoration.underline : null,
              decorationColor: Skin.accent,
            )),
      ),
    );
  }
}

/// The ratings the quick filter offers, lowest first.
const kQuickFilterRatings = [7.5, 8.0, 9.0];

/// Whether [t] stays in a list filtered to songs rated [min] or higher. Unrated songs never do.
bool passesMinRating(Track t, double min) => (t.rating ?? -1) >= min;

/// A small segmented switch over a page's songs: All, 7.5+, 8+ or 9+. Click the chosen one again to go back to All.
class RatingQuickFilter extends StatelessWidget {
  const RatingQuickFilter({super.key, required this.value, required this.onChanged, this.keyPrefix = 'page'});

  /// The lowest rating shown, or null for every song.
  final double? value;
  final ValueChanged<double?> onChanged;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    Widget segment(double? r) {
      final on = r == value;
      final label = r == null ? 'All' : '${formatRating(r)}+';
      return Tooltip(
        message: r == null ? 'Show every song' : 'Show only songs rated ${formatRating(r)} or higher',
        waitDuration: const Duration(milliseconds: 500),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            key: ValueKey('$keyPrefix-min-rating-${r == null ? 'all' : formatRating(r)}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(on ? null : r),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              height: 22,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: Skin.pill(on, radius: 11),
              child: Text(label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                    color: on ? Colors.black87 : Skin.white60,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  )),
            ),
          ),
        ),
      );
    }

    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.star_rounded, size: 14, color: value == null ? Skin.white38 : Skin.accent),
      const SizedBox(width: 6),
      Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: Skin.field,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: Skin.white12),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          segment(null),
          for (final r in kQuickFilterRatings) segment(r),
        ]),
      ),
    ]);
  }
}
