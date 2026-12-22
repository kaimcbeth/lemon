import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderStack;
import 'package:flutter/services.dart';

import '../id3.dart';
import '../library.dart';
import '../player.dart';
import '../timeline.dart';
import 'confetti.dart';
import 'track_drag.dart';

const kLemonColor = Color(0xFFF5D90A);

/// Shuffle on/off: lemon when on, grey when off.
class ShuffleButton extends StatelessWidget {
  const ShuffleButton({super.key, required this.player, this.size = 20});
  final PlayerController player;
  final double size;

  @override
  Widget build(BuildContext context) => IconButton(
        key: const ValueKey('shuffle'),
        iconSize: size,
        isSelected: player.shuffle,
        icon: const Icon(Icons.shuffle, color: Colors.white38),
        selectedIcon: const Icon(Icons.shuffle_on_outlined, color: kLemonColor),
        tooltip: player.shuffle ? 'Shuffle is on' : 'Shuffle is off',
        onPressed: player.toggleShuffle,
      );
}

const kRowHeight = 22.0;

String formatDuration(int ms) {
  final s = ms ~/ 1000;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
}

/// Dialog with a half-point slider. Returns the rating, -1 to clear, or null if cancelled.
Future<double?> showRatingDialog(BuildContext context, double? initial, {String? subtitle}) {
  var v = initial ?? 5.0;
  return showDialog<double>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: const Text('Rating'),
        content: SizedBox(
          width: 320,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (subtitle != null)
              Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60)),
            const SizedBox(height: 8),
            Text(formatRating(v), style: const TextStyle(fontSize: 44, fontWeight: FontWeight.bold, color: kLemonColor)),
            Slider(value: v, min: 0.5, max: 10, divisions: 19, onChanged: (x) => setLocal(() => v = x)),
            const Text('Tip: press a number key to rate, then . for a half point',
                style: TextStyle(fontSize: 11, color: Colors.white38)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, -1.0), child: const Text('Clear')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, v), child: const Text('Set')),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------- player bar

class PlayerBar extends StatelessWidget {
  const PlayerBar({
    super.key,
    required this.player,
    required this.search,
    required this.onSearch,
    required this.onRateCurrent,
    required this.onVisualizer,
    this.searchFocus,
    this.onOpenAlbum,
    this.onOpenArtist,
    this.note,
  });

  /// The playing song's note from a playlist (why it's there), shown under its name.
  final String? note;

  /// Double-click on the playing song's title or album: opens its album page. (The cover opens a big preview.)
  final VoidCallback? onOpenAlbum;

  /// Double-click on the playing song's artist name: opens the artist's page.
  final VoidCallback? onOpenArtist;

  final VoidCallback onVisualizer;
  final PlayerController player;
  final TextEditingController search;
  final FocusNode? searchFocus;
  final ValueChanged<String> onSearch;
  final ValueChanged<double?> onRateCurrent;

  @override
  Widget build(BuildContext context) {
    final t = player.current;
    final bar = _bar(context, t);
    // Press anywhere on the bar and move to drag the playing song onto a playlist. The slider, the
    // rating and the search box claim their own drags first, so seeking, rating and selecting text
    // work as before. It's always wrapped (just switched off when nothing plays) so the search box
    // keeps its focus when the first song starts.
    return TrackDraggable(
      key: const ValueKey('now-playing-drag'),
      enabled: t != null,
      tracks: () => [if (t != null) t],
      child: bar,
    );
  }

  Widget _bar(BuildContext context, Track? t) {
    return Container(
      height: 78,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: const Color(0xFF2A2A2C),
      child: Row(children: [
        IconButton(icon: const Icon(Icons.skip_previous), onPressed: player.previous, tooltip: 'Previous'),
        IconButton(
          icon: Icon(player.playing ? Icons.pause_circle_filled : Icons.play_circle_filled),
          iconSize: 38,
          color: kLemonColor,
          onPressed: player.toggle,
          tooltip: 'Play/Pause (space)',
        ),
        IconButton(icon: const Icon(Icons.skip_next), onPressed: player.next, tooltip: 'Next'),
        ShuffleButton(player: player),
        const SizedBox(width: 12),
        if (t != null)
          GestureDetector(
            key: const ValueKey('now-playing-cover'),
            onDoubleTap: () => showCoverPreview(context, t),
            child: ArtworkThumb(path: t.path, size: 56),
          ),
        const SizedBox(width: 12),
        Expanded(
          child: t == null
              ? Center(
                  child: Text(player.error ?? 'Not playing', style: const TextStyle(color: Colors.white38)))
              : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  // Double-click the title or album to open the album's page; the artist's name opens theirs.
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onDoubleTap: onOpenAlbum,
                    child: Column(children: [
                      Text(t.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                      _NowPlayingSubtitle(track: t, onOpenArtist: onOpenArtist),
                      if (note != null)
                        Text(note!,
                            key: const ValueKey('now-playing-note'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5, fontStyle: FontStyle.italic, color: kLemonColor, height: 1.2)),
                    ]),
                  ),
                  PositionSlider(player: player),
                ]),
        ),
        const SizedBox(width: 12),
        if (t != null) ...[
          const Icon(Icons.star_rounded, color: kLemonColor, size: 22),
          SizedBox(
            width: 48,
            height: 40,
            child: Tooltip(
              message: 'Drag up or down to rate',
              child: DragRating(rating: t.rating, onCommit: onRateCurrent, fontSize: 20, align: Alignment.centerLeft),
            ),
          ),
        ],
        IconButton(
          tooltip: 'Visualiser',
          icon: const Icon(Icons.blur_on),
          color: Colors.white70,
          onPressed: onVisualizer,
        ),
        const SizedBox(width: 4),
        SizedBox(
          width: 220,
          child: TextField(
            controller: search,
            focusNode: searchFocus,
            onChanged: onSearch,
            style: const TextStyle(fontSize: 13),
            decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search, size: 18),
              hintText: 'Search',
              border: OutlineInputBorder(),
            ),
          ),
        ),
      ]),
    );
  }
}

