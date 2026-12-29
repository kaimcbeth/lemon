// The album view: a grid of covers (like Swinsian's album browser) with the
// selected album's songs listed underneath (the list itself lives in home.dart).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../library.dart';
import 'art_drop.dart';
import 'artist_photo.dart';
import 'confetti.dart';
import 'track_drag.dart';
import 'widgets.dart';
import 'skin.dart';

/// One tile in the grid: an album (every song sharing an album artist and album
/// name), or, when grouping by artist or genre, every song by one artist or in one genre.
class Album {
  Album(this.key, this.title, this.artist, {this.isArtist = false, this.isGenre = false});

  /// Identifies the tile across rebuilds.
  final String key;
  final String title, artist;
  final bool isArtist, isGenre;

  /// An artist or a genre: many albums under one name.
  bool get isGroup => isArtist || isGenre;
  final List<Track> tracks = [];

  String get coverPath => tracks.first.path;
  String get year => tracks.map((t) => t.year).firstWhere((y) => y.isNotEmpty, orElse: () => '');
  int get dateAdded => tracks.fold(0, (a, t) => t.dateAdded > a ? t.dateAdded : a);
  int get plays => tracks.fold(0, (a, t) => a + t.playCount);
  int get albumCount => tracks.map(albumKeyOf).toSet().length;
  int get artistCount => tracks.map((t) => t.browseArtist).toSet().length;

  /// Up to four different album covers, for a genre's tile.
  List<String> get mosaicPaths {
    final seen = <String>{};
    return [
      for (final t in tracks)
        if (seen.add(albumKeyOf(t))) t.path
    ].take(4).toList();
  }

  /// Added to the library after [since] (milliseconds) and not played yet.
  bool isNewSince(int since) => dateAdded > since && tracks.every((t) => t.playCount == 0);

  late final List<double> _ratings = [
    for (final t in tracks)
      if (t.rating != null) t.rating!
  ];

  /// What the score is pulled toward (set by [groupAlbums]).
  RatingPrior prior = RatingPrior.none;

  /// An album that's really a single (see [isSingle]; set by [groupAlbums]): never scored.
  bool single = false;

  /// How many songs have a rating.
  int get ratedCount => _ratings.length;

  /// Artists need this many rated songs before their score shows.
  static const minRatedForArtistScore = 10;

  /// An album needs more than half its songs rated for a score, and a single never gets one; an artist (or
  /// genre) needs [minRatedForArtistScore] rated songs.
  bool get hasScore =>
      isGroup ? ratedCount >= minRatedForArtistScore : !single && hasEnoughRatedForScore(ratedCount, tracks.length);

  /// The Bayesian average of the rated songs (see [bayesianScore]), or -1 when there's no score.
  late final double score = hasScore ? bayesianScore(_ratings.fold(0.0, (a, r) => a + r), ratedCount, prior)! : -1;
}

String albumKey(Track t) => '${t.browseArtist}\u0000${t.browseAlbum}';
String artistKey(Track t) => 'artist\u0000${t.browseArtist}';
String genreKey(Track t) => 'genre\u0000${t.browseGenre}';

/// What the grid's tiles are.
enum GridGroup {
  albums('Albums'),
  artists('Artists'),
  genres('Genres');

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
  score('Score');

  const AlbumSort(this.label);
  final String label;

  /// Sorts that make sense for the grouping (artists and genres have no album title or year).
  static List<AlbumSort> forGroup(GridGroup g) => g == GridGroup.albums ? values : const [artist, added, plays, score];

  /// The name in the Sort by menu: sorting genres by "Artist" means by their name.
  String labelFor(GridGroup g) => this == artist && g == GridGroup.genres ? 'Name' : label;

  static AlbumSort parse(String? s) =>
      values.where((v) => v.name == s).firstOrNull ??
      // Older versions saved these rating sorts; the score replaced them all.
      (const {'rating', 'averageRating', 'totalRating'}.contains(s) ? score : artist);
}

int _cmpStr(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());

