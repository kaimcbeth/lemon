import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../artist_photos.dart';
import '../downloads.dart';
import '../youtube.dart';
import '../library.dart';
import '../soulseek/client.dart';
import '../soulseek/protocol.dart';
import '../soulseek/search_covers.dart';
import '../tags.dart';
import '../updater.dart';
import 'soulseek_sign_in.dart';
import 'fetch_genres_dialog.dart';
import 'walkthrough.dart';
import 'widgets.dart';

const _audioExt = {'mp3', 'flac', 'm4a', 'ogg', 'opus', 'wav', 'aiff', 'aif', 'wma', 'ape', 'wv', 'alac', 'aac'};
const _lossless = {'flac', 'wav', 'aiff', 'aif', 'ape', 'wv', 'alac'};

String formatSize(int bytes) {
  if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(1)} GB';
  if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(0)} MB';
  return '${(bytes / 1024).toStringAsFixed(0)} KB';
}

String formatSpeed(int bytesPerSec) =>
    bytesPerSec <= 0 ? '' : (bytesPerSec >= 1 << 20 ? '${(bytesPerSec / (1 << 20)).toStringAsFixed(1)} MB/s' : '${bytesPerSec ~/ 1024} KB/s');

/// One user's folder from the search results: usually an album.
class AlbumResult {
  AlbumResult(this.user, this.folder, this.files, this.freeSlot, this.speed, this.queue);
  final String user, folder;
  final List<SlskFile> files;
  final bool freeSlot;
  final int speed, queue;

  String get name {
    final parts = folder.split('\\').where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) return '(top folder)';
    final last = parts.last;
    // "CD1"/"Disc 2" folders read better with their parent's name.
    if (parts.length > 1 && RegExp(r'^(cd|disc|disk)\s*\d+$', caseSensitive: false).hasMatch(last)) {
      return '${parts[parts.length - 2]} – $last';
    }
    return last;
  }

  int get totalSize => files.fold(0, (a, f) => a + f.size);

  String get quality {
    final exts = files.map((f) => f.extension).toSet();
    if (exts.length == 1 && _lossless.contains(exts.first)) return exts.first.toUpperCase();
    final rates = files.map((f) => f.bitrate).whereType<int>().toList();
    final ext = exts.length == 1 ? exts.first.toUpperCase() : 'Mixed';
    if (rates.isEmpty) return ext;
    final lo = rates.reduce(math.min), hi = rates.reduce(math.max);
    return lo == hi ? '$ext $lo' : '$ext $lo–$hi';
  }

  /// The format to filter by: FLAC, WAV…, "MP3 320", "MP3" (under 320),
  /// another file type, or "Mixed" when a folder has several.
  String get format {
    final exts = files.map((f) => f.extension).toSet();
    if (exts.length != 1) return 'Mixed';
    final ext = exts.first;
    if (ext == 'mp3') {
      final rates = files.map((f) => f.bitrate).whereType<int>().toList();
      return rates.isNotEmpty && rates.every((r) => r >= 320) ? 'MP3 320' : 'MP3';
    }
    return ext.toUpperCase();
  }

  /// For sorting by quality: lossless first (higher bit depth and sample rate
  /// ahead), then by the lowest bitrate in the folder.
  int get qualityRank {
    if (files.isEmpty) return 0;
    if (files.every((f) => _lossless.contains(f.extension))) {
      final depth = files.map((f) => f.bitDepth ?? 16).reduce(math.min);
      final rate = files.map((f) => f.sampleRate ?? 44100).reduce(math.min);
      return 1000000 + depth * 1000 + rate ~/ 1000;
    }
    return files.map((f) => f.bitrate ?? 0).reduce(math.min);
  }

  /// Higher is better: free slot, fast, lots of tracks, decent quality.
  double get score {
    var s = 0.0;
    if (freeSlot) s += 1e6;
    s += math.min(speed, 5 << 20) / 50.0;
    s += files.length * 2000.0;
    s -= queue * 3000.0;
    final rates = files.map((f) => f.bitrate ?? (_lossless.contains(f.extension) ? 1000 : 0));
    if (rates.isNotEmpty && rates.every((r) => r >= 128)) s += 20000;
    return s;
  }
}