/// "Artist — Album" under the playing song's title, with the artist's name as its own double-click target.
class _NowPlayingSubtitle extends StatefulWidget {
  const _NowPlayingSubtitle({required this.track, this.onOpenArtist});
  final Track track;
  final VoidCallback? onOpenArtist;

  @override
  State<_NowPlayingSubtitle> createState() => _NowPlayingSubtitleState();
}

class _NowPlayingSubtitleState extends State<_NowPlayingSubtitle> {
  final _artistTap = DoubleTapGestureRecognizer();

  @override
  void dispose() {
    _artistTap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _artistTap.onDoubleTap = widget.onOpenArtist;
    final artist = widget.track.artist, album = widget.track.album;
    return Text.rich(
      TextSpan(children: [
        if (artist.isNotEmpty) TextSpan(text: artist, recognizer: _artistTap),
        if (artist.isNotEmpty && album.isNotEmpty) const TextSpan(text: ' — '),
        if (album.isNotEmpty) TextSpan(text: album),
      ]),
      key: const ValueKey('now-playing-subtitle'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: Colors.white60, fontSize: 12),
    );
  }
}

class PositionSlider extends StatefulWidget {
  const PositionSlider({super.key, required this.player});
  final PlayerController player;

  @override
  State<PositionSlider> createState() => _PositionSliderState();
}

class _PositionSliderState extends State<PositionSlider> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Duration>(
      stream: widget.player.positionStream,
      builder: (context, snap) {
        final pos = snap.data ?? Duration.zero;
        final dur = widget.player.duration;
        final max = math.max(1.0, dur.inMilliseconds.toDouble());
        final value = (_drag ?? pos.inMilliseconds.toDouble()).clamp(0.0, max);
        const small = TextStyle(fontSize: 11, color: Colors.white54);
        return SizedBox(
          height: 20,
          child: Row(children: [
            SizedBox(width: 44, child: Text(formatDuration(value.round()), style: small, textAlign: TextAlign.right)),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                  overlayShape: SliderComponentShape.noOverlay,
                ),
                child: Slider(
                  value: value,
                  max: max,
                  onChanged: (v) => setState(() => _drag = v),
                  onChangeEnd: (v) {
                    widget.player.seek(Duration(milliseconds: v.round()));
                    setState(() => _drag = null);
                  },
                ),
              ),
            ),
            SizedBox(width: 44, child: Text(formatDuration(dur.inMilliseconds), style: small)),
          ]),
        );
      },
    );
  }
}

/// A big preview of a song's cover, at full resolution, over a dimmed window. Click anywhere or press Esc to close.
Future<void> showCoverPreview(BuildContext context, Track track) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black87,
    builder: (context) => _CoverPreview(track: track),
  );
}

class _CoverPreview extends StatefulWidget {
  const _CoverPreview({required this.track});
  final Track track;

  @override
  State<_CoverPreview> createState() => _CoverPreviewState();
}

class _CoverPreviewState extends State<_CoverPreview> {
  Uint8List? _bytes;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    final path = widget.track.path;
    if (ArtworkCache.has(path)) {
      _bytes = ArtworkCache.peek(path);
      _loaded = true;
    } else {
      ArtworkCache.load(path).then((b) {
        if (mounted) setState(() => (_bytes = b, _loaded = true));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.track;
    final screen = MediaQuery.sizeOf(context);
    // As big as fits, leaving room for the caption underneath.
    final side = (screen.shortestSide - 120).clamp(120.0, 1400.0);
    final Widget art = _bytes != null
        ? Image.memory(_bytes!, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const _NoCover())
        : _loaded
            ? const _NoCover()
            : const SizedBox.shrink();
    return GestureDetector(
      key: const ValueKey('cover-preview'),
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).pop(),
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(width: side, height: side, child: art),
          ),
          const SizedBox(height: 16),
          DefaultTextStyle(
            style: (Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
                .copyWith(color: Colors.white70, fontSize: 14, decoration: TextDecoration.none),
            textAlign: TextAlign.center,
            child: Column(children: [
              Text(t.album.isEmpty ? t.title : t.album,
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
              if (t.artist.isNotEmpty) Text(t.artist),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _NoCover extends StatelessWidget {
  const _NoCover();
  @override
  Widget build(BuildContext context) =>
      Container(color: Colors.white10, child: const Icon(Icons.music_note, color: Colors.white24, size: 120));
}

class ArtworkThumb extends StatefulWidget {
  const ArtworkThumb({super.key, required this.path, this.size = 56, this.radius = 4, this.placeholder});
  final String path;
  final double size;
  final double radius;

  /// Shown while loading and when the file has no art.
  final Widget? placeholder;

  @override
  State<ArtworkThumb> createState() => _ArtworkThumbState();
}

class _ArtworkThumbState extends State<ArtworkThumb> {
  Uint8List? _bytes;
  String? _loadedFor;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ArtworkThumb old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _load();
  }

  Future<void> _load() async {
    final path = widget.path;
    _loadedFor = path;
    if (ArtworkCache.has(path)) {
      _bytes = ArtworkCache.peek(path);
      return;
    }
    _bytes = null;
    final b = await ArtworkCache.load(path);
    if (mounted && _loadedFor == path) setState(() => _bytes = b);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final placeholder = widget.placeholder ??
        Container(color: Colors.white10, child: Icon(Icons.music_note, color: Colors.white24, size: s * 0.5));
    // Decode at the size it's drawn, not the full-size cover in the file.
    // Rounded up to steps of 64 so dragging the size slider doesn't re-decode every frame.
    final px = ((s * MediaQuery.devicePixelRatioOf(context)) / 64).ceil() * 64;
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: SizedBox(
        width: s,
        height: s,
        child: _bytes == null
            ? placeholder
            : Image.memory(_bytes!, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: px,
                errorBuilder: (_, __, ___) => placeholder),
      ),
    );
  }
}

// ---------------------------------------------------------------- browser

class BrowserColumn extends StatelessWidget {
  const BrowserColumn({
    super.key,
    required this.title,
    required this.plural,
    required this.items,
    required this.selected,
    required this.onSelect,
    this.onContextMenu,
  });

  final String title, plural;
  final List<String> items;
  final String? selected;
  final ValueChanged<String?> onSelect;

  /// Right-click on an item (not "All"): selects it, then gets the item and where to open a menu.
  final void Function(String value, Offset position)? onContextMenu;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        height: kRowHeight,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.centerLeft,
        color: const Color(0xFF262628),
        child: Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white70)),
      ),
      Expanded(
        child: ListView.builder(
          itemExtent: kRowHeight,
          itemCount: items.length + 1,
          itemBuilder: (context, i) {
            final value = i == 0 ? null : items[i - 1];
            final label = i == 0 ? 'All (${items.length} $plural)' : value!;
            final sel = value == selected;
            return Listener(
              onPointerDown: (e) {
                onSelect(value);
                if (value != null && onContextMenu != null && isSecondaryClick(e)) {
                  onContextMenu!(value, e.position);
                }
              },
              child: Container(
                color: sel ? kLemonColor.withValues(alpha: 0.28) : null,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                alignment: Alignment.centerLeft,
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, fontWeight: i == 0 ? FontWeight.w600 : FontWeight.normal)),
              ),
            );
          },
        ),
      ),
    ]);
  }
}

