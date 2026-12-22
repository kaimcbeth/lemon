// A playlist's own page: a big header with its picture, then its songs. A playlist with sub-playlists shows each
// one as a section (its picture, name, dates and description beside its songs), with a strip along the top to
// jump between them. Any song can carry a note about why it's there. Songs are dragged to reorder them, or from
// one sub-playlist to another.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../library.dart';
import '../playlists.dart';
import 'album_grid.dart';
import 'art_drop.dart';
import 'playlists_ui.dart';
import 'track_drag.dart';
import 'widgets.dart';

String _plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

String _duration(List<Track> tracks) {
  final secs = tracks.fold<int>(0, (a, t) => a + t.durationMs) ~/ 1000;
  if (secs <= 0) return '';
  final h = secs ~/ 3600, m = (secs % 3600) ~/ 60;
  return h > 0 ? '$h h $m min' : '$m min';
}

/// The plain average of [tracks]' ratings, e.g. "avg 8.3", or '' when none are rated.
String _average(List<Track> tracks) {
  final rated = [
    for (final t in tracks)
      if (t.rating != null) t.rating!
  ];
  if (rated.isEmpty) return '';
  return 'avg ${(rated.reduce((a, b) => a + b) / rated.length).toStringAsFixed(1)}';
}

/// The facts under a playlist's name, e.g. "4 sub-playlists · 62 songs · 4 h 3 min · avg 8.3 · 12 notes".
String playlistFacts(LibraryStore lib, Playlist pl) {
  final tracks = lib.tracksFor(pl);
  final subs = childPlaylists(pl.id, lib.playlists).length;
  final notes = playlistTree(pl, lib.playlists).fold<int>(0, (n, p) => n + p.notes.length);
  return [
    if (subs > 0) _plural(subs, 'sub-playlist'),
    _plural(tracks.length, 'song'),
    if (_duration(tracks) case final d when d.isNotEmpty) d,
    if (_average(tracks) case final r when r.isNotEmpty) r,
    if (notes > 0) _plural(notes, 'note'),
  ].join(' · ');
}

/// The playlist inside [root]'s tree (itself or a sub-playlist) whose own songs include [track]: where its note
/// lives and where a drag moves it from.
Playlist? owningPlaylist(Playlist root, Track track, List<Playlist> all) {
  for (final p in playlistTree(root, all)) {
    if (!p.isSmart && p.trackIds.contains(track.id)) return p;
  }
  return null;
}

class PlaylistPage extends StatefulWidget {
  const PlaylistPage({
    super.key,
    required this.library,
    required this.playlist,
    required this.shown,
    required this.current,
    required this.playing,
    required this.selected,
    required this.onRowDown,
    this.onPlayRow,
    required this.onRowUp,
    required this.dragTracks,
    required this.onDragStarted,
    required this.onRate,
    required this.onPlay,
    required this.onShuffle,
    required this.onOpen,
    required this.onMenu,
    required this.onListView,
    this.onOpenArtist,
    this.onOpenAlbum,
  });

  final LibraryStore library;
  final Playlist playlist;

  /// Every song on the page, in order (after any search): the page's rows are numbered into this list.
  final List<Track> shown;
  final Track? current;
  final bool playing;
  final Set<int> selected;
  final void Function(int index, PointerDownEvent e) onRowDown;

  /// Called on a double-click beside a row's rating number (see [TrackTable.onPlayRow]).
  final void Function(int index)? onPlayRow;
  final void Function(int index) onRowUp;
  final List<Track> Function(int index) dragTracks;
  final VoidCallback onDragStarted;
  final void Function(Track track, double? rating) onRate;
  final ValueChanged<List<Track>> onPlay, onShuffle;

  /// Opens another playlist's page (a sub-playlist, or one this sits inside).
  final ValueChanged<Playlist> onOpen;

  /// The "…" button: the playlist's menu.
  final void Function(Playlist playlist, Offset position) onMenu;

  /// Shows the songs as a plain sortable list instead.
  final VoidCallback onListView;

  /// A click on a song's artist or album name, under its title: opens that artist's or album's page.
  final ValueChanged<Track>? onOpenArtist, onOpenAlbum;

  @override
  State<PlaylistPage> createState() => _PlaylistPageState();
}