List<AlbumResult> groupResults(SearchSession s) {
  final out = <AlbumResult>[];
  for (final r in s.responses) {
    final byFolder = <String, List<SlskFile>>{};
    for (final f in r.files) {
      if (!_audioExt.contains(f.extension)) continue;
      (byFolder[f.folder] ??= []).add(f);
    }
    byFolder.forEach((folder, files) {
      files.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      out.add(AlbumResult(r.user, folder, files, r.freeSlot, r.speed, r.queue));
    });
  }
  out.sort((a, b) => b.score.compareTo(a.score));
  return out;
}

enum ResultSort {
  best('Best match'),
  quality('Best quality'),
  speed('Fastest'),
  smallest('Smallest'),
  mostFiles('Most files');

  const ResultSort(this.label);
  final String label;

  static ResultSort parse(String? name) => values.where((v) => v.name == name).firstOrNull ?? best;
}

/// Formats in [results], most common first: the choices for the format filter.
List<String> resultFormats(List<AlbumResult> results) {
  final counts = <String, int>{};
  for (final r in results) {
    counts[r.format] = (counts[r.format] ?? 0) + 1;
  }
  return counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!));
}

/// Keeps only [formats] (all when empty) and orders by [sort]. Ties keep the
/// best-match order, so free slots and fast people still come first.
List<AlbumResult> arrangeResults(List<AlbumResult> results, Set<String> formats, ResultSort sort) {
  final out = formats.isEmpty ? List.of(results) : results.where((r) => formats.contains(r.format)).toList();
  final best = {for (var i = 0; i < results.length; i++) results[i]: i};
  int tie(AlbumResult a, AlbumResult b) => best[a]!.compareTo(best[b]!);
  int by(int c, AlbumResult a, AlbumResult b) => c != 0 ? c : tie(a, b);
  switch (sort) {
    case ResultSort.best:
      break;
    case ResultSort.quality:
      out.sort((a, b) => by(b.qualityRank.compareTo(a.qualityRank), a, b));
    case ResultSort.speed:
      out.sort((a, b) => by(b.speed.compareTo(a.speed), a, b));
    case ResultSort.smallest:
      out.sort((a, b) => by(a.totalSize.compareTo(b.totalSize), a, b));
    case ResultSort.mostFiles:
      out.sort((a, b) => by(b.files.length.compareTo(a.files.length), a, b));
  }
  return out;
}

// ------------------------------------------------------------------ search screen

class SoulseekView extends StatefulWidget {
  const SoulseekView(
      {super.key, required this.client, required this.library, required this.downloads, required this.onOpenSettings});
  final SoulseekClient client;
  final LibraryStore library;
  final DownloadManager downloads;
  final VoidCallback onOpenSettings;

  @override
  State<SoulseekView> createState() => _SoulseekViewState();
}

class _SoulseekViewState extends State<SoulseekView> {
  final _query = TextEditingController();
  SearchSession? _session;
  final Set<String> _expanded = {};
  late ResultSort _sort = ResultSort.parse(widget.library.getSetting('slsk_sort'));
  late final Set<String> _formats =
      (widget.library.getSetting('slsk_formats') ?? '').split(',').where((f) => f.isNotEmpty).toSet();

  void _setSort(ResultSort s) {
    setState(() => _sort = s);
    widget.library.setSetting('slsk_sort', s.name);
  }

  void _toggleFormat(String? f) {
    setState(() {
      if (f == null) {
        _formats.clear();
      } else if (!_formats.remove(f)) {
        _formats.add(f);
      }
    });
    widget.library.setSetting('slsk_formats', _formats.join(','));
  }