// ---------------------------------------------------------------- track table

class _Col {
  const _Col(this.key, this.label, {this.width, this.flex = 0, this.right = false});
  final SortKey key;
  final String label;
  final double? width;
  final int flex;
  final bool right;
}

/// Which columns a [TrackTable] shows.
enum TrackColumns {
  /// The song list: #, Title, Artist, Album, Genre, Year, Time, Rating, Plays, File Path.
  standard,

  /// Under the album grid: #, Title, Artist, Album, Genre, Year, Time, Plays, Rating, Date Added, File Path.
  albums,

  /// The Tracks view: taller rows with each song's cover next to its title.
  tracks;

  double get rowHeight => this == tracks ? kBigRowHeight : kRowHeight;
}

/// Row height in the Tracks view (room for a small cover), and how far its Size slider goes.
const kBigRowHeight = 40.0;
const kMinTrackRowHeight = 28.0;
const kMaxTrackRowHeight = 120.0;

const _standardCols = [
  _Col(SortKey.track, '#', width: 34, right: true),
  _Col(SortKey.title, 'Title', flex: 4),
  _Col(SortKey.artist, 'Artist', flex: 3),
  _Col(SortKey.album, 'Album', flex: 3),
  _Col(SortKey.genre, 'Genre', flex: 2),
  _Col(SortKey.year, 'Year', width: 56, right: true),
  _Col(SortKey.time, 'Time', width: 52, right: true),
  _Col(SortKey.rating, 'Rating', width: 56, right: true),
  _Col(SortKey.albumAverage, 'Album Score', width: 92, right: true),
  _Col(SortKey.plays, 'Plays', width: 48, right: true),
  _Col(SortKey.path, 'File Path', flex: 4),
];

const _albumCols = [
  _Col(SortKey.track, '#', width: 34, right: true),
  _Col(SortKey.title, 'Title', flex: 4),
  _Col(SortKey.artist, 'Artist', flex: 3),
  _Col(SortKey.album, 'Album', flex: 3),
  _Col(SortKey.genre, 'Genre', flex: 2),
  _Col(SortKey.year, 'Year', width: 56, right: true),
  _Col(SortKey.time, 'Time', width: 52, right: true),
  _Col(SortKey.plays, 'Plays', width: 48, right: true),
  _Col(SortKey.rating, 'Rating', width: 56, right: true),
  _Col(SortKey.added, 'Date Added', width: 130),
  _Col(SortKey.path, 'File Path', flex: 4),
];

