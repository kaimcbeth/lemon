import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../artist_photos.dart';
import '../downloads.dart';
import '../file_drag.dart';
import '../id3.dart';
import '../library.dart';
import '../player.dart';
import '../playlists.dart';
import '../soulseek/client.dart';
import '../undo.dart';
import '../visualizer.dart';
import 'album_grid.dart';
import 'art_drop.dart';
import 'artist_page.dart';
import 'artist_photo.dart';
import 'playlist_page.dart';
import 'playlists_ui.dart';
import 'soulseek_view.dart';
import 'fetch_genres_dialog.dart';
import 'genre_dialog.dart';
import 'musicbrainz_dialog.dart';
import 'tag_editor.dart';
import 'timeline.dart';
import 'view_switch.dart';
import 'walkthrough.dart';
import 'widgets.dart';
import 'skin.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.library,
    required this.player,
    required this.client,
    required this.downloads,
    required this.onSharesChanged,
    required this.analyzer,
    this.demo,
  });
  final AudioAnalyzer analyzer;
  final LibraryStore library;
  final PlayerController player;
  final SoulseekClient client;
  final DownloadManager downloads;
  final Future<void> Function() onSharesChanged;

  /// Screenshot mode: which state to show (see main.dart).
  final String? demo;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _focus = FocusNode(debugLabel: 'home');
  final _search = TextEditingController();
  late final _searchFocus = FocusNode(debugLabel: 'search', onKeyEvent: (node, e) {
    // Escape leaves the search box and goes back to the songs (the search stays).
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
      _focus.requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  });
  final _scroll = ScrollController();
  String _query = '';
  String? _genre, _artist, _album;
  SortKey? _sortKey = SortKey.artist;
  bool _ascending = true;
  final Set<int> _selected = {};
  int? _anchor;
  List<Track> _view = const [];
  Map<String, double> _albumAvg = const {}; // whole-library album scores
  Section _section = Section.music;

  /// The library page (all music, or a playlist) that stays put while Soulseek, Downloads or Duplicates is open.
  Section _libSection = Section.music;
  int? _playlistId;

  /// Playlists show as their own page (big header, sub-playlists, notes) unless switched to the plain list.
  bool _playlistAsList = false;
  bool _dragging = false;

  // Album view (cover grid on top, the selected album's songs underneath).
  bool _albumView = false;
  bool _tracksView = false; // the big list with covers
  AlbumSort _albumSort = AlbumSort.artist;
  GridGroup _gridGroup = GridGroup.albums;
  bool _albumAscending = true;

  /// The Albums view as a list in rank order instead of covers.
  bool _rankList = false;
  bool get _showRankList => _albumView && _gridGroup == GridGroup.albums && _rankList;
  Map<String, RankedAlbum> _ranking = const {};
  double _coverSize = kDefaultCoverSize;

  /// Row height in the Tracks view (its Size slider): the covers are this minus a little.
  double _trackRowHeight = kBigRowHeight;
  double _gridShare = 0.62; // how much of the height the grid gets
  double _sidebarWidth = kDefaultSidebarWidth;
  final _columnLayout = <TrackColumns, ColumnLayout>{}; // column order and hidden columns, per table
  final _hScroll = <TrackColumns, ScrollController>{};
  final _saveColumns = <TrackColumns, Timer>{};
  /// The albums (or artists) picked in the grid. Cmd-click picks more than one.
  Set<String> _gridAlbums = {};

  /// Every tile the grid shows right now, so keys can find the picked ones' names.
  List<Album> _gridAlbumList = const [];

  /// Pages open over the library (double-click an artist, album or genre), newest last; Back goes down one.
  /// Artists and genres are keyed by their name, albums by [albumKeyOf].
  final _pages = <({PageKind kind, String key})>[];

  /// The album picked in the top page's row of albums.
  String? _pageAlbum;

  /// The rating quick filter on artists' and genres' pages: only songs rated at least this (null: every song).
  /// It stays as set while moving between pages, so 8+ on one artist is 8+ on the next.
  double? _pageMinRating;

  /// The song list's sort from before the first page opened (an album's page lists its songs in album order).
  (SortKey?, bool)? _sortBeforePages;
  Timer? _saveViewTimer;

  Playlist? get _playlist =>
      _libSection == Section.playlist ? lib.playlists.where((p) => p.id == _playlistId).firstOrNull : null;

  // Double-click detection.
  DateTime _lastClick = DateTime(0);
  int _lastClickIndex = -1;
  SortKey? _lastClickColumn;

  // Number-key rating: "7" then "." within 2 seconds = 7.5.
  int? _pendingDigit;
  DateTime _pendingAt = DateTime(0);

  /// Shared by "7" and the "." after it, so one Cmd+Z undoes both.
  Object? _digitRating;

  LibraryStore get lib => widget.library;
  PlayerController get player => widget.player;

  @override
  void initState() {
    super.initState();
    _albumView = lib.getSetting('library_view') == 'albums';
    _tracksView = lib.getSetting('library_view') == 'tracks';
    _albumSort = AlbumSort.parse(lib.getSetting('album_sort'));
    _gridGroup = GridGroup.parse(lib.getSetting('album_group'));
    if (!AlbumSort.forGroup(_gridGroup).contains(_albumSort)) _albumSort = AlbumSort.artist;
    _albumAscending = lib.getSetting('album_ascending') != 'false';
    _rankList = lib.getSetting('album_rank_list') == 'true';
    _coverSize = (double.tryParse(lib.getSetting('album_cover_size') ?? '') ?? kDefaultCoverSize)
        .clamp(kMinCoverSize, kMaxCoverSize);
    _trackRowHeight = (double.tryParse(lib.getSetting('tracks_row_height') ?? '') ?? kBigRowHeight)
        .clamp(kMinTrackRowHeight, kMaxTrackRowHeight);
    _gridShare = (double.tryParse(lib.getSetting('album_grid_share') ?? '') ?? _gridShare).clamp(0.2, 0.85);
    _sidebarWidth = (double.tryParse(lib.getSetting('sidebar_width') ?? '') ?? kDefaultSidebarWidth)
        .clamp(kMinSidebarWidth, kMaxSidebarWidth);
    for (final c in TrackColumns.values) {
      _columnLayout[c] = ColumnLayout.parse(c, lib.getSetting(columnOrderSettingKey(c)));
    }
    if (widget.demo != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _runDemo());
    } else if (lib.getSetting('onboarded') == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showWalkthrough(context, lib, widget.client, onSharesChanged: widget.onSharesChanged);
      });
    }
  }

  Future<void> _runDemo() async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;
    switch (widget.demo) {
      case 'browse':
        setState(() {
          _artist = 'Velvet Harbor';
          _selected.addAll([10, 11]);
          _anchor = 2;
        });
      case 'search':
        _search.text = 'sat';
        setState(() => _query = 'sat');
      case 'soulseek':
        setState(() => _section = Section.soulseek);
      case 'downloads':
        setState(() => _section = Section.downloads);
      case 'settings':
        await _openSettings();
      case 'playlist':
        final pl = lib.createPlaylist('Road Trip', tracks: lib.tracks.where((t) => (t.rating ?? 0) >= 8).take(14).toList());
        lib.createPlaylist('Rainy Sundays');
        lib.createPlaylist('Top Rated', smart: SmartRules(rules: [Rule(RuleField.rating, '>=', '9')]));
        setState(() {
          _section = _libSection = Section.playlist;
          _playlistId = pl.id;
          _sortKey = null;
        });
      case 'smart':
        lib.createPlaylist('Road Trip');
        await showSmartPlaylistDialog(context,
            name: 'Fresh Favourites',
            rules: SmartRules(rules: [Rule(RuleField.rating, '>=', '8'), Rule(RuleField.added, 'within', '30')], limit: 50));
      case 'tags':
        await showTagEditor(context, lib, lib.tracks.where((t) => t.album == 'Lanterns').toList());
      case 'walk1' || 'walk3' || 'walk4':
        await showWalkthrough(context, lib, widget.client,
            onSharesChanged: widget.onSharesChanged, initialStep: int.parse(widget.demo!.substring(4)) - 1);
      case 'vis0' || 'vis1' || 'vis2' || 'vis3':
        await openVisualizer(context, player, widget.analyzer, demo: true, preset: int.parse(widget.demo!.substring(3)));
      case 'duplicates':
        setState(() => _section = Section.duplicates);
      case 'timeline':
        setState(() => _section = Section.timeline);
      case 'tracks':
        setState(() => _tracksView = true);
      case 'artists':
        setState(() {
          _albumView = true;
          _gridGroup = GridGroup.artists;
          _gridAlbums = {artistKey(lib.tracks.firstWhere((t) => t.browseArtist == 'Velvet Harbor'))};
        });
      case 'artistpage':
        _setView(LibraryView.artists);
        final t = lib.tracks.firstWhere((t) => t.browseArtist == 'Velvet Harbor');
        _openArtistPage(groupAlbums([t], AlbumSort.artist, true, group: GridGroup.artists).first);
      case 'albumpage' || 'aero':
        _openPage(PageKind.album, albumKeyOf(lib.tracks.firstWhere((t) => t.album == 'Lanterns')));
      case 'genres':
        _setView(LibraryView.genres);
        setState(() => _gridAlbums = {genreKey(lib.tracks.firstWhere((t) => t.genre.isNotEmpty))});
      case 'genrepage':
        _setView(LibraryView.genres);
        _openPage(PageKind.genre, lib.tracks.firstWhere((t) => t.genre.isNotEmpty).browseGenre);
      case 'albums':
        setState(() {
          _albumView = true;
          _gridAlbums = {albumKey(lib.tracks.firstWhere((t) => t.album == 'Lanterns'))};
        });
      case 'rating':
        await showRatingDialog(context, 7.5, subtitle: 'Glasshouse — Velvet Harbor');
      case 'menu':
        setState(() => _selected.add(lib.tracks[30].id));
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (mounted) await _showContextMenu(const Offset(430, 470));
    }
  }

  @override
  void dispose() {
    _saveViewTimer?.cancel();
    for (final e in _saveColumns.entries) {
      if (e.value.isActive) lib.setSetting(columnOrderSettingKey(e.key), _columnLayout[e.key]!.serialize());
      e.value.cancel();
    }
    for (final c in _hScroll.values) {
      c.dispose();
    }
    _focus.dispose();
    _searchFocus.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ filtering

  static List<String> _distinct(Iterable<String> values) =>
      values.toSet().toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  List<Track> _searchFilter(List<Track> all) {
    final tokens = _query.toLowerCase().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
    if (tokens.isEmpty) return all;
    return all.where((t) => tokens.every(t.searchText.contains)).toList();
  }

  // ------------------------------------------------------------ actions

  List<Track> get _selectedTracks => _view.where((t) => _selected.contains(t.id)).toList();

  List<Track> get _ratingTargets {
    final s = _selectedTracks;
    if (s.isNotEmpty) return s;
    final c = player.current;
    return c == null ? const [] : [c];
  }

  Future<void> _rate(List<Track> targets, double? rating, {Object? group}) async {
    if (targets.isEmpty) return;
    final failed = await lib.setRating(targets, rating, group: group);
    if (failed > 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text("Couldn't save the rating into $failed file${failed == 1 ? '' : 's'} "
              '(it may be read-only or in use).')));
    }
  }

  /// Dragging a rating in the list. Holding Shift rates every selected song
  /// (Shift-pressing the rating of a song outside the selection first extends
  /// the selection to that row).
  Future<void> _rateFromList(Track t, double? rating) {
    final bulk = HardwareKeyboard.instance.isShiftPressed && _selected.contains(t.id) && _selected.length > 1;
    return _rate(bulk ? _selectedTracks : [t], rating);
  }

  /// Cmd+Z: takes back the last change to ratings, song info, artwork, playlists or photos, or brings songs back
  /// from the Trash, and says which.
  Future<void> _undo() async {
    _pendingDigit = null;
    final UndoResult? r;
    try {
      r = await lib.undo();
    } catch (e) {
      _say("Couldn't undo that: $e");
      return;
    }
    if (!mounted) return;
    if (r != null) {
      setState(() {
        // A genre, artist or album picked in the browser may have just gone back to its old name.
        if ((_genre != null && !lib.tracks.any((t) => t.browseGenre == _genre)) ||
            (_artist != null && !lib.tracks.any((t) => t.browseArtist == _artist)) ||
            (_album != null && !lib.tracks.any((t) => t.browseAlbum == _album))) {
          _genre = _artist = _album = null;
        }
      });
    }
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    _say(r == null
        ? 'Nothing to undo.'
        : r.failed == 0
        ? 'Undid ${r.label}.'
        : "Couldn't undo ${r.label} for ${r.failed} file${r.failed == 1 ? '' : 's'}.");
  }

  Future<void> _rateWithDialog(List<Track> targets) async {
    if (targets.isEmpty) return;
    final subtitle = targets.length == 1 ? '${targets.first.title} — ${targets.first.artist}' : '${targets.length} songs';
    final v = await showRatingDialog(context, targets.first.rating, subtitle: subtitle);
    if (v == null) return;
    await _rate(targets, v < 0 ? null : v);
    _focus.requestFocus();
  }

  Future<void> _openSettings() =>
      showSettingsDialog(context, lib, widget.client, onSharesChanged: widget.onSharesChanged);

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _chooseFolder() async {
    String? path;
    try {
      path = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Choose your music folder');
    } catch (e) {
      _say("Couldn't open the folder picker: $e");
      return;
    }
    if (path != null) await lib.setMusicFolder(path);
  }

  /// Files and folders dragged onto the window from Finder.
  Future<void> _pastePlaylistPicture(Playlist pl) async {
    final art = await artFromClipboard();
    if (!mounted) return;
    if (art == null) {
      _say('Copy a picture first (or drop one on the playlist\'s picture).');
      return;
    }
    await lib.setPlaylistPhoto(pl, await art.toTempFile());
  }

  void _dragOver(Offset global) {
    if (FileDrag.instance.isOwnDrop) return;
    final overArt = ArtDrops.hover(global);
    final music = !overArt && (ModalRoute.of(context)?.isCurrent ?? true);
    if (music != _dragging) setState(() => _dragging = music);
  }

  /// Puts [art] on [songs] as their artwork.
  Future<void> _setArtwork(List<Track> songs, PickedArt art) async {
    if (songs.isEmpty) return;
    final paths = songs.map((t) => t.path).toList();
    _say('Setting artwork…');
    final failed = await lib.writeTags(
        'the new artwork on ${songs.length == 1 ? '“${songs.first.title}”' : '${songs.length} songs'}',
        [for (final p in paths) (p, const <String, String>{})],
        picture: art.bytes, pictureMime: art.mime);
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final n = paths.length - failed;
    _say(failed == 0
        ? 'New artwork on ${n == 1 ? 'the song' : 'all $n songs'}.'
        : "Couldn't save the artwork to $failed file${failed == 1 ? '' : 's'}.");
  }

  /// Cmd+V, or Paste Artwork in the menu: the copied picture becomes the artwork of [songs]. Asks first
  /// when they're on more than one album.
  Future<void> _pasteArtwork(List<Track> songs) async {
    final art = await artFromClipboard();
    if (!mounted) return;
    if (art == null) {
      _say('Copy a picture first (or drop one on a cover).');
      return;
    }
    final albums = songs.map(albumKeyOf).toSet().length;
    if (albums > 1) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Use this picture for $albums albums?'),
          content: SizedBox(
            width: 360,
            child: Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Image.memory(art.bytes, width: 72, height: 72, fit: BoxFit.cover),
              ),
              const SizedBox(width: 14),
              Expanded(child: Text('It becomes the artwork of all ${songs.length} selected songs.')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Use Picture')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    await _setArtwork(songs, art);
  }

  Future<void> _onDrop(List<String> paths) async {
    if (paths.isEmpty) return;
    if (lib.musicFolder == null) {
      // No library yet: a single dropped folder becomes the music folder.
      if (paths.length == 1 && FileSystemEntity.isDirectorySync(paths.first)) {
        await lib.setMusicFolder(paths.first);
      } else {
        _say('Choose a music folder first (or drop the folder itself here).');
      }
      return;
    }
    if (lib.importing) {
      _say('Still adding the last batch. Try again in a moment.');
      return;
    }
    _say('Adding music…');
    try {
      final r = await lib.importPaths(paths);
      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      final n = r.paths.length;
      final parts = <String>[
        n == 0 ? 'No music found to add' : 'Added $n song${n == 1 ? '' : 's'}',
        if (r.copied > 0) '${r.copied} copied into your music folder',
        if (r.skipped > 0) '${r.skipped} other file${r.skipped == 1 ? '' : 's'} skipped',
      ];
      _say('${parts.join(', ')}.');
    } catch (e) {
      _say("Couldn't add that music: $e");
    }
  }

  void _playFrom(int index) {
    if (index >= 0 && index < _view.length) player.playList(_view, index);
  }

  void _onRowDown(int i, PointerDownEvent e) {
    _narrowTo = null;
    _focus.requestFocus();
    if (i >= _view.length) return;
    final t = _view[i];
    if (isSecondaryClick(e)) {
      if (!_selected.contains(t.id)) {
        setState(() {
          _selected
            ..clear()
            ..add(t.id);
          _anchor = i;
        });
      }
      _showContextMenu(e.position);
      return;
    }
    final now = DateTime.now();
    // Double-clicking the rating number clears it (DragRating does that), so
    // clicks on it never count toward double-click-to-play.
    final onRating = DragRating.pressedOnRating(e);
    if (!onRating && i == _lastClickIndex && now.difference(_lastClick) < const Duration(milliseconds: 400)) {
      _lastClickIndex = -1;
      // With both clicks on an artist, album or genre name it opens that page; anywhere else it plays.
      final column = TrackTable.pressedColumn(e);
      if (column != _lastClickColumn || !_openPageFor(t, column)) _playFrom(i);
      return;
    }
    _lastClick = now;
    _lastClickIndex = onRating ? -1 : i;
    _lastClickColumn = TrackTable.pressedColumn(e);
    final kb = HardwareKeyboard.instance;
    // Shift on the rating of a selected song rates the whole selection (see [_rateFromList]), so leave it as it is.
    if (onRating && kb.isShiftPressed && _selected.length > 1 && _selected.contains(t.id)) return;
    setState(() {
      if (kb.isShiftPressed && _anchor != null && _anchor! < _view.length) {
        final a = math.min(_anchor!, i), b = math.max(_anchor!, i);
        _selected
          ..clear()
          ..addAll(_view.sublist(a, b + 1).map((t) => t.id));
      } else if (kb.isMetaPressed || kb.isControlPressed) {
        if (!_selected.remove(t.id)) _selected.add(t.id);
        _anchor = i;
      } else if (_selected.length > 1 && _selected.contains(t.id)) {
        // A plain click on one of several selected songs keeps them all for now, so they can be dragged
        // together; if the button comes up without a drag, it narrows to just this song (see [_onRowUp]).
        _narrowTo = i;
        _anchor = i;
      } else {
        _selected
          ..clear()
          ..add(t.id);
        _anchor = i;
      }
    });
  }

  /// The row a plain click on a multi-song selection narrows to once the button comes up, unless a drag starts first.
  int? _narrowTo;

  void _onRowUp(int i) {
    final n = _narrowTo;
    _narrowTo = null;
    if (n == null || n != i || n >= _view.length) return;
    setState(() => _selected
      ..clear()
      ..add(_view[n].id));
  }

  /// What a drag from row [i] carries: every selected song when the row is one of them, else just that song.
  List<Track> _dragTracks(int i) {
    if (i >= _view.length) return const [];
    final t = _view[i];
    return _selected.contains(t.id) ? _selectedTracks : [t];
  }

  Future<void> _showContextMenu(Offset position, {String? artist}) async {
    final targets = _selectedTracks;
    if (targets.isEmpty) return;
    final extras = targets.length > 1 ? extraCopies(findDuplicates(targets)) : const <Track>[];
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        const PopupMenuItem(value: 'play', child: Text('Play')),
        const PopupMenuItem(value: 'next', child: Text('Play Next')),
        const PopupMenuItem(value: 'queue', child: Text('Add to Queue')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'rate', child: Text('Set Rating…')),
        const PopupMenuItem(value: 'clear', child: Text('Clear Rating')),
        const PopupMenuDivider(),
        PopupMenuItem(value: 'edit', child: Text(targets.length > 1 ? 'Edit Info for ${targets.length} Songs…' : 'Edit Info…')),
        if (canPasteArt) const PopupMenuItem(value: 'pasteart', child: Text('Paste Artwork')),
        const PopupMenuItem(value: 'genre', child: Text('Set Genre…')),
        const PopupMenuItem(value: 'fetchgenre', child: Text('Fetch Genres…')),
        const PopupMenuItem(value: 'mb', child: Text('Match with MusicBrainz…')),
        const PopupMenuItem(value: 'addpl', child: Text('Add to Playlist…')),
        if (_playlist != null && !_playlist!.isSmart)
          const PopupMenuItem(value: 'rmpl', child: Text('Remove from Playlist')),
        const PopupMenuDivider(),
        if (Platform.isMacOS) const PopupMenuItem(value: 'reveal', child: Text('Show in Finder')),
        if (Platform.isWindows) const PopupMenuItem(value: 'reveal', child: Text('Show in File Explorer')),
        if (extras.isNotEmpty)
          PopupMenuItem(
            value: 'dupes',
            child: Text('Remove ${extras.length} Duplicate${extras.length == 1 ? '' : 's'}…'),
          ),
        PopupMenuItem(
          value: 'trash',
          child: Row(children: [
            Expanded(child: Text(targets.length > 1 ? 'Move ${targets.length} Songs to $trashName…' : 'Move to $trashName…')),
            Text(Platform.isMacOS ? '⌫' : 'Del', style: TextStyle(color: Skin.white38)),
          ]),
        ),
        if (artist != null) ...[const PopupMenuDivider(), ..._artistPhotoItems(artist)],
      ],
    );
    if (!mounted) return;
    if (artist != null && choice != null && choice.startsWith('photo-')) {
      await _artistPhotoAction(ArtistPhotos.instance, artist, choice);
      _focus.requestFocus();
      return;
    }
    switch (choice) {
      case 'play':
        _playFrom(_view.indexOf(targets.first));
      case 'next':
        player.playNext(targets);
      case 'queue':
        player.addToQueue(targets);
      case 'rate':
        await _rateWithDialog(targets);
      case 'clear':
        await _rate(targets, null);
      case 'reveal':
        if (Platform.isWindows) {
          await Process.run('explorer.exe', ['/select,${targets.first.path}']);
        } else {
          await Process.run('open', ['-R', targets.first.path]);
        }
      case 'edit':
        await showTagEditor(context, lib, targets);
      case 'pasteart':
        await _pasteArtwork(targets);
      case 'genre':
        await showGenreDialog(context, lib, targets);
      case 'fetchgenre':
        await showFetchGenresDialog(context, lib, targets);
      case 'mb':
        await showMusicBrainzDialog(context, lib, targets);
      case 'addpl':
        await _addToPlaylist(targets, position);
      case 'rmpl':
        lib.removeFromPlaylist(_playlist!, targets);
        setState(_selected.clear);
      case 'dupes':
        await _trashDuplicates(extras);
      case 'trash':
        await _trash(targets);
    }
    _focus.requestFocus();
  }

  /// Right-click on a genre in the browser: rename it everywhere (or merge it into another).
  Future<void> _genreMenu(String genre, Offset position) async {
    final unknown = genre == 'Unknown Genre' && lib.tracks.every((t) => t.genre != genre);
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        PopupMenuItem(value: 'rename', child: Text(unknown ? 'Set Genre…' : 'Rename Genre…')),
      ],
    );
    if (!mounted || choice != 'rename') return;
    final tracks = lib.tracks.where((t) => t.browseGenre == genre).toList();
    final renamed = await showGenreDialog(context, lib, tracks, renaming: unknown ? '' : genre);
    if (!mounted) return;
    if (renamed != null) {
      final name = renamed.isEmpty ? 'Unknown Genre' : renamed;
      setState(() {
        _genre = name;
        _artist = _album = null;
        // A renamed genre's page follows it to the new name.
        for (var i = 0; i < _pages.length; i++) {
          if (_pages[i] == (kind: PageKind.genre, key: genre)) _pages[i] = (kind: PageKind.genre, key: name);
        }
      });
    }
    _focus.requestFocus();
  }

  Future<void> _addToPlaylist(List<Track> targets, Offset position) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final normal = lib.playlists.where((p) => !p.isSmart).toList();
    final choice = await showMenu<int>(
      context: context,
      position: RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        const PopupMenuItem(value: -1, child: Text('New Playlist…')),
        if (normal.isNotEmpty) const PopupMenuDivider(),
        for (final (p, depth) in playlistOutline(lib.playlists))
          if (!p.isSmart)
            PopupMenuItem(
              value: p.id,
              child: Padding(padding: EdgeInsets.only(left: depth * 14.0), child: Text(p.name)),
            ),
      ],
    );
    if (choice == null || !mounted) return;
    if (choice == -1) {
      final name = await askName(context, 'New Playlist', 'Untitled Playlist');
      if (name != null) lib.createPlaylist(name, tracks: targets);
    } else {
      lib.addToPlaylist(normal.firstWhere((p) => p.id == choice), targets);
    }
  }

  /// Moves [targets] to the Trash. With [ask] false (Cmd+Delete on Mac) there is
  /// no prompt: the files still go to the Trash, where Put Back restores them.
  /// [name] is the album (or artist) they all belong to, when a picked cover is going.
  Future<void> _trash(List<Track> targets, {bool ask = true, String? name}) async {
    final ok = !ask ||
        await _confirmTrash(targets,
            title: name == null
                ? null
                : 'Move “$name” (${targets.length == 1 ? '1 song' : '${targets.length} songs'}) to the $trashName?');
    if (!ok) return;
    final failed = await lib.trashTracks(targets);
    if (!mounted) return;
    setState(() {
      _selected.clear();
      if (name != null) _gridAlbums = {};
    });
    final moved = targets.length - failed;
    if (failed > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Couldn't move $failed file(s) to the $trashName.")));
    } else if (!ask && moved > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(name != null
              ? 'Moved “$name” to the $trashName.'
              : moved == 1
              ? 'Moved “${targets.first.title}” to the $trashName.'
              : 'Moved $moved songs to the $trashName.')));
    }
  }

  /// Moves [extras] (from [extraCopies]) to the Trash after one prompt, keeping one copy of each song.
  Future<void> _trashDuplicates(List<Track> extras) async {
    if (extras.isEmpty) return;
    final ok = await _confirmTrash(extras,
        title: extras.length == 1 ? 'Remove 1 duplicate?' : 'Remove ${extras.length} duplicates?',
        intro: 'One copy of each song stays: the one you rated or played most, otherwise the best quality file. ');
    if (ok) await _trash(extras, ask: false);
  }

  Future<bool> _confirmTrash(List<Track> targets, {String? title, String intro = ''}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title ??
            (targets.length == 1 ? 'Move “${targets.first.title}” to the $trashName?' : 'Move ${targets.length} songs to the $trashName?')),
        content: Text(intro +
            (Platform.isMacOS || Platform.isWindows
            ? 'The files go to the $trashName, so you can still get them back from there. A folder left with no music in it goes too.'
            : 'The files are deleted from this device. A folder left with no music in it is deleted too.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          // Focused from the start, so Enter (or Space) moves the files, as in Finder.
          FilledButton(autofocus: true, onPressed: () => Navigator.pop(ctx, true), child: Text('Move to $trashName')),
        ],
      ),
    );
    return ok == true;
  }

  void _moveSelection(int delta) {
    if (_view.isEmpty) return;
    var i = _anchor ?? -1;
    i = (i + delta).clamp(0, _view.length - 1);
    setState(() {
      _selected
        ..clear()
        ..add(_view[i].id);
      _anchor = i;
    });
    // Keep the row on screen.
    if (_scroll.hasClients) {
      final row = _rowHeight;
      final top = i * row;
      final pos = _scroll.position;
      if (top < pos.pixels) {
        _scroll.jumpTo(top);
      } else if (top + row > pos.pixels + pos.viewportDimension) {
        _scroll.jumpTo(math.min(pos.maxScrollExtent, top + row - pos.viewportDimension));
      }
    }
  }

  /// Cmd+F (Ctrl+F elsewhere): jump to the search box with its text selected.
  void _focusSearch() {
    if (_section != Section.music && _section != Section.playlist) {
      setState(() => _section = _libSection);
    }
    _searchFocus.requestFocus();
    _search.selection = TextSelection(baseOffset: 0, extentOffset: _search.text.length);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (e is KeyDownEvent &&
        e.logicalKey == LogicalKeyboardKey.keyF &&
        (HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed)) {
      _focusSearch();
      return KeyEventResult.handled;
    }
    // Cmd+1 / 2 / 3 / 4: Songs, Tracks, Albums, Artists.
    final library = _section == Section.music || _section == Section.playlist;
    if (e is KeyDownEvent &&
        library &&
        (HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed)) {
      final i = [
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
        LogicalKeyboardKey.digit4,
        LogicalKeyboardKey.digit5,
      ].indexOf(e.logicalKey);
      if (i >= 0) {
        _setView(LibraryView.values[i]);
        return KeyEventResult.handled;
      }
    }
    // Typing in the search box must not rate songs.
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx != null && (ctx.widget is EditableText || ctx.findAncestorWidgetOfExactType<EditableText>() != null)) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    // Escape on an artist's, album's or genre's page goes back to where it was opened from.
    if (e is KeyDownEvent && k == LogicalKeyboardKey.escape && _pages.isNotEmpty && (_section == Section.music || _section == Section.playlist)) {
      _closePage();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown) {
      _moveSelection(1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      _moveSelection(-1);
      return KeyEventResult.handled;
    }
    if (e is KeyRepeatEvent) return KeyEventResult.ignored;
    // Cmd+Z undoes the last change, wherever you are in the window.
    if (k == LogicalKeyboardKey.keyZ &&
        (HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed) &&
        !HardwareKeyboard.instance.isShiftPressed &&
        !HardwareKeyboard.instance.isAltPressed) {
      _undo();
      return KeyEventResult.handled;
    }
    if (_section != Section.music && _section != Section.playlist && k != LogicalKeyboardKey.space) {
      return KeyEventResult.ignored;
    }
    // Cmd+A picks every song in the list (an album's songs, in the album view).
    if (k == LogicalKeyboardKey.keyA &&
        (HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed)) {
      setState(() {
        _selected
          ..clear()
          ..addAll(_view.map((t) => t.id));
        _anchor = _view.isEmpty ? null : 0;
      });
      return KeyEventResult.handled;
    }
    // Cmd+V: a copied picture becomes the selected songs' artwork, or with no songs picked, the open playlist's picture.
    if (k == LogicalKeyboardKey.keyV &&
        canPasteArt &&
        (HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed)) {
      final s = _selectedTracks;
      if (s.isNotEmpty) {
        _pasteArtwork(s);
      } else if (_playlist != null) {
        _pastePlaylistPicture(_playlist!);
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyI && (HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed)) {
      final s = _selectedTracks;
      if (s.isNotEmpty) showTagEditor(context, lib, s);
      return KeyEventResult.handled;
    }
    // Delete asks first; Cmd+Delete or Ctrl+Delete (as in Finder) moves straight to the Trash.
    // Elsewhere files are deleted for good, so the prompt always shows.
    // With covers picked in the grid and no songs, it's those albums (or artists) that go.
    if (k == LogicalKeyboardKey.backspace || k == LogicalKeyboardKey.delete) {
      final quick = Platform.isMacOS &&
          (HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed);
      final s = _selectedTracks;
      if (s.isNotEmpty) {
        _trash(s, ask: !quick);
      } else if (_albumView && _gridAlbums.isNotEmpty && _view.isNotEmpty) {
        final picked = _gridAlbumList.where((a) => _gridAlbums.contains(a.key)).toList();
        _trash(List.of(_view), ask: !quick, name: picked.length == 1 ? picked.first.title : null);
      }
      return KeyEventResult.handled;
    }
    // Space plays the selected song straight away. When that song is already
    // the one playing (or nothing is selected), it pauses and resumes instead.
    if (k == LogicalKeyboardKey.space) {
      final s = library ? _selectedTracks : const <Track>[];
      if (s.isNotEmpty && player.current?.id != s.first.id) {
        _playFrom(_view.indexOf(s.first));
      } else {
        player.toggle();
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      final s = _selectedTracks;
      if (s.isNotEmpty) _playFrom(_view.indexOf(s.first));
      return KeyEventResult.handled;
    }
    final ch = e.character;
    // Shift+number works too (its character would be "!", "@" and so on).
    final keyIndex = _digitKeys.indexOf(k);
    final digit = keyIndex < 0 ? -1 : keyIndex % 10;
    if (digit >= 0 || (ch != null && ch.length == 1 && '0123456789'.contains(ch))) {
      final d = digit >= 0 ? digit : int.parse(ch!);
      _pendingDigit = d == 0 ? null : d;
      _pendingAt = DateTime.now();
      _rate(_ratingTargets, d == 0 ? 10 : d.toDouble(), group: _digitRating = Object());
      return KeyEventResult.handled;
    }
    if ((ch == '.' || ch == ',' || k == LogicalKeyboardKey.period || k == LogicalKeyboardKey.numpadDecimal) &&
        _pendingDigit != null) {
      if (DateTime.now().difference(_pendingAt) < const Duration(seconds: 2)) {
        _rate(_ratingTargets, _pendingDigit! + 0.5, group: _digitRating);
      }
      _pendingDigit = null;
      return KeyEventResult.handled;
    }
    if (ch == '-') {
      _rate(_ratingTargets, null);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Shows a song in the library: switches to Music, clears anything that
  /// would hide it, selects it and scrolls it into the middle of the list.
  Future<void> _revealInLibrary(String path) async {
    final t = lib.tracks.where((t) => t.path == path).firstOrNull;
    if (t == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text("That song isn't in your library yet. Give it a moment and try again."),
        duration: Duration(seconds: 2),
      ));
      return;
    }
    setState(() {
      _section = _libSection = Section.music;
      _playlistId = null;
      _query = '';
      _search.clear();
      _genre = _artist = _album = null;
      if (_albumView) {
        _gridAlbums = {
          switch (_gridGroup) {
            GridGroup.artists => artistKey(t),
            GridGroup.genres => genreKey(t),
            GridGroup.albums => albumKey(t),
          },
        };
      }
      _clearPages();
      _selected
        ..clear()
        ..add(t.id);
    });
    // Let the list rebuild with the song in it before scrolling to it.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final i = _view.indexWhere((v) => v.id == t.id);
    if (i < 0) return;
    _anchor = i;
    if (_scroll.hasClients) {
      final pos = _scroll.position;
      final top = i * kRowHeight - (pos.viewportDimension - kRowHeight) / 2;
      _scroll.jumpTo(top.clamp(0.0, pos.maxScrollExtent).toDouble());
    }
    _focus.requestFocus();
  }

  // ------------------------------------------------------------ album view

  /// Remembers the album view's settings (batched, so dragging a slider doesn't write every frame).
  void _saveViewSettings() {
    if (widget.demo != null) return;
    _saveViewTimer?.cancel();
    _saveViewTimer = Timer(const Duration(milliseconds: 400), () {
      lib.setSetting('library_view', _albumView ? 'albums' : (_tracksView ? 'tracks' : 'songs'));
      lib.setSetting('album_sort', _albumSort.name);
      lib.setSetting('album_group', _gridGroup.name);
      lib.setSetting('album_ascending', '$_albumAscending');
      lib.setSetting('album_rank_list', '$_rankList');
      lib.setSetting('album_cover_size', _coverSize.toStringAsFixed(0));
      lib.setSetting('album_grid_share', _gridShare.toStringAsFixed(3));
      lib.setSetting('tracks_row_height', _trackRowHeight.toStringAsFixed(0));
      lib.setSetting('sidebar_width', _sidebarWidth.toStringAsFixed(0));
    });
  }

  LibraryView get _libraryView => !_albumView
      ? (_tracksView ? LibraryView.tracks : LibraryView.songs)
      : switch (_gridGroup) {
          GridGroup.artists => LibraryView.artists,
          GridGroup.genres => LibraryView.genres,
          GridGroup.albums => LibraryView.albums,
        };

  /// Browse, Tracks, Albums or Artists (the switch at the top left, or Cmd+1 to 4).
  void _setView(LibraryView v) {
    if (v == _libraryView) return;
    setState(() {
      _albumView = v == LibraryView.albums || v == LibraryView.artists || v == LibraryView.genres;
      _tracksView = v == LibraryView.tracks;
      if (_albumView) {
        _gridGroup = switch (v) {
          LibraryView.artists => GridGroup.artists,
          LibraryView.genres => GridGroup.genres,
          _ => GridGroup.albums,
        };
        if (!AlbumSort.forGroup(_gridGroup).contains(_albumSort)) _albumSort = AlbumSort.artist;
      }
      _gridAlbums = {};
      _clearPages();
      _genre = _artist = _album = null;
      _selected.clear();
      _anchor = null;
    });
    _saveViewSettings();
    _focus.requestFocus();
  }

  double get _rowHeight => !_albumView && _tracksView ? _trackRowHeight : kRowHeight;

  Widget _viewSwitch({bool compact = false}) => ViewSwitch(value: _libraryView, onChanged: _setView, compact: compact);

  void _selectGridAlbums(Set<String> keys) {
    setState(() {
      _gridAlbums = keys;
      _selected.clear();
      _anchor = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _focus.requestFocus();
  }

  /// Right-click on a cover: the menu acts on every song of the picked albums (just [a] unless it's one of several).
  Future<void> _albumContextMenu(Album a, Offset position, List<Album> albums) async {
    final keys = _gridAlbums.contains(a.key) ? _gridAlbums : {a.key};
    final picked = albums.where((x) => keys.contains(x.key)).toList();
    setState(() {
      _gridAlbums = keys;
      _selected
        ..clear()
        ..addAll(picked.expand((x) => x.tracks).map((t) => t.id));
      _anchor = null;
    });
    // Let the song list update to these albums before the menu reads the selection.
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) await _showContextMenu(position, artist: a.isArtist && picked.length == 1 ? a.title : null);
  }

  Widget _albumLayout(List<Track> all, List<Album> albums) {
    return LayoutBuilder(builder: (context, box) {
      var gridHeight = (box.maxHeight * _gridShare).clamp(120.0, math.max(120.0, box.maxHeight - 140)).toDouble();
      // One artist picked: their header sits above the songs.
      final artist = _gridGroup == GridGroup.artists && _gridAlbums.length == 1
          ? albums.where((a) => a.key == _gridAlbums.first).firstOrNull
          : null;
      // A short album doesn't need the whole song area: give the empty space to the covers.
      const divider = 5.0, statusBar = 22.0;
      final fixed = divider + statusBar + (artist != null ? _kArtistHeaderHeight : 0);
      final songsNeeded = (kRowHeight + 2) + _view.length * kRowHeight + 4;
      if (_gridAlbums.isNotEmpty && box.maxHeight - gridHeight - fixed > songsNeeded) {
        gridHeight = box.maxHeight - fixed - songsNeeded;
      }
      return Column(children: [
        SizedBox(
          height: gridHeight,
          child: AlbumGrid(
            // Remembers how far down the covers were, so coming back from a page (or another view) finds them there.
            key: PageStorageKey('grid-$_scrollScope-${_gridGroup.name}${_showRankList ? '-ranking' : ''}'),
            albums: albums,
            selected: _gridAlbums,
            onSelect: _selectGridAlbums,
            // Double-clicking an artist or genre opens its page; an album starts playing.
            onPlay: (a) => a.isArtist
                ? _openArtistPage(a)
                : a.isGenre
                ? _openPage(PageKind.genre, a.title)
                : player.playList(a.tracks),
            onContextMenu: (a, position) => _albumContextMenu(a, position, albums),
            onArt: (a, art) => _setArtwork(a.tracks, art),
            sort: _albumSort,
            ascending: _albumAscending,
            onSort: (sort, asc) {
              setState(() {
                _albumSort = sort;
                _albumAscending = asc;
              });
              _saveViewSettings();
            },
            group: _gridGroup,
            leading: (roomy) => _viewSwitch(compact: !roomy),
            coverSize: _coverSize,
            onCoverSize: (v) {
              setState(() => _coverSize = v);
              _saveViewSettings();
            },
            newSince: lib.newSince,
            ranking: _showRankList ? _ranking : null,
            onRankList: _gridGroup != GridGroup.albums
                ? null
                : (list) {
                    setState(() => _rankList = list);
                    _saveViewSettings();
                    _focus.requestFocus();
                  },
          ),
        ),
        // Drag this line to give the covers or the songs more room.
        MouseRegion(
          cursor: SystemMouseCursors.resizeRow,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragUpdate: (d) {
              setState(() => _gridShare = ((gridHeight + d.delta.dy) / box.maxHeight).clamp(0.2, 0.85));
            },
            onVerticalDragStart: (_) => setState(() => _gridShare = gridHeight / box.maxHeight),
            onVerticalDragEnd: (_) => _saveViewSettings(),
            child: Container(
              height: 5,
              alignment: Alignment.center,
              child: const Divider(height: 1, thickness: 1),
            ),
          ),
        ),
        if (artist != null) _artistHeader(artist),
        Expanded(child: _libraryTable(TrackColumns.albums)),
        _statusBar(),
      ]);
    });
  }

  /// Opens the full page for [a] (double-click in the Artists view), keeping them picked in the grid.
  void _openArtistPage(Album a) {
    _gridAlbums = {a.key};
    _openPage(PageKind.artist, a.title);
  }

  /// Double-click on an artist, album or genre name in a song list: opens its page. False when [column] isn't one
  /// of those, the name is blank, or that page is already showing (then the song plays as usual).
  bool _openPageFor(Track t, SortKey? column) {
    final ({PageKind kind, String key}) page;
    switch (column) {
      case SortKey.artist when t.artist.isNotEmpty:
        // Someone with no songs of their own ("Aviana feat. Marcus Vik") goes to the album artist's page.
        final own = lib.tracks.any((x) => x.browseArtist == t.artist);
        page = (kind: PageKind.artist, key: own ? t.artist : t.browseArtist);
      case SortKey.album when t.album.isNotEmpty:
        page = (kind: PageKind.album, key: albumKeyOf(t));
      case SortKey.genre when t.genre.isNotEmpty:
        page = (kind: PageKind.genre, key: t.browseGenre);
      default:
        return false;
    }
    if (_pages.lastOrNull == page) return false;
    _openPage(page.kind, page.key);
    return true;
  }

  /// Double-click in the now playing bar: opens the playing song's album page, or its artist's for the name.
  void _openNowPlaying(SortKey column) {
    final t = player.current;
    if (t == null) return;
    // Pages open over the song list, so come back to it from Search, Downloads and the like first.
    if (_section != Section.music && _section != Section.playlist) setState(() => _section = _libSection);
    _openPageFor(t, column);
  }

  void _openPage(PageKind kind, String key) {
    setState(() {
      _sortBeforePages ??= (_sortKey, _ascending);
      _pages.add((kind: kind, key: key));
      _pageAlbum = null;
      _applyPageSort();
      _selected.clear();
      _anchor = null;
    });
    // No jump to the top here: the page's list starts there anyway, and jumping the library's list first would make
    // it forget where it was.
    _focus.requestFocus();
  }

  /// Back one page (Esc or the Back button); from the first, back to the library as it was left.
  void _closePage() {
    setState(() {
      if (_pages.length <= 1) {
        _clearPages();
      } else {
        _pages.removeLast();
        _pageAlbum = null;
        _applyPageSort();
      }
      _selected.clear();
      _anchor = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _focus.requestFocus();
  }

  /// Closes every page and puts the library's sort back. Call inside setState.
  void _clearPages() {
    _pages.clear();
    _pageAlbum = null;
    if (_sortBeforePages case (final key, final asc)) {
      _sortKey = key;
      _ascending = asc;
    }
    _sortBeforePages = null;
  }

  /// An album's page lists its songs in album order; artists and genres keep the library's sort.
  void _applyPageSort() {
    final before = _sortBeforePages;
    if (_pages.isEmpty || before == null) return;
    if (_pages.last.kind == PageKind.album) {
      _sortKey = null; // as the album runs: disc, then track number
      _ascending = true;
    } else {
      _sortKey = before.$1 ?? SortKey.artist;
      _ascending = before.$1 == null ? true : before.$2;
    }
  }

  /// What the Back button on the top page says.
  String get _pageBackLabel {
    if (_pages.length > 1) {
      final p = _pages[_pages.length - 2];
      return p.kind == PageKind.album ? p.key.split('\u0000').last : p.key;
    }
    return _playlist?.name ?? _libraryView.label;
  }

  /// The page for [ref], from the whole library (and sets [_view] to its songs). Null when nothing in the library
  /// belongs to it any more (renamed or deleted).
  Widget? _pageView(({PageKind kind, String key}) ref, RatingPrior prior, Set<String> singles) {
    final tracks = lib.tracks
        .where((t) => switch (ref.kind) {
              PageKind.artist => t.browseArtist == ref.key,
              PageKind.album => albumKeyOf(t) == ref.key,
              PageKind.genre => t.browseGenre == ref.key,
            })
        .toList();
    if (tracks.isEmpty) return null;
    final group = switch (ref.kind) {
      PageKind.artist => GridGroup.artists,
      PageKind.album => GridGroup.albums,
      PageKind.genre => GridGroup.genres,
    };
    final c = groupAlbums(tracks, AlbumSort.artist, true, group: group, prior: prior, singles: singles).first;
    final albums = switch (ref.kind) {
      PageKind.artist => artistPageAlbums(c, prior, singles: singles),
      PageKind.genre => genrePageAlbums(c, prior, singles: singles),
      PageKind.album => const <Album>[],
    };
    final pick = albums.where((a) => a.key == _pageAlbum).firstOrNull;
    if (pick == null) _pageAlbum = null;
    // Albums have no quick filter: their page always lists the whole album.
    final min = ref.kind == PageKind.album ? null : _pageMinRating;
    List<Track> rated(List<Track> songs) => min == null ? songs : songs.where((t) => passesMinRating(t, min)).toList();
    _view = sortTracks(rated(pick?.tracks ?? c.tracks), _sortKey, _ascending, albumAverage: _albumAvg);

    Future<void> songsMenu(List<Track> songs, Offset position, {String? albumKey}) async {
      setState(() {
        if (albumKey != null) _pageAlbum = albumKey;
        _selected
          ..clear()
          ..addAll(songs.map((t) => t.id));
        _anchor = null;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) await _showContextMenu(position);
    }

    return CollectionPage(
      key: ValueKey('page-${ref.kind.name}-${ref.key}'),
      kind: ref.kind,
      collection: c,
      albums: albums,
      selectedAlbum: _pageAlbum,
      onSelectAlbum: (al) {
        setState(() {
          _pageAlbum = al?.key;
          _selected.clear();
          _anchor = null;
        });
        if (_scroll.hasClients) _scroll.jumpTo(0);
        _focus.requestFocus();
      },
      onOpenAlbum: (al) => _openPage(PageKind.album, al.key),
      onAlbumMenu: (al, position) => songsMenu(al.tracks, position, albumKey: al.key),
      onBack: _closePage,
      backLabel: _pageBackLabel,
      // With the quick filter on, Play and Shuffle play just the songs that pass it.
      onPlay: () => player.playList(rated(c.tracks)),
      onShuffle: () => player.playShuffled(rated(c.tracks)),
      onMenu: switch (ref.kind) {
        PageKind.artist => (position) => _artistPhotoMenu(c.title, position),
        PageKind.album => (position) => songsMenu(c.tracks, position),
        PageKind.genre => (position) => _genreMenu(c.title, position),
      },
      menuTooltip: switch (ref.kind) {
        PageKind.artist => 'Artist photo',
        PageKind.album => 'Album',
        PageKind.genre => 'Genre',
      },
      onOpenArtist: ref.kind == PageKind.album ? () => _openPage(PageKind.artist, c.artist) : null,
      onArt: ref.kind == PageKind.album ? (art) => _setArtwork(c.tracks, art) : null,
      newSince: lib.newSince,
      minRating: min,
      onMinRating: ref.kind == PageKind.album
          ? null
          : (v) {
              setState(() {
                _pageMinRating = v;
                _selected.clear();
                _anchor = null;
              });
              if (_scroll.hasClients) _scroll.jumpTo(0);
              _focus.requestFocus();
            },
      songs: Column(children: [
        Expanded(
          child: min != null && _view.isEmpty
              ? Center(
                  key: const ValueKey('page-min-rating-empty'),
                  child: Text('No songs rated ${formatRating(min)} or higher here yet',
                      style: TextStyle(fontSize: 13, color: Skin.white38)),
                )
              : _trackTable(TrackColumns.albums),
        ),
        _statusBar(),
      ]),
    );
  }

  static const _kArtistHeaderHeight = 84.0;

  /// Above the songs of the chosen artist: their photo, name and numbers.
  Widget _artistHeader(Album a) {
    final facts = [
      artistSummary(a),
      if (a.hasScore) 'score ${a.score.toStringAsFixed(1)}',
      if (a.plays > 0) '${a.plays} play${a.plays == 1 ? '' : 's'}',
    ].join(' · ');
    return Container(
      height: _kArtistHeaderHeight,
      color: Skin.strip(const Color(0xFF242426)),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Row(children: [
        GestureDetector(
          onSecondaryTapDown: (d) => _artistPhotoMenu(a.title, d.globalPosition),
          child: ArtistPhoto(artist: a.title, size: 64, coverPath: a.coverPath),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(a.title,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 3),
            Text(facts, style: TextStyle(fontSize: 12, color: Skin.white54)),
          ]),
        ),
        const SizedBox(width: 10),
        FilledButton.icon(
          onPressed: () => player.playList(a.tracks),
          icon: const Icon(Icons.play_arrow, size: 18),
          label: const Text('Play'),
        ),
        const SizedBox(width: 6),
        OutlinedButton.icon(
          onPressed: () => player.playShuffled(a.tracks),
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
              _artistPhotoMenu(a.title, box.localToGlobal(box.size.bottomLeft(Offset.zero)));
            },
          ),
        ),
      ]),
    );
  }

  /// Choose your own photo for an artist, look again, or have none.
  Future<void> _artistPhotoMenu(String artist, Offset position) async {
    final photos = ArtistPhotos.instance;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size),
      items: _artistPhotoItems(artist),
    );
    if (choice == null || !mounted) return;
    await _artistPhotoAction(photos, artist, choice);
  }

  List<PopupMenuEntry<String>> _artistPhotoItems(String artist) => [
        const PopupMenuItem(value: 'photo-choose', child: Text('Choose Artist Photo…')),
        if (ArtistPhotos.instance.enabled)
          const PopupMenuItem(value: 'photo-again', child: Text('Find Artist Photo Again')),
        const PopupMenuItem(value: 'photo-none', child: Text('Remove Artist Photo')),
      ];

  Future<void> _artistPhotoAction(ArtistPhotos photos, String artist, String choice) async {
    /// Changes the photo, keeping the old one for Cmd+Z.
    Future<void> change(Future<void> Function() to) async {
      final putBack = await photos.keep(artist);
      await to();
      lib.undoHistory.add(UndoStep('the photo change for $artist', () async {
        await putBack();
        return 0;
      }));
    }

    switch (choice) {
      case 'photo-choose':
        final r = await FilePicker.platform.pickFiles(type: FileType.image, dialogTitle: 'Choose a photo of $artist');
        final path = r?.files.single.path;
        if (path != null) await change(() => photos.setCustom(artist, path));
      case 'photo-again':
        await change(() => photos.findAgain(artist));
      case 'photo-none':
        await change(() => photos.remove(artist));
    }
  }

  /// Which list the library is showing (all music or one playlist), so each keeps its own scroll position.
  String get _scrollScope => _libSection == Section.playlist ? 'playlist-$_playlistId' : 'music';

  /// The library's own song list (not a page's). It remembers how far down it was, so coming back from an artist's,
  /// album's or genre's page, a playlist or another view puts it back where it was instead of at the top.
  Widget _libraryTable(TrackColumns columns) =>
      KeyedSubtree(key: PageStorageKey('songs-$_scrollScope-${columns.name}'), child: _trackTable(columns));

  Widget _trackTable(TrackColumns columns) => TrackTable(
        tracks: _view,
        current: player.current,
        playing: player.playing,
        selected: _selected,
        sortKey: _sortKey,
        ascending: _ascending,
        scroll: _scroll,
        columns: columns,
        layout: _columnLayout[columns],
        horizontalScroll: _hScroll[columns] ??= ScrollController(),
        onLayout: (layout) {
          setState(() => _columnLayout[columns] = layout);
          // Resizing calls this on every mouse move: save once it settles.
          _saveColumns[columns]?.cancel();
          _saveColumns[columns] = Timer(const Duration(milliseconds: 300),
              () => lib.setSetting(columnOrderSettingKey(columns), layout.serialize()));
        },
        albumAverages: _albumAvg,
        rowHeight: columns == TrackColumns.tracks ? _trackRowHeight : null,
        onSort: (k) => setState(() {
          if (k == _sortKey) {
            _ascending = !_ascending;
          } else {
            _sortKey = k;
            _ascending = true;
          }
        }),
        onRowDown: _onRowDown,
        onRowUp: _onRowUp,
        dragTracks: _dragTracks,
        onDragStarted: () => _narrowTo = null,
        onRate: _rateFromList,
        numberRows: _playlist != null && _sortKey == null,
      );

  static final _digitKeys = [
    LogicalKeyboardKey.digit0, LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4, LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit6, LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8, LogicalKeyboardKey.digit9,
    LogicalKeyboardKey.numpad0, LogicalKeyboardKey.numpad1, LogicalKeyboardKey.numpad2, LogicalKeyboardKey.numpad3,
    LogicalKeyboardKey.numpad4, LogicalKeyboardKey.numpad5, LogicalKeyboardKey.numpad6, LogicalKeyboardKey.numpad7,
    LogicalKeyboardKey.numpad8, LogicalKeyboardKey.numpad9,
  ];

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return SkinBackdrop(child: Scaffold(
      body: DropTarget(
        enable: widget.demo == null,
        // Over a picture box (an album cover, a playlist's picture, a dialog's artwork) the drop is a
        // new picture for it; anywhere else in the main window it's music to add.
        onDragEntered: (d) => _dragOver(d.globalPosition),
        onDragUpdated: (d) => _dragOver(d.globalPosition),
        onDragExited: (_) {
          ArtDrops.clear();
          setState(() => _dragging = false);
        },
        onDragDone: (d) {
          setState(() => _dragging = false);
          // Songs dragged out and back in: Lemon's own drag takes care of those.
          if (FileDrag.instance.isOwnDrop) return;
          final paths = d.files.map((f) => f.path).where((p) => p.isNotEmpty).toList();
          if (ArtDrops.drop(d.globalPosition, paths)) return;
          // A dialog is open over the window: it isn't a place to drop music.
          if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
          _onDrop(paths);
        },
        child: Stack(children: [
          Positioned.fill(child: _body()),
          if (_dragging) const Positioned.fill(child: IgnorePointer(child: _DropOverlay())),
        ]),
      ),
    ));
  }

  Widget _body() {
    return Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: ListenableBuilder(
          listenable: Listenable.merge([lib, player, widget.client, widget.downloads]),
          builder: (context, _) {
            final inLibrary = _section == Section.music || _section == Section.playlist;
            final pl = _playlist;
            final all = _searchFilter(pl == null ? lib.tracks : lib.tracksFor(pl));
            final prior = lib.ratingPrior;
            final singles = singleKeys(lib.tracks);
            _albumAvg = albumScores(lib.tracks, prior);
            var albums = const <Album>[];
            if (_albumView) {
              albums = groupAlbums(all, _albumSort, _albumAscending,
                  group: _gridGroup, prior: prior, singles: singles);
              if (_showRankList) {
                final ranked = rankAlbums(albums, _albumAvg);
                albums = ranked.albums;
                _ranking = ranked.ranking;
              }
              _gridAlbumList = albums;
              // The songs of every picked album, in grid order (all songs when none is picked).
              final sel = albums.where((a) => _gridAlbums.contains(a.key)).toList();
              if (sel.length != _gridAlbums.length) _gridAlbums = {for (final a in sel) a.key};
              _view = sortTracks(sel.isEmpty ? all : [for (final a in sel) ...a.tracks], _sortKey, _ascending,
                  albumAverage: _albumAvg);
            }
            final genres = _distinct(all.map((t) => t.browseGenre));
            final inGenre = _genre == null ? all : all.where((t) => t.browseGenre == _genre).toList();
            final artists = _distinct(inGenre.map((t) => t.browseArtist));
            final inArtist = _artist == null ? inGenre : inGenre.where((t) => t.browseArtist == _artist).toList();
            final albumNames = _distinct(inArtist.map((t) => t.browseAlbum));
            final inAlbum = _album == null ? inArtist : inArtist.where((t) => t.browseAlbum == _album).toList();
            if (!_albumView) _view = sortTracks(inAlbum, _sortKey, _ascending, albumAverage: _albumAvg);
            // An artist's, album's or genre's page, when one is open (dropping any whose songs are gone).
            Widget? page;
            while (_pages.isNotEmpty && (page = _pageView(_pages.last, prior, singles)) == null) {
              _pages.removeLast();
              _pageAlbum = null;
              _applyPageSort();
            }
            if (_pages.isEmpty && _sortBeforePages != null) _clearPages();

            return Column(children: [
              PlayerBar(
                player: player,
                search: _search,
                searchFocus: _searchFocus,
                onSearch: (q) => setState(() {
                  _query = q;
                  // Searching goes back to the library to show what matches.
                  if (q.isNotEmpty) _clearPages();
                }),
                onVisualizer: () => openVisualizer(context, player, widget.analyzer),
                onOpenAlbum: () => _openNowPlaying(SortKey.album),
                onOpenArtist: () => _openNowPlaying(SortKey.artist),
                note: _nowPlayingNote(),
                onRateCurrent: (v) {
                  final c = player.current;
                  if (c != null) _rate([c], v);
                },
              ),
              // The glass panels have gaps between them instead of lines.
              Divider(height: Skin.aero ? 0 : 1, color: Skin.aero ? Colors.transparent : null),
              Expanded(
                child: Row(children: [
                  SizedBox(
                    width: _sidebarWidth,
                    child: Sidebar(
                      library: lib,
                      onChooseFolder: _chooseFolder,
                      section: _section,
                      onSection: (s) => setState(() {
                        _section = s;
                        // Timeline, Soulseek, Downloads and Duplicates sit on top of the library, so coming back to Music
                        // finds it exactly as it was left.
                        if (s != Section.music || _libSection == Section.music) return;
                        _libSection = Section.music;
                        _playlistId = null;
                        _selected.clear();
                        _genre = _artist = _album = null;
                        _gridAlbums = {};
                        _clearPages();
                        _sortKey ??= SortKey.artist;
                      }),
                      playlists: PlaylistSidebar(
                        library: lib,
                        selectedId: _section == Section.playlist ? _playlistId : null,
                        onSelect: _openPlaylist,
                      ),
                      onSettings: _openSettings,
                      downloadsActive: widget.downloads.activeCount,
                      soulseekConnected: widget.client.isConnected,
                    ),
                  ),
                  // Drag this line to make the sidebar wider or narrower; double-click it to put it back.
                  MouseRegion(
                    cursor: SystemMouseCursors.resizeColumn,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      // The sidebar starts at the window's left edge, so its width is just where the pointer is: the line
                      // stays under the pointer even after it hits a limit and comes back.
                      onHorizontalDragUpdate: (d) => setState(
                        () => _sidebarWidth = d.globalPosition.dx.clamp(kMinSidebarWidth, kMaxSidebarWidth),
                      ),
                      onHorizontalDragEnd: (_) => _saveViewSettings(),
                      onDoubleTap: () {
                        setState(() => _sidebarWidth = kDefaultSidebarWidth);
                        _saveViewSettings();
                      },
                      child: Container(
                        width: 5,
                        alignment: Alignment.center,
                        child: VerticalDivider(width: 1, thickness: 1, color: Skin.aero ? Colors.transparent : null),
                      ),
                    ),
                  ),
                  Expanded(
                    child: SkinPanel(
                    lemon: const Color(0xFF1C1C1E),
                    margin: const EdgeInsets.fromLTRB(2, 8, 8, 8),
                    child: Stack(fit: StackFit.expand, children: [
                      // The library stays built (just hidden) while another page is open, so its scroll position,
                      // view, selection and search are all still there on the way back.
                      Offstage(
                        offstage: !inLibrary,
                        child: TickerMode(
                          enabled: inLibrary,
                          child: _libSection == Section.playlist && _playlist != null && page == null && !_playlistAsList
                        ? _playlistPage(_playlist!, all)
                        : _libSection == Section.playlist && _playlist != null && all.isEmpty && _query.isEmpty
                        ? _emptyPlaylist(_playlist!)
                        : lib.tracks.isEmpty
                        ? _emptyState()
                        : page != null
                        ? page
                        : _albumView
                        ? _albumLayout(all, albums)
                        : _tracksView
                        ? Column(children: [
                            _songsToolbar(),
                            const Divider(height: 1),
                            Expanded(child: _libraryTable(TrackColumns.tracks)),
                            _statusBar(),
                          ])
                        : Column(children: [
                            _songsToolbar(),
                            const Divider(height: 1),
                            SizedBox(
                              height: 170,
                              child: Row(children: [
                                Expanded(
                                  child: BrowserColumn(
                                    title: 'Genre',
                                    plural: 'Genres',
                                    items: genres,
                                    selected: _genre,
                                    onSelect: (v) => setState(() {
                                      _genre = v;
                                      _artist = null;
                                      _album = null;
                                      _focus.requestFocus();
                                    }),
                                    onContextMenu: _genreMenu,
                                  ),
                                ),
                                const VerticalDivider(width: 1),
                                Expanded(
                                  child: BrowserColumn(
                                    title: 'Artist',
                                    plural: 'Artists',
                                    items: artists,
                                    selected: _artist,
                                    onSelect: (v) => setState(() {
                                      _artist = v;
                                      _album = null;
                                      _focus.requestFocus();
                                    }),
                                  ),
                                ),
                                const VerticalDivider(width: 1),
                                Expanded(
                                  child: BrowserColumn(
                                    title: 'Album',
                                    plural: 'Albums',
                                    items: albumNames,
                                    selected: _album,
                                    onSelect: (v) => setState(() {
                                      _album = v;
                                      _focus.requestFocus();
                                    }),
                                  ),
                                ),
                              ]),
                            ),
                            const Divider(height: 1),
                            Expanded(child: _libraryTable(TrackColumns.standard)),
                            _statusBar(),
                          ]),
                        ),
                      ),
                      if (_section == Section.soulseek)
                        SoulseekView(client: widget.client, library: widget.library, downloads: widget.downloads, onOpenSettings: _openSettings)
                      else if (_section == Section.downloads)
                        DownloadsView(downloads: widget.downloads, client: widget.client, onReveal: _revealInLibrary)
                      else if (_section == Section.duplicates)
                        DuplicatesView(library: lib, onTrash: _trash, onTrashExtras: _trashDuplicates)
                      else if (_section == Section.timeline)
                        RatingTimelineView(library: lib, onPlay: (t) => player.playList(t)),
                    ]),
                    ),
                  ),
                ]),
              ),
            ]);
          },
        ),
    );
  }

  /// The playing song's note, from the open playlist if it has one there, else from any playlist.
  String? _nowPlayingNote() {
    final c = player.current;
    if (c == null) return null;
    final n = lib.noteFor(c, within: _playlist);
    return n == null ? null : '“${n.note}” · ${n.playlist.name}';
  }

  void _openPlaylist(Playlist p) => setState(() {
        final same = _libSection == Section.playlist && _playlistId == p.id;
        _section = _libSection = Section.playlist;
        if (same) return;
        _playlistId = p.id;
        _selected.clear();
        _genre = _artist = _album = null;
        _gridAlbums = {};
        _clearPages();
        _sortKey = p.isSmart ? SortKey.artist : null;
      });

  /// The playlist's own page. [shown] is every song on it after any search, which is also what the keys act on.
  Widget _playlistPage(Playlist p, List<Track> shown) {
    _view = shown;
    return PlaylistPage(
      key: ValueKey('playlist-${p.id}'),
      library: lib,
      playlist: p,
      shown: shown,
      current: player.current,
      playing: player.playing,
      selected: _selected,
      onRowDown: _onRowDown,
      onRowUp: _onRowUp,
      dragTracks: _dragTracks,
      onDragStarted: () => _narrowTo = null,
      onRate: _rateFromList,
      onPlay: (list) => player.playList(list),
      onShuffle: (list) => player.playShuffled(list),
      onOpen: _openPlaylist,
      onOpenArtist: (t) => _openPageFor(t, SortKey.artist),
      onOpenAlbum: (t) => _openPageFor(t, SortKey.album),
      onMenu: (pl, pos) async {
        final choice = await showPlaylistMenu(context, pl, pos, all: lib.playlists);
        if (choice != null && mounted) {
          await runPlaylistAction(context, lib, pl, choice, onSelect: _openPlaylist, position: pos);
        }
      },
      onListView: () => setState(() {
        _playlistAsList = true;
        _sortKey = null;
      }),
    );
  }

  Widget _emptyPlaylist(Playlist p) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(p.isSmart ? Icons.auto_awesome : Icons.queue_music, size: 48, color: Skin.white24),
          const SizedBox(height: 10),
          Text(p.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(
            p.isSmart
                ? 'No songs match these rules yet. Right-click the playlist to edit them.'
                : 'Empty. Right-click songs in Music and choose Add to Playlist.',
            style: TextStyle(color: Skin.white54),
          ),
        ]),
      );

  Widget _statusBar() {
    final ms = _view.fold<int>(0, (a, t) => a + t.durationMs);
    final hours = ms / 3600000;
    final time = hours >= 1 ? '${hours.toStringAsFixed(1)} hours' : '${(ms / 60000).round()} minutes';
    return Container(
      height: 22,
      color: Skin.strip(const Color(0xFF232325)),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
          child: Text('${_view.length} songs, $time',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: Skin.white54)),
        ),
        if (albumRank(_view, _albumAvg) case final r?) ...[
          Text('  ·  ', style: TextStyle(fontSize: 11, color: Skin.white24)),
          Flexible(
            child: Tooltip(
              message: 'By score, among every album in your library that has one',
              child: Text('Ranked ${r.rank} of ${r.total} album${r.total == 1 ? '' : 's'}',
                  key: const ValueKey('album-rank'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: Skin.white70)),
            ),
          ),
        ],
        if (musicBrainzMatch(_view) case final mb?) ...[
          Text('  ·  ', style: TextStyle(fontSize: 11, color: Skin.white24)),
          Icon(mb.all ? Icons.verified : Icons.help_outline,
              size: 12, color: mb.all ? Skin.accent : (mb.matched > 0 ? Skin.orange : Skin.white38)),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              mb.all
                  ? 'Matched with MusicBrainz'
                  : mb.matched == 0
                      ? 'Not matched with MusicBrainz yet'
                      : '${mb.matched} of ${mb.total} songs matched with MusicBrainz',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: mb.all ? Skin.accent : Skin.white54),
            ),
          ),
        ],
      ]),
    );
  }

  /// Above the song list: the view switch (the album grid has it in its own toolbar), and in the Tracks view
  /// a Size slider for the covers.
  Widget _songsToolbar() => Container(
        height: 36,
        color: Skin.strip(const Color(0xFF262628)),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.centerLeft,
        child: Row(children: [
          if (_playlist != null) ...[
            TextButton.icon(
              key: const ValueKey('playlist-page-view'),
              onPressed: () => setState(() => _playlistAsList = false),
              icon: const Icon(Icons.auto_stories, size: 15),
              label: const Text('Playlist page', style: TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 8),
          ],
          _viewSwitch(),
          if (_tracksView) ...[
            const Spacer(),
            Text('Size:', style: TextStyle(fontSize: 12, color: Skin.white70)),
            SizedBox(
              width: 110,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                ),
                child: Slider(
                  key: const ValueKey('tracks-size'),
                  value: _trackRowHeight,
                  min: kMinTrackRowHeight,
                  max: kMaxTrackRowHeight,
                  onChanged: (v) {
                    setState(() => _trackRowHeight = v);
                    _saveViewSettings();
                  },
                ),
              ),
            ),
          ],
        ]),
      );

  Widget _emptyState() {
    if (lib.scanning) {
      return Center(child: Text('Reading your music…', style: TextStyle(color: Skin.white54)));
    }
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('🍋', style: TextStyle(fontSize: 56)),
        const SizedBox(height: 12),
        Text(lib.musicFolder == null ? 'Welcome to Lemon' : 'No MP3s found in that folder',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text('Choose the folder where your music lives, or drag it onto this window.',
            style: TextStyle(color: Skin.white54)),
        const SizedBox(height: 16),
        FilledButton(onPressed: _chooseFolder, child: const Text('Choose Music Folder…')),
        const SizedBox(height: 24),
        Text('Ratings: select a song and press 1–9 (0 = 10). Press . straight after for a half point, - to clear.',
            style: TextStyle(fontSize: 12, color: Skin.white38)),
        Text('Lemon saves ratings inside the MP3 (${kRatingField} field), so they travel with the file.',
            style: TextStyle(fontSize: 12, color: Skin.white38)),
      ]),
    );
  }
}

/// Shown while files are dragged over the window.
class _DropOverlay extends StatelessWidget {
  const _DropOverlay();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black.withValues(alpha: 0.55),
      padding: const EdgeInsets.all(16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: Skin.accent, width: 3),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('🍋', style: TextStyle(fontSize: 48)),
            SizedBox(height: 10),
            Text('Drop music to add it to your library',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            SizedBox(height: 4),
            Text('Songs from elsewhere are copied into your music folder.',
                style: TextStyle(color: Skin.white70)),
          ]),
        ),
      ),
    );
  }
}