  @override
  void initState() {
    super.initState();
    _session = widget.client.lastSearch;
    if (_session != null) {
      _query.text = _session!.query;
      final first = groupResults(_session!).firstOrNull;
      if (first != null) _expanded.add('${first.user}|${first.folder}');
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _search() {
    final q = _query.text.trim();
    if (q.isEmpty || !widget.client.isConnected) return;
    if (_session != null) widget.client.forgetSearch(_session!);
    SearchCovers.instance.clearQueue();
    setState(() {
      _session = widget.client.search(q);
      _expanded.clear();
    });
  }

  void _download(AlbumResult a, [List<SlskFile>? only]) {
    widget.downloads.add(a.user, only ?? a.files, a.name);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(only == null
          ? 'Adding “${a.name}” to your library (${a.files.length} songs) — see Downloads for progress'
          : 'Adding ${only.first.name} to your library'),
      duration: const Duration(seconds: 2),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    return ListenableBuilder(
      listenable: Listenable.merge([client, if (_session != null) _session!]),
      builder: (context, _) {
        final all = _session == null ? const <AlbumResult>[] : groupResults(_session!);
        final results = arrangeResults(all, _formats, _sort);
        final hidden = all.length - results.length;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _query,
                  onSubmitted: (_) => _search(),
                  enabled: client.isConnected,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.travel_explore),
                    hintText: client.isConnected ? 'Search Soulseek: artist, album or song' : 'Connect to Soulseek to search',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(onPressed: client.isConnected ? _search : null, child: const Text('Search')),
            ]),
          ),
          _StatusLine(client: client, onOpenSettings: widget.onOpenSettings, session: _session, albums: all.length),
          if (all.isNotEmpty || _formats.isNotEmpty)
            _ResultControls(
              formats: {...resultFormats(all), ..._formats}.toList(),
              all: all,
              selected: _formats,
              onToggle: _toggleFormat,
              sort: _sort,
              onSort: _setSort,
            ),
          const Divider(height: 1),
          Expanded(
            child: !client.isConnected && _session == null
                ? _NotConnected(client: client, library: widget.library)
                : results.isEmpty
                    ? Center(
                        child: Text(
                            _session == null
                                ? 'Search for an artist or album.'
                                : hidden > 0
                                    ? 'Nothing in ${_formats.join(' or ')} yet. $hidden ${hidden == 1 ? 'folder is' : 'folders are'} in other formats.'
                                    : 'Waiting for results…',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white38)))
                    : ListView.builder(
                        itemCount: results.length,
                        itemBuilder: (context, i) => _AlbumTile(
                          query: _session?.query ?? '',
                          album: results[i],
                          expanded: _expanded.contains('${results[i].user}|${results[i].folder}'),
                          onToggle: () => setState(() {
                            final k = '${results[i].user}|${results[i].folder}';
                            if (!_expanded.remove(k)) _expanded.add(k);
                          }),
                          onDownload: _download,
                        ),
                      ),
          ),
        ]);
      },
    );
  }
}

/// Format filter chips and the sort menu above the search results.
class _ResultControls extends StatelessWidget {
  const _ResultControls({
    required this.formats,
    required this.all,
    required this.selected,
    required this.onToggle,
    required this.sort,
    required this.onSort,
  });
  final List<String> formats;
  final List<AlbumResult> all;
  final Set<String> selected;
  final void Function(String? format) onToggle;
  final ResultSort sort;
  final void Function(ResultSort) onSort;