class _PlaylistPageState extends State<PlaylistPage> {
  final _scroll = ScrollController();
  final Map<int, GlobalKey> _sectionKeys = {};

  /// Where dragged songs would land: before the row of this song id in this playlist (null id: at the end).
  ({int playlist, int? before})? _drop;

  LibraryStore get lib => widget.library;
  Playlist get pl => widget.playlist;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Map<int, int> _index = {};

  @override
  Widget build(BuildContext context) {
    _index = {for (var i = 0; i < widget.shown.length; i++) widget.shown[i].id: i};
    final shownIds = _index.keys.toSet();
    final children = childPlaylists(pl.id, lib.playlists);
    final own = lib.ownTracksFor(pl).where((t) => shownIds.contains(t.id)).toList();
    final items = <Widget>[
      _Hero(
        library: lib,
        playlist: pl,
        onOpen: widget.onOpen,
        onPlay: () => widget.onPlay(widget.shown),
        onShuffle: () => widget.onShuffle(widget.shown),
        onNewSub: _newSub,
        onDetails: () => showPlaylistDetailsDialog(context, lib, pl),
        onMenu: (pos) => widget.onMenu(pl, pos),
        onListView: widget.onListView,
      ),
      if (children.isNotEmpty) _ribbon(children),
      if (own.isNotEmpty || children.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 8, 32, 12),
          child: _songs(pl, own, emptyHint: children.isEmpty),
        ),
      for (var i = 0; i < children.length; i++) _section(children[i], i, children.length, shownIds),
      const SizedBox(height: 40),
    ];
    return Container(
      color: const Color(0xFF1C1C1E),
      child: ListView(
        key: ValueKey('playlist-page-${pl.id}'),
        controller: _scroll,
        // Sections are laid out ahead of time so the strip at the top can jump to any of them.
        cacheExtent: children.isEmpty ? null : 100000,
        children: items,
      ),
    );
  }

  Future<void> _newSub() async {
    final name = await askName(context, 'New Sub-playlist in “${pl.name}”', 'Untitled');
    if (name != null) lib.createPlaylist(name, parent: pl);
  }

  // ------------------------------------------------------------ the strip of sub-playlists

  Widget _ribbon(List<Playlist> children) {
    final current = widget.current;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 0, 32, 10),
      child: Row(children: [
        for (final c in children)
          Expanded(
            child: Builder(builder: (context) {
              final playingHere = current != null && lib.tracksFor(c).any((t) => t.id == current.id);
              return InkWell(
                key: ValueKey('ribbon-${c.id}'),
                borderRadius: BorderRadius.circular(4),
                onTap: () {
                  final ctx = _sectionKeys[c.id]?.currentContext;
                  if (ctx != null) {
                    Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(
                      [c.name, if (c.dates.isNotEmpty) c.dates].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: playingHere ? kLemonColor : Colors.white54),
                    ),
                    const SizedBox(height: 5),
                    Container(
                      height: 5,
                      decoration: BoxDecoration(
                        color: playingHere ? kLemonColor : Colors.white.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ]),
                ),
              );
            }),
          ),
      ]),
    );
  }

  // ------------------------------------------------------------ a sub-playlist's section

  Widget _section(Playlist c, int i, int count, Set<int> shownIds) {
    final key = _sectionKeys.putIfAbsent(c.id, () => GlobalKey());
    final all = lib.tracksFor(c);
    final songs = all.where((t) => shownIds.contains(t.id)).toList();
    return Container(
      key: key,
      margin: const EdgeInsets.symmetric(horizontal: 32),
      padding: const EdgeInsets.symmetric(vertical: 20),
      decoration: BoxDecoration(
        border: i == 0 ? null : Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Songs dropped on the left side go to the end of this sub-playlist.
        _endDropTarget(
          c,
          SizedBox(
            width: 200,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              GestureDetector(
                onTap: () => widget.onOpen(c),
                onSecondaryTapDown: (d) => widget.onMenu(c, d.globalPosition),
                child: PlaylistPicture(library: lib, playlist: c, width: 200, height: 136),
              ),
              const SizedBox(height: 12),
              Text('${i + 1} OF $count',
                  style: const TextStyle(
                      fontSize: 10.5, fontWeight: FontWeight.w700, color: Colors.white38, letterSpacing: 1.4)),
              const SizedBox(height: 3),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () => widget.onOpen(c),
                  onSecondaryTapDown: (d) => widget.onMenu(c, d.globalPosition),
                  child: Text(c.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                ),
              ),
              if (c.dates.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(c.dates, style: const TextStyle(fontSize: 12.5, color: kLemonColor, fontWeight: FontWeight.w500)),
              ],
              if (c.description.isNotEmpty) ...[
                const SizedBox(height: 7),
                Text(c.description, style: const TextStyle(fontSize: 12.5, color: Colors.white60, height: 1.4)),
              ],
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: ValueKey('play-sub-${c.id}'),
                onPressed: all.isEmpty ? null : () => widget.onPlay(all),
                icon: const Icon(Icons.play_arrow, size: 16),
                label: Text('Play · ${_plural(all.length, 'song')}'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: kLemonColor,
                  visualDensity: VisualDensity.compact,
                  side: BorderSide(color: kLemonColor.withValues(alpha: 0.4)),
                ),
              ),
            ]),
          ),
        ),
        const SizedBox(width: 24),
        Expanded(child: _songs(c, songs, emptyHint: true)),
      ]),
    );
  }

  // ------------------------------------------------------------ songs

  Widget _songs(Playlist section, List<Track> songs, {bool emptyHint = false}) {
    if (songs.isEmpty) {
      if (!emptyHint) return const SizedBox();
      return _endDropTarget(
        section,
        Container(
          height: 64,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            section.isSmart ? 'No songs match these rules yet.' : 'No songs yet. Drag some here.',
            style: const TextStyle(color: Colors.white38, fontSize: 13),
          ),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var n = 0; n < songs.length; n++) _row(section, songs[n], n),
      if (!section.isSmart) _endDropTarget(section, const SizedBox(height: 14)),
    ]);
  }

  bool _accepts(Playlist target, TrackDrag d) => !target.isSmart && d.tracks.isNotEmpty;

  void _place(Playlist target, List<Track> songs, int? beforeId) {
    final before = beforeId == null ? null : lib.tracks.where((t) => t.id == beforeId).firstOrNull;
    final owner = (before == null ? null : owningPlaylist(target, before, lib.playlists)) ?? target;
    final index = beforeId == null ? owner.trackIds.length : owner.trackIds.indexOf(beforeId);
    lib.placeInPlaylist(owner, songs, index < 0 ? owner.trackIds.length : index, within: pl);
  }

  /// Songs dropped here go to the end of [target].
  Widget _endDropTarget(Playlist target, Widget child) {
    if (target.isSmart) return child;
    return DragTarget<TrackDrag>(
      onWillAcceptWithDetails: (d) => _accepts(target, d.data),
      onMove: (_) {
        if (_drop?.playlist != target.id || _drop?.before != null)
          setState(() => _drop = (playlist: target.id, before: null));
      },
      onLeave: (_) => setState(() => _drop = null),
      onAcceptWithDetails: (d) {
        setState(() => _drop = null);
        _place(target, d.data.tracks, null);
      },
      builder: (context, candidates, _) => Container(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: candidates.isNotEmpty ? kLemonColor : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: child,
      ),
    );
  }

  Widget _row(Playlist section, Track t, int n) {
    final i = _index[t.id] ?? 0;
    final owner = owningPlaylist(section, t, lib.playlists);
    final note = owner?.notes[t.id];
    final isCurrent = widget.current?.id == t.id;
    final sel = widget.selected.contains(t.id);
    final dropHere = _drop?.before == t.id && _drop?.playlist == section.id;
    final row = _SongRow(
      track: t,
      number: n + 1,
      note: note,
      canNote: owner != null,
      isCurrent: isCurrent,
      playing: widget.playing,
      selected: sel,
      odd: n.isOdd,
      dropLine: dropHere,
      onRate: (v) => widget.onRate(t, v),
      onPlay: widget.onPlayRow == null ? null : () => widget.onPlayRow!(i),
      onNote: owner == null ? null : () => _editNote(owner, t, note ?? ''),
      onOpenArtist: widget.onOpenArtist == null ? null : () => widget.onOpenArtist!(t),
      onOpenAlbum: widget.onOpenAlbum == null ? null : () => widget.onOpenAlbum!(t),
    );
    final listened = Listener(
      onPointerDown: (e) => widget.onRowDown(i, e),
      onPointerUp: (_) => widget.onRowUp(i),
      child: TrackDraggable(
        tracks: () => widget.dragTracks(i),
        onDragStarted: widget.onDragStarted,
        child: row,
      ),
    );
    if (section.isSmart) return listened;
    return DragTarget<TrackDrag>(
      onWillAcceptWithDetails: (d) => _accepts(section, d.data),
      onMove: (_) {
        if (_drop?.before != t.id || _drop?.playlist != section.id) {
          setState(() => _drop = (playlist: section.id, before: t.id));
        }
      },
      onLeave: (_) {
        if (_drop?.before == t.id) setState(() => _drop = null);
      },
      onAcceptWithDetails: (d) {
        setState(() => _drop = null);
        final moving = d.data.tracks;
        if (moving.length == 1 && moving.first.id == t.id) return;
        _place(section, moving, t.id);
      },
      builder: (context, _, __) => listened,
    );
  }

  Future<void> _editNote(Playlist owner, Track t, String note) async {
    final v = await askNote(context, t, note);
    if (v != null) lib.setNote(owner, t, v);
  }
}