/// "7/5/2026, 5:43 pm".
String formatDateAdded(int ms) {
  if (ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '${d.month}/${d.day}/${d.year}, $h:$m ${d.hour < 12 ? 'am' : 'pm'}';
}

const _tracksCols = [
  _Col(SortKey.title, 'Title', flex: 4),
  _Col(SortKey.artist, 'Artist', flex: 3),
  _Col(SortKey.album, 'Album', flex: 3),
  _Col(SortKey.genre, 'Genre', flex: 2),
  _Col(SortKey.year, 'Year', width: 56, right: true),
  _Col(SortKey.time, 'Time', width: 52, right: true),
  _Col(SortKey.plays, 'Plays', width: 48, right: true),
  _Col(SortKey.rating, 'Rating', width: 56, right: true),
  _Col(SortKey.albumAverage, 'Album Score', width: 92, right: true),
  _Col(SortKey.added, 'Date Added', width: 130),
  _Col(SortKey.path, 'File Path', flex: 4),
];

const _defaultOrder = {
  TrackColumns.standard: _standardCols,
  TrackColumns.albums: _albumCols,
  TrackColumns.tracks: _tracksCols,
};

/// The settings key that remembers a table's columns.
String columnOrderSettingKey(TrackColumns c) => 'column_order_${c.name}';

/// The columns a table shows, in order, and which ones are hidden.
class ColumnLayout {
  const ColumnLayout(this.order, [this.hidden = const {}, this.widths = const {}]);

  /// Every column of the table, shown or not, left to right.
  final List<SortKey> order;
  final Set<SortKey> hidden;

  /// Widths the person dragged columns to. A column without one keeps its
  /// built-in size (fixed, or sharing the leftover space).
  final Map<SortKey, double> widths;

  static const minWidth = 28.0;
  static const maxWidth = 1200.0;

  List<SortKey> get visible => [for (final k in order) if (!hidden.contains(k)) k];

  /// The default layout of a table: every column shown.
  factory ColumnLayout.standard(TrackColumns c) => ColumnLayout([for (final col in _defaultOrder[c]!) col.key]);

  /// Reads a saved layout ("title:240,-genre,artist,...", where - marks a
  /// hidden column and :240 a dragged width) back for [c]. Unknown names are dropped and any column missing
  /// from the saved list is added, shown, at the end, so a column added in a
  /// later version still appears. Year goes next to Genre instead, where it isn't off past a wide File Path.
  factory ColumnLayout.parse(TrackColumns c, String? saved) {
    final defaults = ColumnLayout.standard(c).order;
    final order = <SortKey>[];
    final hidden = <SortKey>{};
    final widths = <SortKey, double>{};
    for (var name in (saved ?? '').split(',')) {
      name = name.trim();
      final off = name.startsWith('-');
      if (off) name = name.substring(1);
      double? width;
      final colon = name.indexOf(':');
      if (colon >= 0) {
        width = double.tryParse(name.substring(colon + 1));
        name = name.substring(0, colon);
      }
      final k = SortKey.values.where((k) => k.name == name).firstOrNull;
      if (k == null || !defaults.contains(k) || order.contains(k)) continue;
      order.add(k);
      if (off) hidden.add(k);
      if (width != null && width.isFinite) widths[k] = width.clamp(minWidth, maxWidth);
    }
    for (final k in defaults) {
      if (order.contains(k)) continue;
      final genre = order.indexOf(SortKey.genre);
      if (k == SortKey.year && genre >= 0) {
        order.insert(genre + 1, k);
      } else {
        order.add(k);
      }
    }
    // Always keep at least one column showing.
    if (hidden.length == order.length) hidden.remove(order.first);
    return ColumnLayout(order, hidden, widths);
  }

  String serialize() => order.map((k) {
        final w = widths[k];
        return '${hidden.contains(k) ? '-' : ''}${k.name}${w == null ? '' : ':${w.round()}'}';
      }).join(',');

  /// [moved] put where [target] is. Dragging right lands it after the
  /// target, dragging left lands it before.
  ColumnLayout move(SortKey moved, SortKey target) {
    final from = order.indexOf(moved);
    final to = order.indexOf(target);
    if (from < 0 || to < 0 || from == to) return this;
    return ColumnLayout(
        [...order]
          ..removeAt(from)
          ..insert(to, moved),
        hidden,
        widths);
  }

  /// Shows or hides [k]. The last visible column can't be hidden.
  ColumnLayout toggle(SortKey k) {
    if (hidden.contains(k)) return ColumnLayout(order, {...hidden}..remove(k), widths);
    if (visible.length <= 1) return this;
    return ColumnLayout(order, {...hidden, k}, widths);
  }

  /// [k] set to [width] pixels wide.
  ColumnLayout resize(SortKey k, double width) =>
      ColumnLayout(order, hidden, {...widths, k: width.clamp(minWidth, maxWidth).roundToDouble()});
}

String _cell(Track t, SortKey k) => switch (k) {
      SortKey.track => t.trackNo?.toString() ?? '',
      SortKey.title => t.title,
      SortKey.artist => t.artist,
      SortKey.album => t.album,
      SortKey.genre => t.genre,
      SortKey.year => releaseYear(t.year)?.toString() ?? t.year,
      SortKey.time => t.durationMs > 0 ? formatDuration(t.durationMs) : '',
      SortKey.rating => formatRating(t.rating),
      SortKey.plays => t.playCount > 0 ? '${t.playCount}' : '',
      SortKey.added => formatDateAdded(t.dateAdded),
      SortKey.path => t.path,
      SortKey.albumAverage => '', // filled in by TrackTable, which knows the averages
    };

class TrackTable extends StatelessWidget {
  const TrackTable({
    super.key,
    required this.tracks,
    required this.current,
    required this.playing,
    required this.selected,
    required this.sortKey,
    required this.ascending,
    required this.onSort,
    required this.onRowDown,
    required this.scroll,
    required this.onRate,
    this.columns = TrackColumns.standard,
    this.layout,
    this.onLayout,
    this.horizontalScroll,
    this.albumAverages = const {},
    this.rowHeight,
    this.onRowUp,
    this.onPlayRow,
    this.dragTracks,
    this.onDragStarted,
    this.numberRows = false,
  });

  /// Called when the mouse button comes up over a row.
  final void Function(int index)? onRowUp;

  /// Called on a double-click in a row's Rating column, off the number. Double-clicks on the rest of the row are
  /// up to [onRowDown].
  final void Function(int index)? onPlayRow;

  /// The songs a drag from row `index` carries (usually the selection); null turns dragging off.
  final List<Track> Function(int index)? dragTracks;

  /// Called when a drag from a row begins.
  final VoidCallback? onDragStarted;

  /// The # column counts the rows (a playlist in its own order) instead of showing track numbers.
  final bool numberRows;

  /// Row height; null uses [TrackColumns.rowHeight]. The Tracks view's Size slider sets it.
  final double? rowHeight;

  /// Album scores by [albumKeyOf], for the Album Score column (see [albumScores]).
  final Map<String, double> albumAverages;

  final void Function(Track track, double? rating) onRate;
  final TrackColumns columns;

  /// Which columns to show, in what order; null shows the default.
  final ColumnLayout? layout;

  /// Called with the new layout when a header is dragged onto another, a
  /// column is shown or hidden, or the columns are reset.
  final ValueChanged<ColumnLayout>? onLayout;

  ColumnLayout get _layout => layout ?? ColumnLayout.standard(columns);

  /// Controller for sideways scrolling; give each table on screen its own.
  final ScrollController? horizontalScroll;

  List<_Col> get _cols {
    final all = _defaultOrder[columns]!;
    final keys = _layout.visible;
    return [
      for (final k in keys)
        for (final c in all)
          if (c.key == k) c,
    ];
  }

  List<SortKey> get _keys => [for (final c in _cols) c.key];

  /// Sideways scrolling, when dragged columns are wider than the window.
  ScrollController get _hScroll => horizontalScroll ?? _fallbackHScroll;
  static final _fallbackHScroll = ScrollController();

  final List<Track> tracks;
  final Track? current;
  final bool playing;
  final Set<int> selected;
  final SortKey? sortKey;
  final bool ascending;
  final ValueChanged<SortKey> onSort;
  final void Function(int index, PointerDownEvent event) onRowDown;
  final ScrollController scroll;

  double? _widthOf(_Col c) => _layout.widths[c.key] ?? c.width;

  /// The columns whose names open a page when double-clicked.
  static const pageColumns = {SortKey.artist, SortKey.album, SortKey.genre};

  /// The last press on an artist, album or genre cell (or a song's cover in the Tracks view, which counts as its
  /// album), so the row under it knows which one was clicked.
  static (int, Duration, SortKey)? _lastCellDown;

  /// Which of [pageColumns] the press [e] landed on, or null for anywhere else in the row.
  static SortKey? pressedColumn(PointerDownEvent e) {
    final d = _lastCellDown;
    return d != null && d.$1 == e.pointer && d.$2 == e.timeStamp ? d.$3 : null;
  }

  Widget _pageCell(SortKey key, Widget cell) => pageColumns.contains(key)
      ? Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => _lastCellDown = (e.pointer, e.timeStamp, key),
          child: cell,
        )
      : cell;

  /// A cell's text. An artist, album or genre name only counts as a link where the name itself is: the blank
  /// space after it is ordinary row, so double-clicking there plays the song. Hovering the name underlines it.
  Widget _cellText(SortKey key, String text, TextStyle style, {bool right = false}) {
    final label = Text(text,
        maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: right ? TextAlign.right : TextAlign.left, style: style);
    if (!pageColumns.contains(key) || text.isEmpty) return label;
    return Align(
      alignment: right ? Alignment.centerRight : Alignment.centerLeft,
      child: _pageCell(key, _PageName(text: text, style: style, right: right)),
    );
  }

  /// How wide the table must be before it scrolls sideways: fixed columns at
  /// their width, columns that share the leftover space at least 60 each.
  double get _minTableWidth {
    var w = 22.0 + 8;
    for (final c in _cols) {
      w += _widthOf(c) ?? 60;
    }
    return w;
  }

  Widget _cells({required Widget Function(_Col) build, Widget? lead}) {
    return Row(children: [
      SizedBox(width: 22, child: lead),
      for (final c in _cols)
        if (_widthOf(c) case final w?)
          SizedBox(width: w, child: build(c))
        else
          Expanded(flex: c.flex, child: build(c)),
      const SizedBox(width: 8),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final need = _minTableWidth;
      if (!box.hasBoundedWidth || need <= box.maxWidth) return _table(context);
      // Columns dragged wider than the window: scroll the whole table sideways.
      return Scrollbar(
        controller: _hScroll,
        child: SingleChildScrollView(
          controller: _hScroll,
          scrollDirection: Axis.horizontal,
          child: SizedBox(width: need, child: _table(context)),
        ),
      );
    });
  }

  Widget _table(BuildContext context) {
    const style = TextStyle(fontSize: 12);
    return Column(children: [
      Container(
        height: kRowHeight + 2,
        color: const Color(0xFF262628),
        child: _cells(build: (c) {
          final active = c.key == sortKey;
          final label = InkWell(
            onTap: () => onSort(c.key),
            onSecondaryTapUp: onLayout == null ? null : (d) => _headerMenu(context, d.globalPosition),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisAlignment: c.right ? MainAxisAlignment.end : MainAxisAlignment.start,
                children: [
                  Flexible(
                    child: Text(c.label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: active ? kLemonColor : Colors.white70)),
                  ),
                  if (active) Icon(ascending ? Icons.arrow_drop_up : Icons.arrow_drop_down, size: 16, color: kLemonColor),
                ],
              ),
            ),
          );
          if (onLayout == null) return label;
          return Stack(children: [
            Positioned.fill(
              child: _ReorderableHeader(
                col: c,
                keys: _keys,
                onMove: (moved) => onLayout!(_layout.move(moved, c.key)),
                child: label,
              ),
            ),
            // Drag the right edge to change the column's width.
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              width: 7,
              child: _ResizeHandle(onResize: (w) => onLayout!(_layout.resize(c.key, w))),
            ),
          ]);
        }),
      ),
      Expanded(
        child: ListView.builder(
          controller: scroll,
          itemExtent: rowHeight ?? columns.rowHeight,
          itemCount: tracks.length,
          itemBuilder: (context, i) {
            final t = tracks[i];
            final sel = selected.contains(t.id);
            final isCurrent = current != null && current!.id == t.id;
            final row = Listener(
              onPointerDown: (e) => onRowDown(i, e),
              onPointerUp: onRowUp == null ? null : (_) => onRowUp!(i),
              child: Container(
                // Never null: a Container without a color builds a different tree, so selecting the row would
                // rebuild its rating from scratch and drop the drag that had just started on it.
                color: sel
                    ? kLemonColor.withValues(alpha: 0.28)
                    : (i.isOdd ? Colors.white.withValues(alpha: 0.03) : Colors.transparent),
                child: _cells(
                  lead: isCurrent
                      ? Icon(playing ? Icons.volume_up : Icons.volume_mute, size: 14, color: kLemonColor)
                      : null,
                  build: (c) => c.key == SortKey.rating
                      ? DragRating(
                          rating: t.rating,
                          onCommit: (v) => onRate(t, v),
                          onPlay: onPlayRow == null ? null : () => onPlayRow!(i))
                      : columns == TrackColumns.tracks && c.key == SortKey.title
                      ? Row(children: [
                          // The cover counts as the album: double-click it for the album's page.
                          _pageCell(SortKey.album,
                              ArtworkThumb(path: t.path, size: (rowHeight ?? kBigRowHeight) - 8, radius: 3)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: style.copyWith(
                                    fontSize: 13, fontWeight: FontWeight.w500, color: isCurrent ? kLemonColor : null)),
                          ),
                        ])
                      : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: _cellText(
                      c.key,
                      c.key == SortKey.albumAverage
                          ? (albumAverages[albumKeyOf(t)]?.toStringAsFixed(1) ?? '')
                          : numberRows && c.key == SortKey.track
                          ? '${i + 1}'
                          : _cell(t, c.key),
                      c.key == SortKey.rating
                          ? style.copyWith(color: kLemonColor, fontWeight: FontWeight.w600)
                          // Quiet on purpose: it's about the album, not this song.
                          : c.key == SortKey.albumAverage
                          ? style.copyWith(fontSize: 11, color: Colors.white38)
                          : (isCurrent ? style.copyWith(color: kLemonColor) : style),
                      right: c.right,
                    ),
                  ),
                ),
              ),
            );
            // Hold and move a row (or one of several selected rows) to drag the songs onto a playlist.
            final drag = dragTracks;
            return drag == null
                ? row
                : TrackDraggable(tracks: () => drag(i), onDragStarted: onDragStarted, child: row);
          },
        ),
      ),
    ]);
  }
}