  @override
  Widget build(BuildContext context) {
    Widget chip(String label, bool on, VoidCallback tap) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: FilterChip(
            label: Text(label, style: const TextStyle(fontSize: 12)),
            selected: on,
            showCheckmark: false,
            visualDensity: VisualDensity.compact,
            selectedColor: kLemonColor.withValues(alpha: 0.25),
            onSelected: (_) => tap(),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
      child: Row(children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              chip('All formats', selected.isEmpty, () => onToggle(null)),
              for (final f in formats)
                chip('$f  ${all.where((a) => a.format == f).length}', selected.contains(f), () => onToggle(f)),
            ]),
          ),
        ),
        const SizedBox(width: 8),
        PopupMenuButton<ResultSort>(
          tooltip: 'Sort results',
          initialValue: sort,
          onSelected: onSort,
          itemBuilder: (_) => [for (final s in ResultSort.values) PopupMenuItem(value: s, child: Text(s.label))],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.sort, size: 16, color: Colors.white60),
              const SizedBox(width: 4),
              Text(sort.label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.client, required this.onOpenSettings, required this.session, required this.albums});
  final SoulseekClient client;
  final VoidCallback onOpenSettings;
  final SearchSession? session;
  final int albums;

  @override
  Widget build(BuildContext context) {
    final color = switch (client.state) {
      SlskState.connected => Colors.greenAccent,
      SlskState.connecting => Colors.amber,
      SlskState.failed => Colors.redAccent,
      SlskState.disconnected => Colors.white38,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
      child: Row(children: [
        Icon(Icons.circle, size: 9, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            session == null ? client.status : '${client.status} · $albums folders from ${session!.responses.length} people',
            style: const TextStyle(fontSize: 12, color: Colors.white60),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        TextButton.icon(onPressed: onOpenSettings, icon: const Icon(Icons.settings, size: 16), label: const Text('Settings')),
      ]),
    );
  }
}

class _NotConnected extends StatelessWidget {
  const _NotConnected({required this.client, required this.library});
  final SoulseekClient client;
  final LibraryStore library;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Icon(Icons.travel_explore, size: 44, color: Colors.white24),
            const SizedBox(height: 10),
            const Text('Sign in to Soulseek',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            const Text('Then search for any artist or album and add it straight to your library.',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.white54)),
            const SizedBox(height: 16),
            SoulseekSignIn(client: client, library: library),
          ]),
        ),
      ),
    );
  }
}

/// The album cover for a search result, found online from the folder name,
/// or a plain disc until (or unless) one turns up.
class _ResultCover extends StatelessWidget {
  const _ResultCover({required this.folder, required this.query});
  final String folder, query;

  @override
  Widget build(BuildContext context) {
    const placeholder = Icon(Icons.album, color: Colors.white30);
    return ListenableBuilder(
      listenable: SearchCovers.instance,
      builder: (context, _) {
        final url = SearchCovers.instance.coverFor(folder, query);
        return Container(
          width: 40,
          height: 40,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(4)),
          child: url == null
              ? placeholder
              : Image.network(
                  url,
                  fit: BoxFit.cover,
                  cacheWidth: 120,
                  gaplessPlayback: true,
                  errorBuilder: (_, __, ___) => placeholder,
                  frameBuilder: (_, child, frame, sync) => sync || frame != null
                      ? child
                      : placeholder,
                ),
        );
      },
    );
  }
}

class _AlbumTile extends StatelessWidget {
  const _AlbumTile(
      {required this.album,
      required this.query,
      required this.expanded,
      required this.onToggle,
      required this.onDownload});
  final AlbumResult album;
  final String query;
  final bool expanded;
  final VoidCallback onToggle;
  final void Function(AlbumResult, [List<SlskFile>?]) onDownload;

