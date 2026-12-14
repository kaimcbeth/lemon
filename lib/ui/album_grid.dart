// The album view: a grid of covers (like Swinsian's album browser) with the
// selected album's songs listed underneath (the list itself lives in home.dart).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../library.dart';
import 'widgets.dart';

/// One tile in the grid: an album (every song sharing an album artist and album
/// name), or, when grouping by artist, every song by one artist.
class Album {
  Album(this.key, this.title, this.artist, {this.isArtist = false});

  /// Identifies the tile across rebuilds.
  final String key;
  final String title, artist;
  final bool isArtist;
  final List<Track> tracks = [];

  String get coverPath => tracks.first.path;
  String get year => tracks.map((t) => t.year).firstWhere((y) => y.isNotEmpty, orElse: () => '');
  int get dateAdded => tracks.fold(0, (a, t) => t.dateAdded > a ? t.dateAdded : a);
  int get plays => tracks.fold(0, (a, t) => a + t.playCount);
  int get albumCount => tracks.map((t) => t.browseAlbum).toSet().length;

  late final List<double> _ratings = [for (final t in tracks) if (t.rating != null) t.rating!];

  /// How many songs have a rating.
  int get ratedCount => _ratings.length;

  /// Sum of the song ratings (unrated songs count as nothing).
  double get totalRating => _ratings.fold(0.0, (a, r) => a + r);

  /// Average of the rated songs, or -1 when none are rated.
  double get averageRating => _ratings.isEmpty ? -1 : totalRating / _ratings.length;
}

String albumKey(Track t) => '${t.browseArtist}\u0000${t.browseAlbum}';
String artistKey(Track t) => 'artist\u0000${t.browseArtist}';

/// What the grid's tiles are.
enum GridGroup {
  albums('Albums'),
  artists('Artists');

  const GridGroup(this.label);
  final String label;

  static GridGroup parse(String? s) => values.where((v) => v.name == s).firstOrNull ?? albums;
}

enum AlbumSort {
  artist('Artist'),
  title('Album'),
  year('Year'),
  added('Date Added'),
  plays('Plays'),
  averageRating('Average Rating'),
  totalRating('Total Rating');

  const AlbumSort(this.label);
  final String label;

  bool get isRating => this == averageRating || this == totalRating;

  /// Sorts that make sense for the grouping (artists have no album title or year).
  static List<AlbumSort> forGroup(GridGroup g) =>
      g == GridGroup.albums ? values : const [artist, added, plays, averageRating, totalRating];

  static AlbumSort parse(String? s) =>
      values.where((v) => v.name == s).firstOrNull ?? (s == 'rating' ? averageRating : artist);
}

int _cmpStr(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());

/// Groups [tracks] into albums (or artists) and sorts them.
/// Ties fall back to artist, then album title. When sorting by rating,
/// anything with no rated songs goes last either way.
List<Album> groupAlbums(List<Track> tracks, AlbumSort sort, bool ascending, {GridGroup group = GridGroup.albums}) {
  final byArtist = group == GridGroup.artists;
  final byKey = <String, Album>{};
  for (final t in tracks) {
    final key = byArtist ? artistKey(t) : albumKey(t);
    byKey
        .putIfAbsent(key, () => byArtist
            ? Album(key, t.browseArtist, t.browseArtist, isArtist: true)
            : Album(key, t.browseAlbum, t.browseArtist))
        .tracks
        .add(t);
  }
  int base(Album a, Album b) {
    final c = _cmpStr(a.artist, b.artist);
    return c != 0 ? c : _cmpStr(a.title, b.title);
  }

  int cmp(Album a, Album b) {
    if (sort.isRating && (a.ratedCount == 0) != (b.ratedCount == 0)) return a.ratedCount == 0 ? 1 : -1;
    var c = switch (sort) {
      AlbumSort.artist => _cmpStr(a.artist, b.artist),
      AlbumSort.title => _cmpStr(a.title, b.title),
      AlbumSort.year => a.year.compareTo(b.year),
      AlbumSort.added => a.dateAdded.compareTo(b.dateAdded),
      AlbumSort.plays => a.plays.compareTo(b.plays),
      AlbumSort.averageRating => a.averageRating.compareTo(b.averageRating),
      AlbumSort.totalRating => a.totalRating.compareTo(b.totalRating),
    };
    if (!ascending) c = -c;
    return c != 0 ? c : base(a, b);
  }

  final albums = byKey.values.toList()..sort(cmp);
  for (final a in albums) {
    a.tracks.sort((x, y) {
      // An artist's songs go album by album.
      var c = byArtist ? _cmpStr(x.browseAlbum, y.browseAlbum) : 0;
      if (c != 0) return c;
      c = (x.discNo ?? 0).compareTo(y.discNo ?? 0);
      if (c != 0) return c;
      c = (x.trackNo ?? 0).compareTo(y.trackNo ?? 0);
      return c != 0 ? c : _cmpStr(x.title, y.title);
    });
  }
  return albums;
}