/// One song: its place, cover, title, artist and album, the note under it, its time and rating.
class _SongRow extends StatefulWidget {
  const _SongRow({
    required this.track,
    required this.number,
    required this.note,
    required this.canNote,
    required this.isCurrent,
    required this.playing,
    required this.selected,
    required this.odd,
    required this.dropLine,
    required this.onRate,
    this.onPlay,
    required this.onNote,
    this.onOpenArtist,
    this.onOpenAlbum,
  });

  final Track track;
  final int number;
  final String? note;
  final bool canNote, isCurrent, playing, selected, odd, dropLine;
  final ValueChanged<double?> onRate;
  final VoidCallback? onPlay;
  final VoidCallback? onNote, onOpenArtist, onOpenAlbum;

  @override
  State<_SongRow> createState() => _SongRowState();
}

class _SongRowState extends State<_SongRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.track;
    final note = widget.note;
    final quiet = TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.5));
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Container(
        key: ValueKey('song-row-${t.id}'),
        margin: const EdgeInsets.only(bottom: 1),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: widget.selected
              ? kLemonColor.withValues(alpha: 0.28)
              : widget.isCurrent
                  ? kLemonColor.withValues(alpha: 0.12)
                  : (widget.odd ? Colors.white.withValues(alpha: 0.025) : null),
          borderRadius: BorderRadius.circular(6),
          border: Border(top: BorderSide(color: widget.dropLine ? kLemonColor : Colors.transparent, width: 2)),
        ),
        child: Row(children: [
          SizedBox(
            width: 26,
            child: widget.isCurrent
                ? Icon(widget.playing ? Icons.volume_up : Icons.volume_mute, size: 15, color: kLemonColor)
                : Text('${widget.number}',
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.4))),
          ),
          const SizedBox(width: 12),
          ArtworkThumb(path: t.path, size: 44, radius: 4),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(t.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w500, color: widget.isCurrent ? kLemonColor : null)),
              const SizedBox(height: 1),
              _NameLinks(
                  key: ValueKey('song-names-${t.id}'),
                  artist: t.artist,
                  album: t.album,
                  style: quiet,
                  onArtist: widget.onOpenArtist,
                  onAlbum: widget.onOpenAlbum),
              if (note != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: GestureDetector(
                    key: ValueKey('note-${t.id}'),
                    onTap: widget.onNote,
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.format_quote, size: 14, color: kLemonColor.withValues(alpha: 0.7)),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(note,
                            style: TextStyle(
                                fontSize: 13,
                                fontStyle: FontStyle.italic,
                                color: Colors.white.withValues(alpha: 0.75))),
                      ),
                    ]),
                  ),
                )
              else if (widget.canNote && (_hover || widget.selected))
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: GestureDetector(
                    key: ValueKey('add-note-${t.id}'),
                    onTap: widget.onNote,
                    child: Text('+ Add a note',
                        style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.35))),
                  ),
                ),
            ]),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 48,
            child: Text(t.durationMs > 0 ? formatDuration(t.durationMs) : '',
                textAlign: TextAlign.right, style: quiet.copyWith(fontSize: 13)),
          ),
          SizedBox(
            width: 52,
            height: 28,
            child: DragRating(rating: t.rating, onCommit: widget.onRate, onPlay: widget.onPlay, fontSize: 14),
          ),
        ]),
      ),
    );
  }
}

