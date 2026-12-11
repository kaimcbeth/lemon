import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../id3.dart';
import '../library.dart';
import '../player.dart';

const kLemonColor = Color(0xFFF5D90A);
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
  });

  final PlayerController player;
  final TextEditingController search;
  final ValueChanged<String> onSearch;
  final VoidCallback onRateCurrent;

  @override
  Widget build(BuildContext context) {
    final t = player.current;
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
        const SizedBox(width: 12),
        if (t != null) ArtworkThumb(path: t.path, size: 56),
        const SizedBox(width: 12),
        Expanded(
          child: t == null
              ? Center(
                  child: Text(player.error ?? 'Not playing', style: const TextStyle(color: Colors.white38)))
              : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(t.title,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text([t.artist, t.album].where((s) => s.isNotEmpty).join(' — '),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60, fontSize: 12)),
                  PositionSlider(player: player),
                ]),
        ),
        const SizedBox(width: 12),
        if (t != null)
          TextButton(
            onPressed: onRateCurrent,
            child: Text(t.rating == null ? 'Rate' : '★ ${formatRating(t.rating)}',
                style: const TextStyle(fontSize: 18, color: kLemonColor, fontWeight: FontWeight.bold)),
          ),
        const SizedBox(width: 8),
        SizedBox(
          width: 220,
          child: TextField(
            controller: search,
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

class ArtworkThumb extends StatefulWidget {
  const ArtworkThumb({super.key, required this.path, this.size = 56});
  final String path;
  final double size;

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
    final b = await loadArtwork(path);
    if (mounted && _loadedFor == path) setState(() => _bytes = b);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        width: s,
        height: s,
        child: _bytes == null
            ? Container(color: Colors.white10, child: Icon(Icons.music_note, color: Colors.white24, size: s * 0.5))
            : Image.memory(_bytes!, fit: BoxFit.cover, gaplessPlayback: true,
                errorBuilder: (_, __, ___) => Container(color: Colors.white10)),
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
  });

  final String title, plural;
  final List<String> items;
  final String? selected;
  final ValueChanged<String?> onSelect;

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
              onPointerDown: (_) => onSelect(value),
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

const _cols = [
  _Col(SortKey.track, '#', width: 34, right: true),
  _Col(SortKey.title, 'Title', flex: 4),
  _Col(SortKey.artist, 'Artist', flex: 3),
  _Col(SortKey.album, 'Album', flex: 3),
  _Col(SortKey.genre, 'Genre', flex: 2),
  _Col(SortKey.time, 'Time', width: 52, right: true),
  _Col(SortKey.rating, 'Rating', width: 56, right: true),
  _Col(SortKey.plays, 'Plays', width: 48, right: true),
];

String _cell(Track t, SortKey k) => switch (k) {
      SortKey.track => t.trackNo?.toString() ?? '',
      SortKey.title => t.title,
      SortKey.artist => t.artist,
      SortKey.album => t.album,
      SortKey.genre => t.genre,
      SortKey.time => t.durationMs > 0 ? formatDuration(t.durationMs) : '',
      SortKey.rating => formatRating(t.rating),
      SortKey.plays => t.playCount > 0 ? '${t.playCount}' : '',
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
  });

  final List<Track> tracks;
  final Track? current;
  final bool playing;
  final Set<int> selected;
  final SortKey sortKey;
  final bool ascending;
  final ValueChanged<SortKey> onSort;
  final void Function(int index, PointerDownEvent event) onRowDown;
  final ScrollController scroll;

  Widget _cells({required Widget Function(_Col) build, Widget? lead}) {
    return Row(children: [
      SizedBox(width: 22, child: lead),
      for (final c in _cols)
        if (c.width != null)
          SizedBox(width: c.width, child: build(c))
        else
          Expanded(flex: c.flex, child: build(c)),
      const SizedBox(width: 8),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(fontSize: 12);
    return Column(children: [
      Container(
        height: kRowHeight + 2,
        color: const Color(0xFF262628),
        child: _cells(build: (c) {
          final active = c.key == sortKey;
          return InkWell(
            onTap: () => onSort(c.key),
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
        }),
      ),
      Expanded(
        child: ListView.builder(
          controller: scroll,
          itemExtent: kRowHeight,
          itemCount: tracks.length,
          itemBuilder: (context, i) {
            final t = tracks[i];
            final sel = selected.contains(t.id);
            final isCurrent = current != null && current!.id == t.id;
            return Listener(
              onPointerDown: (e) => onRowDown(i, e),
              child: Container(
                color: sel
                    ? kLemonColor.withValues(alpha: 0.28)
                    : (i.isOdd ? Colors.white.withValues(alpha: 0.03) : null),
                child: _cells(
                  lead: isCurrent
                      ? Icon(playing ? Icons.volume_up : Icons.volume_mute, size: 14, color: kLemonColor)
                      : null,
                  build: (c) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      _cell(t, c.key),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: c.right ? TextAlign.right : TextAlign.left,
                      style: c.key == SortKey.rating
                          ? style.copyWith(color: kLemonColor, fontWeight: FontWeight.w600)
                          : (isCurrent ? style.copyWith(color: kLemonColor) : style),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ]);
  }
}

bool isSecondaryClick(PointerDownEvent e) => (e.buttons & kSecondaryMouseButton) != 0;

// ---------------------------------------------------------------- sidebar

class Sidebar extends StatelessWidget {
  const Sidebar({super.key, required this.library, required this.onChooseFolder});
  final LibraryStore library;
  final VoidCallback onChooseFolder;

  @override
  Widget build(BuildContext context) {
    const header = TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white38, letterSpacing: 1);
    return Container(
      color: const Color(0xFF232325),
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('LIBRARY', style: header),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
              color: kLemonColor.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(6)),
          child: Row(children: [
            const Icon(Icons.library_music, size: 16, color: kLemonColor),
            const SizedBox(width: 8),
            Expanded(child: Text('Music', style: const TextStyle(fontSize: 13))),
            Text('${library.tracks.length}', style: const TextStyle(fontSize: 11, color: Colors.white54)),
          ]),
        ),
        const SizedBox(height: 18),
        const Text('PLAYLISTS', style: header),
        const SizedBox(height: 6),
        const Text('Coming in step 3', style: TextStyle(fontSize: 12, color: Colors.white30)),
        const Spacer(),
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
            maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.white38)),
        const SizedBox(height: 4),
        Row(children: [
          Expanded(child: TextButton(onPressed: onChooseFolder, child: const Text('Choose Folder…'))),
          IconButton(
            tooltip: 'Rescan',
            icon: const Icon(Icons.refresh, size: 18),
            onPressed: library.musicFolder == null || library.scanning ? null : library.scan,
          ),
        ]),
      ]),
    );
  }
}