  @override
  Widget build(BuildContext context) {
    final a = album;
    const dim = TextStyle(fontSize: 12, color: Colors.white54);
    final compact = MediaQuery.sizeOf(context).width < 700;
    return Column(children: [
      InkWell(
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(children: [
            Icon(expanded ? Icons.expand_more : Icons.chevron_right, size: 18, color: Colors.white38),
            const SizedBox(width: 6),
            if (!compact) _ResultCover(folder: a.folder, query: query),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(
                  [
                    a.user,
                    '${a.files.length} ${a.files.length == 1 ? 'file' : 'files'}',
                    a.quality,
                    formatSize(a.totalSize),
                    if (a.speed > 0) formatSpeed(a.speed),
                    if (compact) a.freeSlot ? 'free slot' : 'queue ${a.queue}',
                  ].join('  ·  '),
                  maxLines: compact ? 2 : 1,
                  style: dim,
                  overflow: TextOverflow.ellipsis,
                ),
              ]),
            ),
            const SizedBox(width: 8),
            if (!compact) ...[
              _SlotBadge(free: a.freeSlot, queue: a.queue),
              const SizedBox(width: 10),
              FilledButton.tonalIcon(
                onPressed: () => onDownload(a),
                icon: const Icon(Icons.library_add, size: 18),
                label: const Text('Add to Library'),
              ),
            ] else
              IconButton.filledTonal(
                tooltip: 'Add to Library',
                onPressed: () => onDownload(a),
                icon: const Icon(Icons.library_add),
              ),
          ]),
        ),
      ),
      if (expanded)
        for (final f in a.files)
          Padding(
            padding: EdgeInsets.only(left: compact ? 16 : 76, right: 4),
            child: SizedBox(
              height: 28,
              child: Row(children: [
                Expanded(child: Text(f.name, style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis)),
                SizedBox(
                    width: 70,
                    child: Text(f.bitrate == null ? f.extension.toUpperCase() : '${f.bitrate} kbps',
                        style: dim, textAlign: TextAlign.right)),
                if (!compact)
                  SizedBox(
                      width: 60,
                      child: Text(f.duration == null ? '' : formatDuration(f.duration! * 1000),
                          style: dim, textAlign: TextAlign.right)),
                SizedBox(width: 64, child: Text(formatSize(f.size), style: dim, textAlign: TextAlign.right)),
                IconButton(
                  tooltip: 'Add just this song to your library',
                  icon: const Icon(Icons.library_add, size: 16),
                  onPressed: () => onDownload(a, [f]),
                ),
              ]),
            ),
          ),
      const Divider(height: 1),
    ]);
  }
}

class _SlotBadge extends StatelessWidget {
  const _SlotBadge({required this.free, required this.queue});
  final bool free;
  final int queue;

  @override
  Widget build(BuildContext context) {
    final color = free ? Colors.greenAccent : Colors.orangeAccent;
    return Tooltip(
      message: free ? 'Can start sending right away' : '$queue people waiting in line',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          border: Border.all(color: color.withValues(alpha: 0.6)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(free ? 'Free slot' : 'Queue $queue', style: TextStyle(fontSize: 11, color: color)),
      ),
    );
  }
}

// ------------------------------------------------------------------ downloads screen

class DownloadsView extends StatelessWidget {
  const DownloadsView({super.key, required this.downloads, required this.client, this.onReveal});
  final DownloadManager downloads;
  final SoulseekClient client;