/// Groups [tracks] into albums (or artists) and sorts them.
/// Ties fall back to artist, then album title. When sorting by score,
/// anything without one goes last either way.
/// [prior] is what scores are pulled toward; pass the whole library's ([LibraryStore.ratingPrior]), not just
/// the songs shown, so a search doesn't change the scores. The same goes for [singles] ([singleKeys]); left out,
/// they're worked out from [tracks].
List<Album> groupAlbums(List<Track> tracks, AlbumSort sort, bool ascending,
    {GridGroup group = GridGroup.albums, RatingPrior prior = RatingPrior.none, Set<String>? singles}) {
  final byArtist = group == GridGroup.artists, byGenre = group == GridGroup.genres;
  final byKey = <String, Album>{};
  for (final t in tracks) {
    final key = byArtist ? artistKey(t) : (byGenre ? genreKey(t) : albumKey(t));
    byKey
        .putIfAbsent(
            key,
            () => byArtist
                ? Album(key, t.browseArtist, t.browseArtist, isArtist: true)
                : byGenre
                ? Album(key, t.browseGenre, '', isGenre: true)
                : Album(key, t.browseAlbum, t.browseArtist))
        .tracks
        .add(t);
  }
  final singleOnes = singles ?? singleKeys(tracks);
  for (final a in byKey.values) {
    a.prior = prior;
    a.single = !a.isGroup && singleOnes.contains(a.key);
  }
  int base(Album a, Album b) {
    final c = _cmpStr(a.artist, b.artist);
    return c != 0 ? c : _cmpStr(a.title, b.title);
  }

  int cmp(Album a, Album b) {
    // Nothing to rank by (no ratings, a single, or an artist with too few for a score): last either way.
    if (sort == AlbumSort.score && a.hasScore != b.hasScore) return a.hasScore ? -1 : 1;
    var c = switch (sort) {
      AlbumSort.artist => _cmpStr(a.artist, b.artist),
      AlbumSort.title => _cmpStr(a.title, b.title),
      AlbumSort.year => a.year.compareTo(b.year),
      AlbumSort.added => a.dateAdded.compareTo(b.dateAdded),
      AlbumSort.plays => a.plays.compareTo(b.plays),
      AlbumSort.score => a.score.compareTo(b.score),
    };
    if (!ascending) c = -c;
    return c != 0 ? c : base(a, b);
  }

  final albums = byKey.values.toList()..sort(cmp);
  for (final a in albums) {
    a.tracks.sort((x, y) {
      // A genre's songs go artist by artist; an artist's (or genre's) album by album.
      var c = byGenre ? _cmpStr(x.browseArtist, y.browseArtist) : 0;
      if (c != 0) return c;
      c = byArtist || byGenre ? _cmpStr(x.browseAlbum, y.browseAlbum) : 0;
      if (c != 0) return c;
      c = (x.discNo ?? 0).compareTo(y.discNo ?? 0);
      if (c != 0) return c;
      c = (x.trackNo ?? 0).compareTo(y.trackNo ?? 0);
      return c != 0 ? c : _cmpStr(x.title, y.title);
    });
  }
  return albums;
}

/// Keeps the tiles whose name (or, for albums, artist) contains every word of [query].
List<Album> filterAlbums(List<Album> albums, String query) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return albums;
  return albums.where((a) {
    final text = a.isGroup ? a.title.toLowerCase() : '${a.title} ${a.artist}'.toLowerCase();
    return words.every(text.contains);
  }).toList();
}

/// The line under an artist's name, e.g. "3 albums · 42 songs".
String artistSummary(Album a) {
  final n = a.tracks.length;
  return '${a.albumCount} album${a.albumCount == 1 ? '' : 's'} · $n song${n == 1 ? '' : 's'}';
}

/// The line under a genre's name, e.g. "12 artists · 140 songs".
String genreSummary(Album a) {
  final n = a.tracks.length, m = a.artistCount;
  return '$m artist${m == 1 ? '' : 's'} · $n song${n == 1 ? '' : 's'}';
}

/// The line describing a tile's score, e.g. "Score 8.4".
String ratingSummary(Album a) {
  if (a.ratedCount == 0) return 'Not rated';
  if (a.single) return 'Single';
  if (!a.hasScore) {
    return a.isGroup ? '${a.ratedCount} of ${Album.minRatedForArtistScore} rated' : 'Too few rated';
  }
  return 'Score ${a.score.toStringAsFixed(1)}';
}

/// How far an album is toward showing its score, for the ring on its cover: (rated, songs, still needed).
/// Null for artists, genres and singles, and for albums with nothing rated yet.
({int rated, int songs, int needed})? albumProgress(Album a) {
  if (a.isGroup || a.single || a.ratedCount == 0) return null;
  final n = a.tracks.length;
  final needed = ratedNeededForScore(n) - a.ratedCount;
  return (rated: a.ratedCount, songs: n, needed: needed < 0 ? 0 : needed);
}

/// The tooltip on an album's progress ring.
String progressTooltip(Album a) {
  final p = albumProgress(a);
  if (p == null) return '';
  if (p.needed > 0) return '${p.rated} of ${p.songs} rated · rate ${p.needed} more to reveal the score';
  if (p.rated < p.songs) return '${p.rated} of ${p.songs} rated';
  return 'Every song rated';
}