/// "Artist · Album" under a song's title, each name a link to its page: underlined in lemon while the mouse is on it.
class _NameLinks extends StatefulWidget {
  const _NameLinks(
      {super.key, required this.artist, required this.album, required this.style, this.onArtist, this.onAlbum});
  final String artist, album;
  final TextStyle style;
  final VoidCallback? onArtist, onAlbum;

  @override
  State<_NameLinks> createState() => _NameLinksState();
}

class _NameLinksState extends State<_NameLinks> {
  final _artistTap = TapGestureRecognizer(), _albumTap = TapGestureRecognizer();

  /// The name under the mouse: 0 the artist, 1 the album.
  int? _hover;

  @override
  void dispose() {
    _artistTap.dispose();
    _albumTap.dispose();
    super.dispose();
  }

  TextSpan _link(int i, String text, TapGestureRecognizer tap, VoidCallback? onTap) {
    tap.onTap = onTap;
    final on = onTap != null && _hover == i;
    return TextSpan(
      text: text,
      recognizer: onTap == null ? null : tap,
      mouseCursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = i),
      onExit: (_) => setState(() => _hover = _hover == i ? null : _hover),
      style: on
          ? const TextStyle(color: kLemonColor, decoration: TextDecoration.underline, decorationColor: kLemonColor)
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final artist = widget.artist, album = widget.album;
    return Text.rich(
      TextSpan(children: [
        if (artist.isNotEmpty) _link(0, artist, _artistTap, widget.onArtist),
        if (artist.isNotEmpty && album.isNotEmpty) const TextSpan(text: ' · '),
        if (album.isNotEmpty) _link(1, album, _albumTap, widget.onAlbum),
      ]),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
    );
  }
}