String _num(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

/// The line under a tile's name when sorting by rating, e.g. "Avg 8.4 · 12 rated".
String ratingSummary(Album a, AlbumSort sort) {
  if (a.ratedCount == 0) return 'Not rated';
  final n = a.tracks.length;
  final rated = a.ratedCount == n ? '$n rated' : '${a.ratedCount} of $n rated';
  return sort == AlbumSort.totalRating
      ? 'Total ${_num(a.totalRating)} · $rated'
      : 'Avg ${a.averageRating.toStringAsFixed(1)} · $rated';
}

const kMinCoverSize = 90.0;
const kMaxCoverSize = 320.0;
const kDefaultCoverSize = 150.0;

/// Sort bar plus the grid of covers.
class AlbumGrid extends StatefulWidget {
  const AlbumGrid({
    super.key,
    required this.albums,
    required this.selected,
    required this.onSelect,
    required this.onPlay,
    required this.onContextMenu,
    required this.sort,
    required this.ascending,
    required this.onSort,
    required this.group,
    required this.onGroup,
    required this.coverSize,
    required this.onCoverSize,
  });

  final List<Album> albums;
  final String? selected;
  final ValueChanged<Album?> onSelect;
  final ValueChanged<Album> onPlay;
  final void Function(Album album, Offset position) onContextMenu;
  final AlbumSort sort;
  final bool ascending;
  final void Function(AlbumSort sort, bool ascending) onSort;
  final GridGroup group;
  final ValueChanged<GridGroup> onGroup;
  final double coverSize;
  final ValueChanged<double> onCoverSize;

  @override
  State<AlbumGrid> createState() => _AlbumGridState();
}

class _AlbumGridState extends State<AlbumGrid> {
  final _scroll = ScrollController();
  DateTime _lastClick = DateTime(0);
  String? _lastClickKey;
  bool _tileHit = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _down(Album a, PointerDownEvent e) {
    _tileHit = true;
    if (isSecondaryClick(e)) {
      if (widget.selected != a.key) widget.onSelect(a);
      widget.onContextMenu(a, e.position);
      return;
    }
    final now = DateTime.now();
    if (_lastClickKey == a.key && now.difference(_lastClick) < const Duration(milliseconds: 400)) {
      _lastClickKey = null;
      widget.onPlay(a);
      return;
    }
    _lastClick = now;
    _lastClickKey = a.key;
    final toggle = HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed;
    widget.onSelect(toggle && widget.selected == a.key ? null : a);
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _toolbar(),
      const Divider(height: 1),
      Expanded(
        child: widget.albums.isEmpty
            ? const Center(child: Text('No albums', style: TextStyle(color: Colors.white38)))
            : LayoutBuilder(builder: (context, box) {
                final tile = widget.coverSize + 28;
                final columns = ((box.maxWidth - 16) / tile).floor().clamp(1, 1000);
                return Listener(
                  // A click on the empty space between covers clears the selection.
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (e) {
                    // Tiles see the click first; only clear when it landed between them
                    // (and not on the scroll bar at the right edge).
                    final onScrollBar = e.localPosition.dx > box.maxWidth - 16;
                    if (!_tileHit && !onScrollBar && !isSecondaryClick(e) && widget.selected != null) {
                      widget.onSelect(null);
                    }
                    _tileHit = false;
                  },
                  child: GridView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisExtent: widget.coverSize + (widget.sort.isRating ? 62 : 46),
                      mainAxisSpacing: 6,
                    ),
                    itemCount: widget.albums.length,
                    itemBuilder: (context, i) {
                      final a = widget.albums[i];
                      return Listener(
                        onPointerDown: (e) => _down(a, e),
                        child: AlbumTile(
                          key: ValueKey(a.key),
                          album: a,
                          size: widget.coverSize,
                          selected: a.key == widget.selected,
                          detail: widget.sort.isRating ? ratingSummary(a, widget.sort) : null,
                        ),
                      );
                    },
                  ),
                );
              }),
      ),
    ]);
  }

  Widget _toolbar() {
    const label = TextStyle(fontSize: 12, color: Colors.white70);
    return Container(
      height: 30,
      color: const Color(0xFF262628),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(children: [
        const Text('Show:', style: label),
        const SizedBox(width: 6),
        _Dropdown<GridGroup>(
          value: widget.group,
          items: {for (final g in GridGroup.values) g: g.label},
          onChanged: widget.onGroup,
        ),
        const SizedBox(width: 14),
        const Text('Sort by:', style: label),
        const SizedBox(width: 6),
        _Dropdown<AlbumSort>(
          value: widget.sort,
          items: {for (final s in AlbumSort.forGroup(widget.group)) s: s.label},
          // Ratings read best highest first.
          onChanged: (s) => widget.onSort(s, s.isRating && !widget.sort.isRating ? false : widget.ascending),
        ),
        const SizedBox(width: 6),
        _Dropdown<bool>(
          value: widget.ascending,
          items: const {true: 'Ascending', false: 'Descending'},
          onChanged: (asc) => widget.onSort(widget.sort, asc),
        ),
        const Spacer(),
        Text(
            '${widget.albums.length} ${widget.group == GridGroup.artists ? 'artist' : 'album'}'
            '${widget.albums.length == 1 ? '' : 's'}',
            style: const TextStyle(fontSize: 11, color: Colors.white38)),
        const SizedBox(width: 16),
        const Text('Size:', style: label),
        SizedBox(
          width: 140,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            ),
            child: Slider(
              value: widget.coverSize.clamp(kMinCoverSize, kMaxCoverSize),
              min: kMinCoverSize,
              max: kMaxCoverSize,
              onChanged: widget.onCoverSize,
            ),
          ),
        ),
      ]),
    );
  }
}