/// An artist, album or genre name in a song row: a pointer cursor and an underline on hover show that
/// double-clicking it opens the page.
class _PageName extends StatefulWidget {
  const _PageName({required this.text, required this.style, this.right = false});
  final String text;
  final TextStyle style;
  final bool right;

  @override
  State<_PageName> createState() => _PageNameState();
}

class _PageNameState extends State<_PageName> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Text(
          widget.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: widget.right ? TextAlign.right : TextAlign.left,
          style: _hover
              ? widget.style.copyWith(decoration: TextDecoration.underline, decorationColor: widget.style.color)
              : widget.style,
        ),
      );
}

extension on TrackTable {
  /// Right-click on a header: tick columns to show or hide them, or reset.
  Future<void> _headerMenu(BuildContext context, Offset at) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final layout = _layout;
    final pick = await showMenu<Object>(
      context: context,
      position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        for (final c in _defaultOrder[columns]!)
          CheckedPopupMenuItem<Object>(
            value: c.key,
            checked: !layout.hidden.contains(c.key),
            height: 32,
            child: Text(c.key == SortKey.track ? 'Track Number' : c.label),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem<Object>(value: 'reset', height: 32, child: Text('Reset Columns')),
      ],
    );
    if (pick == 'reset') {
      onLayout?.call(ColumnLayout.standard(columns));
    } else if (pick is SortKey) {
      onLayout?.call(layout.toggle(pick));
    }
  }
}