/// The number in the corner of a cover: the score, whatever the sort. Null shows nothing.
String? ratingBadge(Album a) => a.hasScore ? a.score.toStringAsFixed(1) : null;

/// An album's line in the ranking: its place and score among the whole library's albums.
typedef RankedAlbum = ({int rank, double score});

/// The albums in [albums] that have a place in the ranking, best first (ties by artist, then title), and each one's
/// place and score by key. [scores] is the whole library's ([albumScores]), so a search keeps the real places.
({List<Album> albums, Map<String, RankedAlbum> ranking}) rankAlbums(List<Album> albums, Map<String, double> scores) {
  final ranks = albumRanks(scores);
  final ranking = {
    for (final a in albums)
      if (ranks[a.key] case final r?) a.key: (rank: r, score: scores[a.key]!),
  };
  final ranked = albums.where((a) => ranking.containsKey(a.key)).toList()
    ..sort((a, b) {
      var c = ranking[a.key]!.rank.compareTo(ranking[b.key]!.rank);
      if (c == 0) c = _cmpStr(a.artist, b.artist);
      return c != 0 ? c : _cmpStr(a.title, b.title);
    });
  return (albums: ranked, ranking: ranking);
}

/// The selection after clicking the tile [key] in [shown], as in Finder: a plain click picks just that tile,
/// Cmd (or Ctrl) adds or removes it, and Shift picks every tile from [anchor] to it.
Set<String> selectionAfterClick(List<Album> shown, Set<String> selected, String key, String? anchor,
    {bool toggle = false, bool range = false}) {
  if (range && anchor != null) {
    final from = shown.indexWhere((a) => a.key == anchor);
    final to = shown.indexWhere((a) => a.key == key);
    if (from >= 0 && to >= 0) {
      final lo = from < to ? from : to, hi = from < to ? to : from;
      return {
        if (toggle) ...selected,
        for (final a in shown.sublist(lo, hi + 1)) a.key,
      };
    }
  }
  if (toggle) {
    final s = {...selected};
    if (!s.remove(key)) s.add(key);
    return s;
  }
  return {key};
}

const kMinCoverSize = 90.0;
const kMaxCoverSize = 320.0;
const kDefaultCoverSize = 150.0;

const kRankRowHeight = 30.0;

/// Sort bar plus the grid of covers, or the ranking: a list of albums, best first.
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
    this.leading,
    required this.coverSize,
    required this.onCoverSize,
    this.newSince,
    this.onArt,
    this.ranking,
    this.onRankList,
  });

  final List<Album> albums;

  /// Set: [albums] show as a list with these places and scores (see [rankAlbums]). Null: as covers.
  final Map<String, RankedAlbum>? ranking;

  /// Switches between the covers (false) and the ranking list (true). Null: no switch.
  final ValueChanged<bool>? onRankList;

  /// The keys of the selected tiles (Cmd-click picks more than one).
  final Set<String> selected;
  final ValueChanged<Set<String>> onSelect;
  final ValueChanged<Album> onPlay;
  final void Function(Album album, Offset position) onContextMenu;
  final AlbumSort sort;
  final bool ascending;
  final void Function(AlbumSort sort, bool ascending) onSort;
  final GridGroup group;

  /// Shown at the left of the toolbar (the Songs / Albums / Artists switch). Told whether there's room for labels.
  final Widget Function(bool roomy)? leading;
  final double coverSize;
  final ValueChanged<double> onCoverSize;

  /// Albums added after this (milliseconds) that nobody has played yet get a small "new" dot. Null: no dots.
  final int? newSince;

  /// A picture dropped on an album's cover: that album's new artwork. Null: covers don't take drops.
  final void Function(Album album, PickedArt art)? onArt;

  @override
  State<AlbumGrid> createState() => _AlbumGridState();
}

class _AlbumGridState extends State<AlbumGrid> {
  final _scroll = ScrollController();
  DateTime _lastClick = DateTime(0);
  String? _lastClickKey;

  /// Where a Shift-click range starts: the last tile clicked without Shift.
  String? _anchorKey;
  bool _tileHit = false;
  final _find = TextEditingController();
  late final _findFocus = FocusNode(
      debugLabel: 'find in grid',
      onKeyEvent: (node, e) {
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
          if (_find.text.isNotEmpty) {
            _find.clear();
            setState(() {});
          } else {
            node.unfocus();
          }
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      });

  @override
  void didUpdateWidget(AlbumGrid old) {
    super.didUpdateWidget(old);
    // Switching between albums and artists starts a fresh search.
    if (old.group != widget.group) _find.clear();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _find.dispose();
    _findFocus.dispose();
    super.dispose();
  }

  List<Album> get _shown => filterAlbums(widget.albums, _find.text);