class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({super.key, required this.value, required this.items, required this.onChanged});
  final T value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 22,
      padding: const EdgeInsets.only(left: 8, right: 2),
      decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(5)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          focusColor: Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          style: DefaultTextStyle.of(context).style.copyWith(fontSize: 12, color: Colors.white),
          icon: const Icon(Icons.unfold_more, size: 14, color: Colors.white54),
          items: [for (final e in items.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
  }
}

/// A cover with the album name underneath. Hovering shows the artist and song count.
class AlbumTile extends StatefulWidget {
  const AlbumTile({super.key, required this.album, required this.size, required this.selected, this.detail});
  final Album album;
  final double size;
  final bool selected;

  /// An extra line under the name (the rating when sorting by rating).
  final String? detail;

  @override
  State<AlbumTile> createState() => _AlbumTileState();
}

class _AlbumTileState extends State<AlbumTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final a = widget.album;
    final s = widget.size;
    final n = a.tracks.length;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Column(children: [
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            color: widget.selected ? kLemonColor : Colors.transparent,
          ),
          child: Container(
            decoration: const BoxDecoration(boxShadow: [
              BoxShadow(color: Colors.black54, blurRadius: 6, offset: Offset(0, 2)),
            ]),
            child: Stack(children: [
              ArtworkThumb(path: a.coverPath, size: s, radius: 3, placeholder: _Placeholder(album: a, size: s)),
              if (_hover)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ClipRRect(
                    borderRadius: const BorderRadius.vertical(bottom: Radius.circular(3)),
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.6),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                      child: Column(children: [
                        Text(a.isArtist ? '${a.albumCount} album${a.albumCount == 1 ? '' : 's'}' : a.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: s < 120 ? 11 : 13, fontWeight: FontWeight.w500)),
                        const SizedBox(height: 2),
                        Text('$n track${n == 1 ? '' : 's'}',
                            style: TextStyle(fontSize: s < 120 ? 10 : 12, color: Colors.white70)),
                      ]),
                    ),
                  ),
                ),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          width: s + 20,
          child: Text(
            a.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: widget.selected ? FontWeight.w600 : FontWeight.normal,
              color: widget.selected ? kLemonColor : Colors.white,
            ),
          ),
        ),
        if (widget.detail != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(widget.detail!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: kLemonColor)),
          ),
      ]),
    );
  }
}

/// For albums without cover art: a soft colour picked from the album's name, with its initial.
class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.album, required this.size});
  final Album album;
  final double size;

  @override
  Widget build(BuildContext context) {
    final hue = (album.key.hashCode % 360).abs().toDouble();
    final top = HSLColor.fromAHSL(1, hue, 0.35, 0.32).toColor();
    final bottom = HSLColor.fromAHSL(1, (hue + 40) % 360, 0.4, 0.18).toColor();
    final initial = album.title.characters.isEmpty ? '?' : album.title.characters.first.toUpperCase();
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [top, bottom]),
      ),
      alignment: Alignment.center,
      child: Text(initial,
          style: TextStyle(fontSize: size * 0.4, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: 0.35))),
    );
  }
}