/// The grab strip at a header's right edge. Dragging it sets the column's
/// width; the starting width is read from the header it sits in.
class _ResizeHandle extends StatefulWidget {
  const _ResizeHandle({required this.onResize});
  final ValueChanged<double> onResize;

  @override
  State<_ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<_ResizeHandle> {
  double _start = 0, _dx = 0;
  bool _hover = false, _dragging = false;

  @override
  Widget build(BuildContext context) {
    final lit = _hover || _dragging;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) {
          // The handle fills the header cell's height at its right edge, so
          // the cell is this handle's parent Stack.
          final cell = context.findAncestorRenderObjectOfType<RenderStack>();
          setState(() {
            _start = cell?.size.width ?? 80;
            _dx = 0;
            _dragging = true;
          });
        },
        onHorizontalDragUpdate: (d) {
          _dx += d.delta.dx;
          widget.onResize(_start + _dx);
        },
        onHorizontalDragEnd: (_) => setState(() => _dragging = false),
        onHorizontalDragCancel: () => setState(() => _dragging = false),
        child: Align(
          alignment: Alignment.centerRight,
          child: Container(
            width: lit ? 2 : 1,
            margin: const EdgeInsets.symmetric(vertical: 5),
            color: lit ? kLemonColor : Colors.white12,
          ),
        ),
      ),
    );
  }
}

/// A column header that can be dragged sideways onto another header to move
/// that column. While a header is dragged over this one, a lemon bar shows
/// which side it will land on.
class _ReorderableHeader extends StatelessWidget {
  const _ReorderableHeader({required this.col, required this.keys, required this.onMove, required this.child});

  final _Col col;
  final List<SortKey> keys;
  final ValueChanged<SortKey> onMove;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DragTarget<SortKey>(
      onWillAcceptWithDetails: (d) => d.data != col.key,
      onAcceptWithDetails: (d) => onMove(d.data),
      builder: (context, candidates, _) {
        final moving = candidates.whereType<SortKey>().firstOrNull;
        // Coming from the left lands after this column, from the right before it.
        final after = moving != null && keys.indexOf(moving) < keys.indexOf(col.key);
        final bar = BorderSide(color: kLemonColor, width: 2);
        return Container(
          decoration: BoxDecoration(
            border: moving == null ? null : Border(left: after ? BorderSide.none : bar, right: after ? bar : BorderSide.none),
          ),
          child: SlopDraggable<SortKey>(
            data: col.key,
            axis: Axis.horizontal,
            dragAnchorStrategy: pointerDragAnchorStrategy,
            feedback: Material(
              color: const Color(0xFF3A3A3C),
              elevation: 4,
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Text(col.label,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: kLemonColor)),
              ),
            ),
            childWhenDragging: Opacity(opacity: 0.35, child: child),
            child: MouseRegion(cursor: SystemMouseCursors.grab, child: child),
          ),
        );
      },
    );
  }
}

bool isSecondaryClick(PointerDownEvent e) => (e.buttons & kSecondaryMouseButton) != 0;

// ---------------------------------------------------------------- sidebar

enum Section { music, playlist, timeline, duplicates, soulseek, downloads }