  /// Enter in the find box: pick the first match.
  void _pickFirst() {
    final shown = _shown;
    if (shown.isNotEmpty) {
      _anchorKey = shown.first.key;
      widget.onSelect({shown.first.key});
    }
  }

  /// A plain click on one of several selected tiles narrows the selection to it when the button comes up,
  /// unless the tiles were dragged away first.
  String? _narrowTo;

  void _up(Album a) {
    final n = _narrowTo;
    _narrowTo = null;
    if (n == a.key) widget.onSelect({a.key});
  }

  /// The songs a drag from [a] carries: every selected tile's songs when [a] is one of them, else just its own.
  List<Track> _dragTracks(Album a) {
    if (!widget.selected.contains(a.key)) return a.tracks;
    final seen = <int>{};
    return [
      for (final s in _shown)
        if (widget.selected.contains(s.key))
          for (final t in s.tracks)
            if (seen.add(t.id)) t,
    ];
  }

  void _down(Album a, PointerDownEvent e) {
    _narrowTo = null;
    _tileHit = true;
    if (isSecondaryClick(e)) {
      // Right-clicking one of several selected tiles keeps them all, so the menu acts on every one.
      if (!widget.selected.contains(a.key)) {
        _anchorKey = a.key;
        widget.onSelect({a.key});
      }
      widget.onContextMenu(a, e.position);
      return;
    }
    final kb = HardwareKeyboard.instance;
    final toggle = kb.isMetaPressed || kb.isControlPressed;
    final range = kb.isShiftPressed;
    final now = DateTime.now();
    if (!toggle && !range && _lastClickKey == a.key && now.difference(_lastClick) < const Duration(milliseconds: 400)) {
      _lastClickKey = null;
      widget.onPlay(a);
      return;
    }
    _lastClick = now;
    _lastClickKey = a.key;
    if (!toggle && !range && widget.selected.length > 1 && widget.selected.contains(a.key)) {
      // Keep the whole selection for a possible drag; the button coming up without one narrows it (see [_up]).
      _narrowTo = a.key;
      _anchorKey = a.key;
      return;
    }
    widget.onSelect(selectionAfterClick(_shown, widget.selected, a.key, _anchorKey, toggle: toggle, range: range));
    if (!range || _anchorKey == null) _anchorKey = a.key;
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final noun = widget.group.label.toLowerCase();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _toolbar(shown.length),
      const Divider(height: 1),
      Expanded(
        child: shown.isEmpty
            ? Center(
                child: Text(
                    _find.text.isEmpty
                        ? (widget.ranking != null
                            ? 'No ranked albums here yet.\nAn album gets a place once more than half its songs are rated.'
                            : 'No $noun')
                        : 'No $noun match “${_find.text.trim()}”',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Skin.white38)))
            : widget.ranking != null
            ? _rankList(shown, widget.ranking!)
            : LayoutBuilder(builder: (context, box) {
                final tile = widget.coverSize + 12; // the cover, its selection ring and a small gap
                final columns = ((box.maxWidth - 16) / tile).floor().clamp(1, 1000);
                return Listener(
                  // A click on the empty space between covers clears the selection.
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (e) {
                    // Tiles see the click first; only clear when it landed between them
                    // (and not on the scroll bar at the right edge).
                    final onScrollBar = e.localPosition.dx > box.maxWidth - 16;
                    if (!_tileHit && !onScrollBar && !isSecondaryClick(e) && widget.selected.isNotEmpty) {
                      widget.onSelect(const {});
                    }
                    _tileHit = false;
                  },
                  child: GridView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      // Room for a second line: the rating, the artist's counts, or an album's average.
                      mainAxisExtent: widget.coverSize +
                          (widget.group == GridGroup.albums ? 46 : 70), // artists and genres have a count line and a bar
                      mainAxisSpacing: 2,
                    ),
                    itemCount: shown.length,
                    itemBuilder: (context, i) {
                      final a = shown[i];
                      final tile = Listener(
                        onPointerDown: (e) => _down(a, e),
                        onPointerUp: (_) => _up(a),
                        child: AlbumTile(
                          key: ValueKey(a.key),
                          album: a,
                          size: widget.coverSize,
                          selected: widget.selected.contains(a.key),
                          isNew: !a.isGroup && widget.newSince != null && a.isNewSince(widget.newSince!),
                          rating: ratingBadge(a),
                          detail: a.isArtist ? artistSummary(a) : (a.isGenre ? genreSummary(a) : null),
                          detailMuted: true,
                          onArt: widget.onArt == null || a.isGroup ? null : (art) => widget.onArt!(a, art),
                        ),
                      );
                      // Drag a cover (or several selected ones) onto a playlist to add all their songs.
                      return TrackDraggable(
                        tracks: () => _dragTracks(a),
                        onDragStarted: () => _narrowTo = null,
                        child: tile,
                      );
                    },
                  ),
                );
              }),
      ),
    ]);
  }

  Widget _rankList(List<Album> shown, Map<String, RankedAlbum> ranking) => Listener(
        // A click under the last album clears the selection.
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) {
          if (!_tileHit && !isSecondaryClick(e) && widget.selected.isNotEmpty &&
              _scroll.offset + e.localPosition.dy > shown.length * kRankRowHeight + 4) {
            widget.onSelect(const {});
          }
          _tileHit = false;
        },
        child: ListView.builder(
          key: const ValueKey('rank-list'),
          controller: _scroll,
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemExtent: kRankRowHeight,
          itemCount: shown.length,
          itemBuilder: (context, i) {
            final a = shown[i];
            return TrackDraggable(
              tracks: () => _dragTracks(a),
              onDragStarted: () => _narrowTo = null,
              child: Listener(
                onPointerDown: (e) => _down(a, e),
                onPointerUp: (_) => _up(a),
                child: RankRow(
                  key: ValueKey(a.key),
                  album: a,
                  place: ranking[a.key]!,
                  selected: widget.selected.contains(a.key),
                  striped: i.isOdd,
                ),
              ),
            );
          },
        ),
      );

  /// Covers or ranking, beside the view switch.
  Widget _layoutSwitch() {
    Widget button(bool list, IconData icon, String tip) {
      final on = (widget.ranking != null) == list;
      return Tooltip(
        message: tip,
        waitDuration: const Duration(milliseconds: 500),
        child: InkWell(
          key: ValueKey(list ? 'albums-ranking' : 'albums-covers'),
          borderRadius: BorderRadius.circular(4),
          onTap: on ? null : () => widget.onRankList!(list),
          child: Container(
            width: 26,
            height: 22,
            decoration: BoxDecoration(color: on ? Skin.white24 : null, borderRadius: BorderRadius.circular(4)),
            child: Icon(icon, size: 14, color: on ? Skin.accent : Skin.white70),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(color: Skin.white10, borderRadius: BorderRadius.circular(5)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        button(false, Icons.grid_view, 'Covers'),
        button(true, Icons.format_list_numbered, 'Ranking: every scored album, best first'),
      ]),
    );
  }

  Widget _toolbar(int count) {
    final label = TextStyle(fontSize: 12, color: Skin.white70);
    return Container(
      height: 36,
      color: Skin.strip(const Color(0xFF262628)),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      // In a narrow window the labels and count step aside so the controls still fit.
      child: LayoutBuilder(builder: (context, box) {
        final roomy = box.maxWidth > 1100;
        return Row(children: [
          if (widget.leading != null) ...[widget.leading!(roomy), const SizedBox(width: 16)],
          if (widget.onRankList != null) ...[_layoutSwitch(), const SizedBox(width: 14)],
          // The ranking has one order and one size.
          if (widget.ranking == null) ...[
              if (roomy) ...[Text('Sort by:', style: label), const SizedBox(width: 6)],
              _Dropdown<AlbumSort>(
                value: widget.sort,
                items: {for (final s in AlbumSort.forGroup(widget.group)) s: s.labelFor(widget.group)},
                // Ratings read best highest first.
                onChanged: (s) =>
                    widget.onSort(s, s == AlbumSort.score && widget.sort != AlbumSort.score ? false : widget.ascending),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: widget.ascending ? 'Ascending (click for descending)' : 'Descending (click for ascending)',
                waitDuration: const Duration(milliseconds: 500),
                child: InkWell(
                  key: const ValueKey('sort-direction'),
                  borderRadius: BorderRadius.circular(5),
                  onTap: () => widget.onSort(widget.sort, !widget.ascending),
                  child: Container(
                    width: 24,
                    height: 22,
                    decoration: BoxDecoration(color: Skin.white10, borderRadius: BorderRadius.circular(5)),
                    child:
                        Icon(widget.ascending ? Icons.arrow_upward : Icons.arrow_downward, size: 14, color: Skin.white70),
                  ),
                ),
              ),
              const SizedBox(width: 14),
            ],
            Flexible(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 200), child: _findBox())),
            const Spacer(),
            if (roomy)
              Text(
                  '${_find.text.trim().isEmpty ? '' : '$count of '}${widget.albums.length} '
                  '${widget.ranking != null ? 'ranked ' : ''}'
                  '${switch (widget.group) {
                    GridGroup.albums => 'album',
                    GridGroup.artists => 'artist',
                    GridGroup.genres => 'genre',
                  }}${widget.albums.length == 1 ? '' : 's'}',
                  style: TextStyle(fontSize: 11, color: Skin.white38)),
            if (widget.ranking == null) ...[
            const SizedBox(width: 16),
            if (roomy) Text('Size:', style: label),
            SizedBox(
              width: 110,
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
          ],
        ]);
      }),
    );
  }

  Widget _findBox() {
    return Container(
      height: 22,
      decoration: BoxDecoration(color: Skin.white10, borderRadius: BorderRadius.circular(5)),
      child: TextField(
        key: const ValueKey('grid-find'),
        controller: _find,
        focusNode: _findFocus,
        style: const TextStyle(fontSize: 12),
        textAlignVertical: TextAlignVertical.center,
        cursorHeight: 13,
        decoration: InputDecoration(
          isDense: true,
          border: InputBorder.none,
          hintText: 'Find ${widget.group.label.toLowerCase().replaceAll(RegExp(r's$'), '')}',
          hintStyle: TextStyle(fontSize: 12, color: Skin.white38),
          prefixIcon: Icon(Icons.search, size: 14, color: Skin.white38),
          prefixIconConstraints: const BoxConstraints(minWidth: 24),
          suffixIcon: _find.text.isEmpty
              ? null
              : GestureDetector(
                  onTap: () => setState(_find.clear),
                  child: Icon(Icons.close, size: 13, color: Skin.white54),
                ),
          suffixIconConstraints: const BoxConstraints(minWidth: 22),
          contentPadding: const EdgeInsets.symmetric(vertical: 4),
        ),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _pickFirst(),
      ),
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
      decoration: BoxDecoration(color: Skin.white10, borderRadius: BorderRadius.circular(5)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          focusColor: Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          style: DefaultTextStyle.of(context).style.copyWith(fontSize: 12, color: Colors.white),
          icon: Icon(Icons.unfold_more, size: 14, color: Skin.white54),
          items: [for (final e in items.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
  }
}

/// One album in the ranking list: place, small cover, name, artist, year and score.
class RankRow extends StatelessWidget {
  const RankRow({super.key, required this.album, required this.place, required this.selected, this.striped = false});
  final Album album;
  final RankedAlbum place;
  final bool selected, striped;

  @override
  Widget build(BuildContext context) {
    final quiet = TextStyle(fontSize: 12, color: selected ? Skin.white70 : Skin.white54);
    Widget text(String s, TextStyle style) => Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: selected ? Skin.accent.withValues(alpha: 0.22) : (striped ? Colors.white.withValues(alpha: 0.025) : null),
      child: Row(children: [
        SizedBox(
          width: 40,
          child: Text('${place.rank}',
              key: const ValueKey('rank-number'),
              textAlign: TextAlign.right,
              maxLines: 1,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Skin.white70,
                fontFeatures: const [FontFeature.tabularFigures()],
              )),
        ),
        const SizedBox(width: 14),
        ArtworkThumb(path: album.coverPath, size: 24, radius: 3, placeholder: CoverPlaceholder(album: album, size: 24)),
        const SizedBox(width: 10),
        Expanded(flex: 5, child: text(album.title, const TextStyle(fontSize: 13, fontWeight: FontWeight.w500))),
        const SizedBox(width: 12),
        Expanded(flex: 4, child: text(album.artist, quiet)),
        const SizedBox(width: 12),
        SizedBox(width: 40, child: text(album.year, quiet)),
        const SizedBox(width: 12),
        Icon(Icons.star_rounded, size: 13, color: Skin.accent),
        const SizedBox(width: 3),
        SizedBox(
          width: 28,
          child: Text(place.score.toStringAsFixed(1),
              maxLines: 1, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }
}

/// A cover with the album name underneath. Hovering shows the artist and song count.
class AlbumTile extends StatefulWidget {
  const AlbumTile(
      {super.key,
      required this.album,
      required this.size,
      required this.selected,
      this.detail,
      this.detailMuted = false,
      this.isNew = false,
      this.rating,
      this.onArt});
  final Album album;
  final double size;
  final bool selected;

  /// New to the library and not played yet: a small lemon dot in the cover's corner.
  final bool isNew;

  /// The rating number shown small in the cover's bottom-right corner (see [ratingBadge]).
  final String? rating;

  /// An extra line under the name (an artist's album and song count).
  final String? detail;

  /// Grey instead of lemon (for counts rather than ratings).
  final bool detailMuted;

  /// A picture dropped on the cover: the album's new artwork. Null: drops aren't taken.
  final ValueChanged<PickedArt>? onArt;

  @override
  State<AlbumTile> createState() => _AlbumTileState();
}

class _AlbumTileState extends State<AlbumTile> with SingleTickerProviderStateMixin {
  bool _hover = false;

  /// Plays when rating songs reveals this album's score: the badge pops in and confetti puffs out of the cover.
  late final _reveal = AnimationController(vsync: this, duration: const Duration(milliseconds: 900), value: 1);
  final _coverKey = GlobalKey();

  @override
  void didUpdateWidget(AlbumTile old) {
    super.didUpdateWidget(old);
    final a = widget.album, b = old.album;
    // Only a rating can unlock the score: same album, same songs, more of them rated.
    final unlocked = !a.isGroup &&
        a.key == b.key &&
        a.hasScore &&
        !b.hasScore &&
        a.tracks.length == b.tracks.length &&
        a.ratedCount > b.ratedCount;
    if (!unlocked) return;
    _reveal.forward(from: 0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = _coverKey.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize && box.attached) {
        Confetti.burstAt(box.localToGlobal(box.size.center(Offset.zero)));
      }
    });
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  Widget _scoreBadge(Album a) {
    final p = albumProgress(a);
    final badge = Container(
      key: const ValueKey('rating-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.star_rounded, key: ValueKey('rating-star'), size: 11, color: Skin.accent),
        const SizedBox(width: 2),
        Text(widget.rating!, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: Skin.white70)),
        // Keep filling the ring until every song is rated.
        if (p != null && p.rated < p.songs) ...[
          const SizedBox(width: 4),
          ProgressRing(value: p.rated / p.songs, unlocked: true),
        ],
      ]),
    );
    return AnimatedBuilder(
      animation: _reveal,
      child: badge,
      builder: (context, child) {
        final t = _reveal.value;
        if (t >= 1) return child!;
        final glow = (1 - t) * 0.9;
        return Transform.scale(
          scale: 0.4 + 0.6 * Curves.elasticOut.transform(t),
          child: DecoratedBox(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(4), boxShadow: [
              BoxShadow(color: Skin.accent.withValues(alpha: glow), blurRadius: 14, spreadRadius: 2),
            ]),
            child: child,
          ),
        );
      },
    );
  }

  Widget _progressBadge(Album a) {
    final p = albumProgress(a)!;
    return Tooltip(
      message: progressTooltip(a),
      waitDuration: const Duration(milliseconds: 400),
      child: Container(
        key: const ValueKey('progress-badge'),
        padding: const EdgeInsets.fromLTRB(4, 2, 5, 2),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          ProgressRing(value: p.rated / p.songs, unlocked: false),
          const SizedBox(width: 4),
          Text('${p.rated}/${p.songs}',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: Skin.white60)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.album;
    final s = widget.size;
    final n = a.tracks.length;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Column(children: [
        Stack(children: [
          if (a.isArtist)
            // Artists are round, like a person's photo.
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.selected ? Skin.accent : (_hover ? Skin.white24 : Colors.transparent),
              ),
              child: Container(
                decoration: const BoxDecoration(shape: BoxShape.circle, boxShadow: [
                  BoxShadow(color: Colors.black54, blurRadius: 6, offset: Offset(0, 2)),
                ]),
                child: ArtistPhoto(artist: a.title, size: s, coverPath: a.coverPath),
              ),
            )
          else
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                color: widget.selected ? Skin.accent : Colors.transparent,
              ),
              child: Container(
                decoration: const BoxDecoration(boxShadow: [
                  BoxShadow(color: Colors.black54, blurRadius: 6, offset: Offset(0, 2)),
                ]),
                child: Stack(key: _coverKey, children: [
                  if (a.isGenre)
                    CoverMosaic(album: a, size: s)
                  else if (widget.onArt != null)
                    ArtDropZone(
                      onArt: widget.onArt!,
                      contextMenu: false, // The album's own menu has Paste Artwork.
                      radius: 3,
                      child: ArtworkThumb(path: a.coverPath, size: s, radius: 3, placeholder: CoverPlaceholder(album: a, size: s)),
                    )
                  else
                    ArtworkThumb(path: a.coverPath, size: s, radius: 3, placeholder: CoverPlaceholder(album: a, size: s)),
                  if (widget.isNew)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Tooltip(
                        message: 'New, not played yet',
                        child: Container(
                          key: const ValueKey('new-dot'),
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: Skin.accent,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.black54, width: 1.5),
                          ),
                        ),
                      ),
                    ),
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
                            Text(a.isGroup ? '${a.albumCount} album${a.albumCount == 1 ? '' : 's'}' : a.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: s < 120 ? 11 : 13, fontWeight: FontWeight.w500)),
                            const SizedBox(height: 2),
                            Text(
                                '$n track${n == 1 ? '' : 's'}'
                                '${!a.isGroup && a.ratedCount > 0 ? ' · ${a.ratedCount} rated' : ''}',
                                style: TextStyle(fontSize: s < 120 ? 10 : 12, color: Skin.white70)),
                          ]),
                        ),
                      ),
                    ),
                ]),
              ),
            ),
          if (widget.rating != null && (a.isArtist || !_hover))
            Positioned(
              right: a.isArtist ? s * 0.08 : 8,
              bottom: a.isArtist ? s * 0.08 : 8,
              child: _scoreBadge(a),
            )
          else if (widget.rating == null && !_hover && albumProgress(a) != null)
            Positioned(right: 8, bottom: 8, child: _progressBadge(a)),
        ]),
        const SizedBox(height: 6),
        SizedBox(
          width: s + 8,
          child: Text(
            a.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: widget.selected ? FontWeight.w600 : FontWeight.normal,
              color: widget.selected ? Skin.accent : Colors.white,
            ),
          ),
        ),
        if (widget.detail != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(widget.detail!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: widget.detailMuted ? Skin.white38 : Skin.accent)),
          ),
        if (a.isGroup)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: RatingCompletionBar(album: a, width: s * 0.6),
          ),
      ]),
    );
  }
}