  /// Shows a finished song in the library (double-click its row).
  final void Function(String path)? onReveal;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([downloads, client]),
      builder: (context, _) {
        final items = downloads.items.reversed.toList();
        final compact = MediaQuery.sizeOf(context).width < 700;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
            child: Row(children: [
              if (!compact) const Text('Downloads', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              if (!compact) const SizedBox(width: 12),
              Text('${downloads.activeCount} in progress',
                  style: const TextStyle(color: Colors.white54, fontSize: 12)),
              const Spacer(),
              if (!compact)
                Text('Sharing: ${client.activeUploads} uploading, ${client.queuedUploads} waiting, ${client.uploadsCompleted} sent',
                    style: const TextStyle(color: Colors.white38, fontSize: 12)),
              const SizedBox(width: 12),
              TextButton(onPressed: downloads.clearFinished, child: const Text('Clear finished')),
            ]),
          ),
          YouTubeBox(downloads: downloads),
          const Divider(height: 1),
          Expanded(
            child: items.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Nothing downloading. Find music in Soulseek, or paste a YouTube link above.',
                          textAlign: TextAlign.center, style: TextStyle(color: Colors.white38)),
                    ))
                : ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final it = items[i];
                      final color = switch (it.state) {
                        DlState.done => Colors.greenAccent,
                        DlState.failed => Colors.redAccent,
                        DlState.transferring || DlState.converting => kLemonColor,
                        _ => Colors.white54,
                      };
                      final reveal = it.state == DlState.done && it.output != null && onReveal != null
                          ? () => onReveal!(it.output!)
                          : null;
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onDoubleTap: reveal,
                        child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        child: Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                              Text(
                                  it.isYouTube
                                      ? 'YouTube${it.size > 0 ? '  ·  ${formatSize(it.size)}' : ''}'
                                      : '${it.albumFolder}  ·  ${it.user}  ·  ${formatSize(it.size)}',
                                  style: const TextStyle(fontSize: 11, color: Colors.white38),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                              const SizedBox(height: 4),
                              if (compact)
                                Text(it.statusText,
                                    style: TextStyle(fontSize: 11, color: color), maxLines: 1, overflow: TextOverflow.ellipsis),
                              LinearProgressIndicator(
                                value: switch (it.state) {
                                  DlState.transferring => it.progress,
                                  DlState.done => 1,
                                  DlState.converting => null,
                                  _ => 0,
                                },
                                minHeight: 3,
                                color: color,
                                backgroundColor: Colors.white10,
                              ),
                            ]),
                          ),
                          const SizedBox(width: 16),
                          if (!compact) SizedBox(
                            width: 200,
                            child: Text(it.statusText,
                                style: TextStyle(fontSize: 12, color: color), maxLines: 2, overflow: TextOverflow.ellipsis),
                          ),
                          if (it.state == DlState.failed)
                            IconButton(tooltip: 'Try again', icon: const Icon(Icons.refresh, size: 18), onPressed: () => downloads.retry(it)),
                          if (reveal != null)
                            IconButton(
                                tooltip: 'Show in library (or double-click the song)',
                                icon: const Icon(Icons.library_music, size: 18),
                                onPressed: reveal),
                          IconButton(tooltip: 'Remove from list', icon: const Icon(Icons.close, size: 18), onPressed: () => downloads.remove(it)),
                        ]),
                      ),
                      );
                    },
                  ),
          ),
        ]);
      },
    );
  }
}

// ------------------------------------------------------------------ YouTube

/// "Paste a YouTube link" box at the top of Downloads.
class YouTubeBox extends StatefulWidget {
  const YouTubeBox({super.key, required this.downloads});
  final DownloadManager downloads;

  @override
  State<YouTubeBox> createState() => _YouTubeBoxState();
}