/// The top of the page: the picture, the name and facts, and the buttons.
class _Hero extends StatelessWidget {
  const _Hero({
    required this.library,
    required this.playlist,
    required this.onOpen,
    required this.onPlay,
    required this.onShuffle,
    required this.onNewSub,
    required this.onDetails,
    required this.onMenu,
    required this.onListView,
  });

  final LibraryStore library;
  final Playlist playlist;
  final ValueChanged<Playlist> onOpen;
  final VoidCallback onPlay, onShuffle, onNewSub, onDetails, onListView;
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext context) {
    final pl = playlist;
    final hue = (pl.name.hashCode % 360).abs().toDouble();
    final a = HSLColor.fromAHSL(1, hue, 0.30, 0.30).toColor();
    final b = HSLColor.fromAHSL(1, (hue + 70) % 360, 0.25, 0.26).toColor();
    final up = playlistAncestors(pl, library.playlists);
    final facts = playlistFacts(library, pl);
    final empty = library.tracksFor(pl).isEmpty;
    return Stack(children: [
      Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [a.withValues(alpha: 0.6), b.withValues(alpha: 0.4)]),
          ),
        ),
      ),
      const Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x001C1C1E), Color(0xFF1C1C1E)],
              stops: [0.3, 1],
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(32, 28, 32, 22),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          // Click for the details; drop a picture on it, or right-click → Paste, to change it.
          GestureDetector(
            onTap: onDetails,
            child: ArtDropZone(
              onArt: (art) async => library.setPlaylistPhoto(pl, await art.toTempFile()),
              extraMenu: [
                ('Choose Picture…', onDetails),
                if (pl.photo != null) ('Remove Picture', () => library.setPlaylistPhoto(pl, null)),
              ],
              child: PlaylistPicture(library: library, playlist: pl, width: 190, height: 190, grid: 3),
            ),
          ),
          const SizedBox(width: 28),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (up.isNotEmpty)
                Wrap(children: [
                  for (final p in up)
                    InkWell(
                      onTap: () => onOpen(p),
                      child: Text('${p.name}  ›  ',
                          style: const TextStyle(fontSize: 12, color: Colors.white60, fontWeight: FontWeight.w500)),
                    ),
                ]),
              if (up.isNotEmpty) const SizedBox(height: 6),
              Text(pl.isSmart ? 'SMART PLAYLIST' : 'PLAYLIST',
                  style: const TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white54, letterSpacing: 2)),
              const SizedBox(height: 4),
              Text(pl.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 46, fontWeight: FontWeight.w800, height: 1.1, letterSpacing: -0.5)),
              const SizedBox(height: 8),
              Text.rich(
                  TextSpan(children: [
                    if (pl.dates.isNotEmpty)
                      TextSpan(
                          text: '${pl.dates} · ',
                          style: const TextStyle(color: kLemonColor, fontWeight: FontWeight.w600)),
                    TextSpan(text: facts),
                  ]),
                  style: const TextStyle(fontSize: 14, color: Colors.white60)),
              if (pl.description.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(pl.description,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: Colors.white70)),
              ],
              const SizedBox(height: 16),
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                FilledButton.icon(
                  onPressed: empty ? null : onPlay,
                  icon: const Icon(Icons.play_arrow, size: 18),
                  label: const Text('Play'),
                  style: FilledButton.styleFrom(backgroundColor: kLemonColor, foregroundColor: const Color(0xFF1C1C1E)),
                ),
                OutlinedButton.icon(
                  onPressed: empty ? null : onShuffle,
                  icon: const Icon(Icons.shuffle, size: 16),
                  label: const Text('Shuffle'),
                  style: OutlinedButton.styleFrom(foregroundColor: kLemonColor),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('new-sub-playlist'),
                  onPressed: onNewSub,
                  icon: const Icon(Icons.add, size: 16, color: kLemonColor),
                  label: const Text('Sub-playlist'),
                  style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                ),
                IconButton(
                  tooltip: 'Edit details',
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  color: Colors.white70,
                  onPressed: onDetails,
                ),
                Builder(
                  builder: (button) => IconButton(
                    tooltip: 'More',
                    icon: const Icon(Icons.more_horiz, size: 20),
                    color: Colors.white70,
                    onPressed: () {
                      final box = button.findRenderObject() as RenderBox;
                      onMenu(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                    },
                  ),
                ),
                IconButton(
                  key: const ValueKey('playlist-list-view'),
                  tooltip: 'Show as a list',
                  icon: const Icon(Icons.view_list, size: 20),
                  color: Colors.white70,
                  onPressed: onListView,
                ),
              ]),
            ]),
          ),
        ]),
      ),
    ]);
  }
}