/// The tooltip on an artist's or genre's completion bar, e.g. "42 of 120 songs rated · 10 more for a score".
String completionTooltip(Album a) {
  final n = a.tracks.length;
  final base = '${a.ratedCount} of $n song${n == 1 ? '' : 's'} rated';
  final needed = Album.minRatedForArtistScore - a.ratedCount;
  if (a.isGroup && !a.hasScore && needed > 0 && needed <= n - a.ratedCount) {
    return '$base · $needed more for a score';
  }
  return base;
}

/// A thin bar showing how many of a collection's songs are rated (artists and genres, and their pages).
class RatingCompletionBar extends StatelessWidget {
  const RatingCompletionBar({super.key, required this.album, required this.width, this.height = 3});
  final Album album;
  final double width, height;

  @override
  Widget build(BuildContext context) {
    final n = album.tracks.length;
    final value = n == 0 ? 0.0 : album.ratedCount / n;
    return Tooltip(
      message: completionTooltip(album),
      waitDuration: const Duration(milliseconds: 400),
      child: ClipRRect(
        key: const ValueKey('completion-bar'),
        borderRadius: BorderRadius.circular(height),
        child: SizedBox(
          width: width,
          height: height,
          child: LinearProgressIndicator(
            value: value,
            minHeight: height,
            backgroundColor: Skin.white12,
            // Lemon once the score shows, grey while it's still building up.
            color: album.hasScore ? Skin.accent : Skin.white54,
          ),
        ),
      ),
    );
  }
}