/// How wide the main sidebar starts out, and how far dragging its edge can take it.
const kDefaultSidebarWidth = 200.0;
const kMinSidebarWidth = 150.0;
const kMaxSidebarWidth = 420.0;

class Sidebar extends StatelessWidget {
  const Sidebar({
    super.key,
    required this.library,
    required this.onChooseFolder,
    required this.section,
    required this.onSection,
    required this.onSettings,
    this.downloadsActive = 0,
    this.soulseekConnected = false,
    this.playlists,
  });
  final LibraryStore library;
  final VoidCallback onChooseFolder;
  final Section section;
  final ValueChanged<Section> onSection;
  final VoidCallback onSettings;
  final int downloadsActive;
  final bool soulseekConnected;
  final Widget? playlists;

  Widget _item(IconData icon, String label, Section s, {String? trailing, Color? dot}) {
    final sel = s == section;
    return GestureDetector(
      onTap: () => onSection(s),
      child: Container(
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
            color: sel ? kLemonColor.withValues(alpha: 0.18) : null, borderRadius: BorderRadius.circular(6)),
        child: Row(children: [
          Icon(icon, size: 16, color: sel ? kLemonColor : Colors.white60),
          const SizedBox(width: 8),
          Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
          if (dot != null) Icon(Icons.circle, size: 7, color: dot),
          if (trailing != null) Text(trailing, style: const TextStyle(fontSize: 11, color: Colors.white54)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const header = TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white38, letterSpacing: 1);
    return Container(
      color: const Color(0xFF232325),
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('LIBRARY', style: header),
        const SizedBox(height: 6),
        _item(Icons.library_music, 'Music', Section.music, trailing: '${library.tracks.length}'),
        _item(Icons.show_chart, 'Timeline', Section.timeline),
        _item(Icons.content_copy, 'Duplicates', Section.duplicates),
        const SizedBox(height: 14),
        const Text('SOULSEEK', style: header),
        const SizedBox(height: 6),
        _item(Icons.travel_explore, 'Search', Section.soulseek,
            dot: soulseekConnected ? Colors.greenAccent : Colors.white24),
        _item(Icons.download, 'Downloads', Section.downloads,
            trailing: downloadsActive > 0 ? '$downloadsActive' : null),
        const SizedBox(height: 14),
        Expanded(child: playlists ?? const SizedBox()),
        if (library.tracks.isNotEmpty) LibraryCompletion(rated: library.ratedCount, total: library.tracks.length),
        if (library.scanning) ...[
          Text(
              library.scanTotal == 0
                  ? 'Looking for music…'
                  : 'Reading ${library.scanDone} of ${library.scanTotal}',
              style: const TextStyle(fontSize: 11, color: Colors.white54)),
          const SizedBox(height: 4),
          LinearProgressIndicator(
              value: library.scanTotal == 0 ? null : library.scanDone / library.scanTotal, minHeight: 3),
          const SizedBox(height: 8),
        ],
        if (library.lastError != null)
          Text(library.lastError!, style: const TextStyle(fontSize: 11, color: Colors.redAccent)),
        Text(library.musicFolder ?? 'No music folder chosen',
            maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.white38)),
        Row(children: [
          IconButton(tooltip: 'Choose music folder', icon: const Icon(Icons.folder_open, size: 18), onPressed: onChooseFolder),
          const Spacer(),
          IconButton(
            tooltip: 'Rescan',
            icon: const Icon(Icons.refresh, size: 18),
            onPressed: library.musicFolder == null || library.scanning ? null : library.scan,
          ),
          IconButton(tooltip: 'Settings', icon: const Icon(Icons.settings, size: 18), onPressed: onSettings),
        ]),
      ]),
    );
  }
}

/// The line under a library completion meter, e.g. "1,204 to go to 25%".
String completionDetail(int rated, int total) {
  if (total == 0) return '';
  if (rated >= total) return 'Every song rated';
  for (final m in kLibraryMilestones) {
    final needed = (m * total + 99) ~/ 100; // songs needed to reach m percent
    if (rated < needed) return '${groupThousands(needed - rated)} to go to $m%';
  }
  return '${groupThousands(total - rated)} to go';
}

/// The percentage rated, as shown: whole numbers, rounded down.
String completionPercent(int rated, int total) {
  if (total == 0) return '0%';
  final pct = rated * 100 ~/ total; // rounded down, so it never claims a milestone early
  return rated > 0 && pct == 0 ? '<1%' : '$pct%';
}

/// 12504 -> "12,504".
String groupThousands(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// How much of the library has been rated: a bar with a tick at each milestone (see [kLibraryMilestones]).
class LibraryCompletion extends StatelessWidget {
  const LibraryCompletion({super.key, required this.rated, required this.total});
  final int rated, total;

  @override
  Widget build(BuildContext context) {
    final value = total == 0 ? 0.0 : rated / total;
    return Tooltip(
      message: '${groupThousands(rated)} of ${groupThousands(total)} songs rated',
      waitDuration: const Duration(milliseconds: 400),
      child: Padding(
        key: const ValueKey('library-completion'),
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Text('RATED',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white38, letterSpacing: 1)),
            const Spacer(),
            Text(completionPercent(rated, total),
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: kLemonColor)),
          ]),
          const SizedBox(height: 5),
          SizedBox(
            height: 6,
            child: CustomPaint(painter: _CompletionPainter(value)),
          ),
          const SizedBox(height: 4),
          Text(completionDetail(rated, total), style: const TextStyle(fontSize: 11, color: Colors.white54)),
        ]),
      ),
    );
  }
}