/// A playlist's picture: its own photo, or a grid of the covers of its albums.
class PlaylistPicture extends StatelessWidget {
  const PlaylistPicture({
    super.key,
    required this.library,
    required this.playlist,
    required this.width,
    required this.height,
    this.grid = 2,
    this.radius = 8,
  });

  final LibraryStore library;
  final Playlist playlist;
  final double width, height, radius;

  /// How many covers across, when there are enough albums.
  final int grid;

  @override
  Widget build(BuildContext context) {
    final photo = playlist.photo;
    Widget child;
    if (photo != null && File(photo).existsSync()) {
      child = Image.file(File(photo), fit: BoxFit.cover, width: width, height: height);
    } else {
      final albums = groupAlbums(library.tracksFor(playlist), AlbumSort.artist, true);
      var n = grid;
      while (n > 1 && albums.length < n * n) {
        n--;
      }
      if (albums.isEmpty) {
        child = Container(
          color: Colors.white.withValues(alpha: 0.06),
          child: Icon(Icons.queue_music, size: height * 0.35, color: Colors.white24),
        );
      } else {
        final cw = width / n, ch = height / n;
        final s = cw > ch ? cw : ch;
        child = Column(children: [
          for (var r = 0; r < n; r++)
            Row(children: [
              for (var c = 0; c < n; c++)
                SizedBox(
                  width: cw,
                  height: ch,
                  child: FittedBox(
                    fit: BoxFit.cover,
                    clipBehavior: Clip.hardEdge,
                    child: ArtworkThumb(
                      path: albums[r * n + c].coverPath,
                      size: s,
                      radius: 0,
                      placeholder: CoverPlaceholder(album: albums[r * n + c], size: s),
                    ),
                  ),
                ),
            ]),
        ]);
      }
    }
    return ClipRRect(
      key: ValueKey('playlist-picture-${playlist.id}'),
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(width: width, height: height, child: child),
    );
  }
}