/// A small ring that fills as an album's songs get rated: grey until its score shows, lemon after.
class ProgressRing extends StatelessWidget {
  const ProgressRing({super.key, required this.value, required this.unlocked, this.size = 11});

  /// 0 to 1: the share of songs rated.
  final double value;
  final bool unlocked;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _RingPainter(value.clamp(0.0, 1.0), unlocked)),
      );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.value, this.unlocked);
  final AppSkin skin = Skin.current;
  final double value;
  final bool unlocked;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 2.0;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 6.2832, false, paint..color = Skin.white24);
    if (value > 0) {
      canvas.drawArc(rect, -1.5708, 6.2832 * value, false, paint..color = unlocked ? Skin.accent : Skin.white70);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.unlocked != unlocked || old.skin != skin;
}

/// A genre's picture: four of its album covers in a square (or one, when it has fewer than four albums).
class CoverMosaic extends StatelessWidget {
  const CoverMosaic({super.key, required this.album, required this.size, this.radius = 3});
  final Album album;
  final double size, radius;

  @override
  Widget build(BuildContext context) {
    final paths = album.mosaicPaths;
    final Widget child;
    if (paths.length < 4) {
      child = ArtworkThumb(path: album.coverPath, size: size, radius: 0, placeholder: CoverPlaceholder(album: album, size: size));
    } else {
      final h = size / 2;
      Widget cell(int i) => ArtworkThumb(path: paths[i], size: h, radius: 0, placeholder: CoverPlaceholder(album: album, size: h));
      child = Column(children: [
        Row(children: [cell(0), cell(1)]),
        Row(children: [cell(2), cell(3)]),
      ]);
    }
    return ClipRRect(
      key: const ValueKey('cover-mosaic'),
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(width: size, height: size, child: child),
    );
  }
}

/// For albums without cover art: a soft colour picked from the album's name, with its initial.
class CoverPlaceholder extends StatelessWidget {
  const CoverPlaceholder({required this.album, required this.size});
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
          style: TextStyle(
              fontSize: size * 0.4, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: 0.35))),
    );
  }
}