class _CompletionPainter extends CustomPainter {
  _CompletionPainter(this.value);
  final double value;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Radius.circular(size.height / 2);
    final track = RRect.fromRectAndRadius(Offset.zero & size, r);
    canvas.drawRRect(track, Paint()..color = Colors.white12);
    final v = value.clamp(0.0, 1.0);
    if (v > 0) {
      canvas.save();
      canvas.clipRRect(track);
      canvas.drawRect(Rect.fromLTWH(0, 0, size.width * v, size.height), Paint()..color = kLemonColor);
      canvas.restore();
    }
    // A notch at each milestone still ahead; passed ones disappear into the bar.
    final notch = Paint()..color = Colors.white38;
    for (final m in kLibraryMilestones) {
      if (m >= 100 || m / 100 <= v) continue;
      final x = size.width * m / 100;
      canvas.drawRect(Rect.fromLTWH(x - 0.5, 0, 1, size.height), notch);
    }
  }

  @override
  bool shouldRepaint(_CompletionPainter old) => old.value != value;
}

// ---------------------------------------------------------------- drag-to-rate

/// Shows a rating number. Press on it and drag up/down to change it in
/// half-point steps; it's saved when you let go. Drag to the bottom, or
/// double-click it, to clear. In a song list ([onPlay] set), only the number
/// itself clears: double-clicking the space around it, or the dot of an unrated
/// song, plays the song like the rest of its row.
class DragRating extends StatefulWidget {
  const DragRating({
    super.key,
    required this.rating,
    required this.onCommit,
    this.onPlay,
    this.fontSize = 12,
    this.align = Alignment.centerRight,
    this.pixelsPerStep = 7,
  });

  final double? rating;
  final ValueChanged<double?> onCommit;

  /// Called on a double-click that isn't on a rating number.
  final VoidCallback? onPlay;
  final double fontSize;
  final Alignment align;
  final double pixelsPerStep;

  /// The last press that landed on a rating number, so the song row under it
  /// can tell and leave double-clicks there to [DragRating], which knows a
  /// double-click from a click followed by a drag.
  static (int, Duration)? _lastDown;

  static bool pressedOnRating(PointerDownEvent e) => _lastDown == (e.pointer, e.timeStamp);

  @override
  State<DragRating> createState() => _DragRatingState();
}

/// How far to drag per half-point.
abstract final class DragRatingStep {
  /// The pixels per half-point that fit [steps] steps into [room] pixels,
  /// never looser than [normal] and never so tight it can't be steered.
  static double fit(double normal, double room, double steps) {
    if (steps <= 0) return normal;
    return (room / steps).clamp(2.0, normal).toDouble();
  }
}

class _DragRatingState extends State<DragRating> {
  double? _live; // 0 = cleared, while dragging
  double _startY = 0, _startValue = 0;
  // Pixels per half-point going up and going down. Normally pixelsPerStep, but
  // tighter when the window edge is too close to reach 10 (or clear) at that
  // pace, e.g. the now-playing rating that sits right under the top of the screen.
  double _upPx = 7, _downPx = 7;

  void _start(Offset global) {
    _startY = global.dy;
    _startValue = widget.rating ?? 5;
    final height = MediaQuery.maybeSizeOf(context)?.height ?? double.infinity;
    const margin = 6.0; // leave a little slack before the edge
    _upPx = DragRatingStep.fit(widget.pixelsPerStep, global.dy - margin, (10 - _startValue) / 0.5);
    _downPx = DragRatingStep.fit(widget.pixelsPerStep, height - global.dy - margin, _startValue / 0.5);
    setState(() => _live = _startValue);
  }

  void _update(Offset global) {
    final delta = _startY - global.dy;
    final steps = (delta / (delta >= 0 ? _upPx : _downPx)).round();
    final v = (_startValue + steps * 0.5).clamp(0.0, 10.0);
    if (v != _live) setState(() => _live = v);
  }

  void _end() {
    final v = _live;
    if (v == 10) {
      // The party starts from this number.
      final box = context.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) Confetti.noteOrigin(box.localToGlobal(box.size.center(Offset.zero)));
    }
    setState(() => _live = null);
    if (v == null) return;
    final value = v <= 0 ? null : v;
    // With Shift held the rating goes to every selected song, so commit even
    // when this one already has that value.
    if (value != widget.rating || HardwareKeyboard.instance.isShiftPressed) widget.onCommit(value);
  }

  final _number = GlobalKey();
  bool _onNumber = false; // where the second click of a double-click landed

  void _doubleTapDown(TapDownDetails d) {
    final box = _number.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final x = box.globalToLocal(d.globalPosition).dx;
    const slack = 4.0;
    _onNumber = widget.rating != null && x >= -slack && x <= box.size.width + slack;
  }

  void _doubleTap() {
    final play = widget.onPlay;
    // Shift always means rating (the whole selection), never playing.
    if (play != null && !_onNumber && !HardwareKeyboard.instance.isShiftPressed) return play();
    if (widget.rating != null || HardwareKeyboard.instance.isShiftPressed) widget.onCommit(null);
  }

  @override
  Widget build(BuildContext context) {
    final dragging = _live != null;
    final shown = dragging ? (_live! <= 0 ? null : _live) : widget.rating;
    final text = shown == null ? (dragging ? '–' : '·') : formatRating(shown);
    return Listener(
      onPointerDown: (e) => DragRating._lastDown = (e.pointer, e.timeStamp),
      child: MouseRegion(
      cursor: SystemMouseCursors.resizeUpDown,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTapDown: _doubleTapDown,
        onDoubleTap: _doubleTap,
        onVerticalDragStart: (d) => _start(d.globalPosition),
        onVerticalDragUpdate: (d) => _update(d.globalPosition),
        onVerticalDragEnd: (_) => _end(),
        onVerticalDragCancel: () => setState(() => _live = null),
        child: Container(
          alignment: widget.align,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: dragging
              ? BoxDecoration(color: kLemonColor.withValues(alpha: 0.25), borderRadius: BorderRadius.circular(4))
              : null,
          child: Text(
            text,
            key: _number,
            style: TextStyle(
              fontSize: widget.fontSize,
              fontWeight: FontWeight.w700,
              color: shown == null && !dragging ? Colors.white24 : kLemonColor,
            ),
          ),
        ),
      ),
      ),
    );
  }
}