class _YouTubeBoxState extends State<YouTubeBox> {
  final _link = TextEditingController();
  bool _busy = false;
  String? _message;
  bool _error = false;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    _link.text = text;
    await _go();
  }

  Future<void> _go() async {
    final text = _link.text.trim();
    if (text.isEmpty || _busy) return;
    if (YouTubeLink.parse(text) == null) {
      setState(() {
        _message = "That doesn't look like a YouTube link.";
        _error = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final n = await widget.downloads.addYouTube(text);
      if (!mounted) return;
      _link.clear();
      setState(() {
        _error = false;
        _message = switch (n) {
          0 => 'Already in the list.',
          1 => 'Downloading the MP3. It goes into your music folder under YouTube.',
          _ => 'Downloading $n MP3s, one after another. They go into your music folder under YouTube.',
        };
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = true;
        _message = e is FormatException ? '${e.message}.' : "Couldn't open that link: ${youTubeErrorText(e)}.";
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 12, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: TextField(
              controller: _link,
              onSubmitted: (_) => _go(),
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.smart_display, size: 18, color: Colors.redAccent),
                hintText: 'Paste a YouTube link (a video or a playlist)',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: 'Paste',
                  icon: const Icon(Icons.content_paste, size: 16),
                  onPressed: _busy ? null : _paste,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: _busy ? null : _go,
            icon: _busy
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.download, size: 16),
            label: const Text('Get MP3'),
          ),
        ]),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_message!,
                style: TextStyle(fontSize: 12, color: _error ? Colors.redAccent : Colors.white54)),
          ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ settings

Future<void> showSettingsDialog(BuildContext context, LibraryStore library, SoulseekClient client,
    {required Future<void> Function() onSharesChanged}) {
  return showDialog(
    context: context,
    builder: (ctx) => _SettingsDialog(library: library, client: client, onSharesChanged: onSharesChanged),
  );
}

class _SettingsDialog extends StatefulWidget {
  const _SettingsDialog({required this.library, required this.client, required this.onSharesChanged});
  final LibraryStore library;
  final SoulseekClient client;
  final Future<void> Function() onSharesChanged;

  @override
  State<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<_SettingsDialog> {
  late final _port = TextEditingController(text: widget.library.getSetting('slsk_port') ?? '2234');
  late final _lastFm = TextEditingController(text: widget.library.getSetting(kLastFmKeySetting) ?? '');
  late final _discogs = TextEditingController(text: widget.library.getSetting(kDiscogsTokenSetting) ?? '');
  late List<String> _shared = widget.library.sharedFolders;
  final Future<String> _version = Updater.currentVersion();

  @override
  void dispose() {
    _port.dispose();
    _lastFm.dispose();
    _discogs.dispose();
    super.dispose();
  }

  void _savePort(String text) {
    final port = int.tryParse(text.trim());
    if (port == null || port < 1024 || port > 65535) return;
    widget.library.setSetting('slsk_port', '$port');
    widget.client.preferredPort = port;
  }

  Future<void> _addShare() async {
    final path = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Choose a folder to share');
    if (path == null || _shared.contains(path)) return;
    setState(() => _shared = [..._shared, path]);
    widget.library.sharedFolders = _shared;
    await widget.onSharesChanged();
  }

  Future<void> _removeShare(String path) async {
    setState(() => _shared = _shared.where((s) => s != path).toList());
    widget.library.sharedFolders = _shared;
    await widget.onSharesChanged();
  }

  @override
  Widget build(BuildContext context) {
    const h = TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: kLemonColor);
    const note = TextStyle(fontSize: 12, color: Colors.white54);
    return AlertDialog(
      title: const Text('Settings'),
      content: SizedBox(
        width: 520,
        child: ListenableBuilder(
          listenable: widget.client,
          builder: (context, _) => SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              const Text('SOULSEEK ACCOUNT', style: h),
              const SizedBox(height: 8),
              SoulseekSignIn(client: widget.client, library: widget.library),
              const SizedBox(height: 12),
              Row(children: [
                SizedBox(
                  width: 140,
                  child: TextField(
                      controller: _port,
                      decoration: const InputDecoration(labelText: 'Listening port', isDense: true),
                      keyboardType: TextInputType.number,
                      onChanged: _savePort),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text('Used the next time you sign in. Your password is stored only on this device.', style: note),
                ),
              ]),
              const SizedBox(height: 20),
              const Text('QUALITY', style: h),
              const SizedBox(height: 4),
              const Text('What “Add to Library” keeps. Lower numbers mean smaller files; original keeps the files as you downloaded them.',
                  style: note),
              DropdownButton<Quality>(
                value: widget.library.quality,
                isExpanded: true,
                items: [for (final q in Quality.values) DropdownMenuItem(value: q, child: Text(q.label))],
                onChanged: (q) => setState(() {
                  if (q != null) widget.library.quality = q;
                }),
              ),
              Text(
                widget.library.quality == Quality.original
                    ? 'MP3 and FLAC files are kept as they are. WAV/AIFF become FLAC (same quality, smaller); M4A, OGG and others become MP3 320 so they can hold your ratings.'
                    : 'Files that are already ${widget.library.quality.kbps} kbps or smaller are kept as they are.',
                style: note,
              ),
              const SizedBox(height: 20),
              const Text('SHARED FOLDERS', style: h),
              const SizedBox(height: 4),
              const Text(
                  'Other Soulseek users can browse and download from these. Your ratings are removed from every file you send.',
                  style: note),
              const SizedBox(height: 8),
              if (_shared.isEmpty) const Text('Nothing shared yet.', style: TextStyle(color: Colors.white38)),
              for (final s in _shared)
                Row(children: [
                  const Icon(Icons.folder_shared, size: 18, color: Colors.white54),
                  const SizedBox(width: 8),
                  Expanded(child: Text(s, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
                  IconButton(icon: const Icon(Icons.close, size: 16), tooltip: 'Stop sharing', onPressed: () => _removeShare(s)),
                ]),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(onPressed: _addShare, icon: const Icon(Icons.add), label: const Text('Share a folder…')),
              ),
              Text('${widget.client.shares.fileCount} files shared', style: note),
              const SizedBox(height: 20),
              const Text('ALBUM SCORES', style: h),
              const SizedBox(height: 4),
              const Text(
                  'An album\'s score is the average of its rated songs, padded with a few pretend songs rated at your '
                  'overall average. Short EPs get pulled toward your average more than long albums, so they have to '
                  'earn a high score. An album needs more than half its songs rated, and an artist 10 rated songs, to get one.',
                  style: note),
              Row(children: [
                const Text('Pretend songs', style: TextStyle(fontSize: 13)),
                Expanded(
                  child: Slider(
                    key: const ValueKey('score-weight'),
                    value: widget.library.scoreWeight.toDouble(),
                    min: 0,
                    max: kMaxScoreWeight.toDouble(),
                    divisions: kMaxScoreWeight,
                    label: '${widget.library.scoreWeight}',
                    onChanged: (v) => setState(() => widget.library.scoreWeight = v.round()),
                  ),
                ),
                SizedBox(
                  width: 92,
                  child: Text(
                      widget.library.scoreWeight == 0 ? 'Off' : '${widget.library.scoreWeight}',
                      style: note),
                ),
              ]),
              const SizedBox(height: 20),
              const Text('PICTURES', style: h),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: ArtistPhotos.instance.enabled,
                title: const Text('Find artist photos and album covers online'),
                subtitle: const Text(
                    'Looks up artist photos, and covers for Soulseek search results, on Deezer. Only artist and album names are sent. '
                    'Right-click an artist to choose your own photo.',
                    style: note),
                onChanged: (on) => setState(() {
                  ArtistPhotos.instance.setEnabled(on);
                  widget.library.setSetting('artist_photos', on ? 'on' : 'off');
                }),
              ),
              const SizedBox(height: 20),
              const Text('GENRES', style: h),
              const SizedBox(height: 4),
              const Text(
                  'Fetch Genres asks MusicBrainz first. With these it also asks Last.fm (keeping only tags that are real genres) '
                  'and Discogs (to settle ties). Both are free: get a Last.fm API key at last.fm/api/account/create and a Discogs '
                  'token at discogs.com/settings/developers. Only artist and album names are sent.',
                  style: note),
              const SizedBox(height: 8),
              TextField(
                controller: _lastFm,
                decoration: const InputDecoration(labelText: 'Last.fm API key', isDense: true),
                onChanged: (v) => widget.library.setSetting(kLastFmKeySetting, v.trim()),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _discogs,
                decoration: const InputDecoration(labelText: 'Discogs personal access token', isDense: true),
                obscureText: true,
                onChanged: (v) => widget.library.setSetting(kDiscogsTokenSetting, v.trim()),
              ),
              if (Updater.supported) ...[
                const SizedBox(height: 20),
                const Text('UPDATES', style: h),
                const SizedBox(height: 4),
                const Text('Lemon checks for a new version when it opens and every hour, and asks before installing it.', style: note),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: FutureBuilder<String>(
                      future: _version,
                      builder: (context, v) => Text(v.data == null || v.data!.isEmpty ? '' : 'You have Lemon ${v.data}', style: note),
                    ),
                  ),
                  OutlinedButton(onPressed: Updater.checkNow, child: const Text('Check for Updates')),
                ]),
              ],
            ]),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            final rootContext = Navigator.of(context).context;
            Navigator.pop(context);
            showWalkthrough(rootContext, widget.library, widget.client, onSharesChanged: widget.onSharesChanged);
          },
          child: const Text('Replay walkthrough'),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
      ],
    );
  }
}
