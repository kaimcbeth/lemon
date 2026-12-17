// Phone layout (Android): bottom tabs, mini player and a Now Playing screen.

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../downloads.dart';
import '../library.dart';
import '../player.dart';
import '../playlists.dart';
import '../soulseek/client.dart';
import '../visualizer.dart';
import 'album_grid.dart';
import 'artist_photo.dart';
import 'musicbrainz_dialog.dart';
import 'playlists_ui.dart';
import 'radio.dart';
import 'soulseek_view.dart';
import 'tag_editor.dart';
import 'walkthrough.dart';
import 'widgets.dart';

/// Android needs "All files access" so Lemon can read your music and save
/// ratings into the files.
Future<bool> ensureStoragePermission() async {
  if (!Platform.isAndroid) return true;
  try {
    if (await Permission.manageExternalStorage.isGranted) return true;
    if ((await Permission.manageExternalStorage.request()).isGranted) return true;
    return (await Permission.storage.request()).isGranted;
  } catch (_) {
    return false;
  }
}

class MobileHome extends StatefulWidget {
  const MobileHome({
    super.key,
    required this.library,
    required this.player,
    required this.client,
    required this.downloads,
    required this.onSharesChanged,
    required this.analyzer,
    this.demo,
  });

  final LibraryStore library;
  final PlayerController player;
  final SoulseekClient client;
  final DownloadManager downloads;
  final Future<void> Function() onSharesChanged;
  final AudioAnalyzer analyzer;
  final String? demo;

  @override
  State<MobileHome> createState() => _MobileHomeState();
}

class _MobileHomeState extends State<MobileHome> {
  int _tab = 0;
  int _libraryView = 0; // songs, artists, albums
  String _query = '';

  LibraryStore get lib => widget.library;
  PlayerController get player => widget.player;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (widget.demo != null) {
        await _runDemo();
      } else if (lib.getSetting('onboarded') == null) {
        await ensureStoragePermission();
        if (mounted) await showWalkthrough(context, lib, widget.client, onSharesChanged: widget.onSharesChanged);
      }
    });
  }

  Future<void> _runDemo() async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;
    switch (widget.demo) {
      case 'albums':
        setState(() => _libraryView = 2);
      case 'nowplaying':
        _openNowPlaying();
      case 'menu':
        _songActions(lib.tracks[4]);
      case 'playlist':
        lib.createPlaylist('Road Trip', tracks: lib.tracks.where((t) => (t.rating ?? 0) >= 8).take(14).toList());
        lib.createPlaylist('Top Rated', smart: SmartRules(rules: [Rule(RuleField.rating, '>=', '9')]));
        setState(() => _tab = 1);
      case 'soulseek':
        setState(() => _tab = 2);
      case 'downloads':
        setState(() => _tab = 3);
      case 'walk1' || 'walk2':
        await showWalkthrough(context, lib, widget.client,
            onSharesChanged: widget.onSharesChanged, initialStep: int.parse(widget.demo!.substring(4)));
      case 'vis0' || 'vis1':
        await openVisualizer(context, player, widget.analyzer, demo: true, preset: int.parse(widget.demo!.substring(3)));
    }
  }

  Future<void> _chooseFolder() async {
    await ensureStoragePermission();
    final path = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Choose your music folder');
    if (path != null) await lib.setMusicFolder(path);
  }

  Future<void> _openSettings() =>
      showSettingsDialog(context, lib, widget.client, onSharesChanged: widget.onSharesChanged);

  void _openNowPlaying() {
    Navigator.of(context).push(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _NowPlaying(player: player, library: lib, analyzer: widget.analyzer, onActions: _songActions),
    ));
  }

  Future<void> _rate(List<Track> tracks, double? v) async {
    final failed = await lib.setRating(tracks, v);
    if (failed > 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't save the rating into the file.")));
    }
  }

  Future<void> _songActions(Track t, {Playlist? inPlaylist}) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: ArtworkThumb(path: t.path, size: 44),
            title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const Divider(height: 1),
          for (final (v, icon, label) in [
            ('next', Icons.playlist_play, 'Play next'),
            ('queue', Icons.queue_music, 'Add to queue'),
            ('addpl', Icons.playlist_add, 'Add to playlist'),
            ('rate', Icons.star_rounded, 'Rate…'),
            ('edit', Icons.edit, 'Edit info'),
            ('mb', Icons.auto_fix_high, 'Match with MusicBrainz'),
            if (t.album.isNotEmpty) ('mbalbum', Icons.album, 'Match whole album with MusicBrainz'),
            if (inPlaylist != null && !inPlaylist.isSmart) ('rmpl', Icons.playlist_remove, 'Remove from playlist'),
            ('trash', Icons.delete_outline, 'Delete file'),
          ])
            ListTile(leading: Icon(icon), title: Text(label), onTap: () => Navigator.pop(ctx, v)),
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'next':
        player.playNext([t]);
      case 'queue':
        player.addToQueue([t]);
      case 'addpl':
        final normal = lib.playlists.where((p) => !p.isSmart).toList();
        final pick = await showModalBottomSheet<int>(
          context: context,
          builder: (ctx) => SafeArea(
            child: ListView(shrinkWrap: true, children: [
              ListTile(leading: const Icon(Icons.add), title: const Text('New playlist…'), onTap: () => Navigator.pop(ctx, -1)),
              for (final p in normal) ListTile(title: Text(p.name), onTap: () => Navigator.pop(ctx, p.id)),
            ]),
          ),
        );
        if (pick == null || !mounted) return;
        if (pick == -1) {
          final name = await askName(context, 'New Playlist', 'Untitled Playlist');
          if (name != null) lib.createPlaylist(name, tracks: [t]);
        } else {
          lib.addToPlaylist(normal.firstWhere((p) => p.id == pick), [t]);
        }
      case 'rate':
        final v = await showRatingDialog(context, t.rating, subtitle: '${t.title} — ${t.artist}');
        if (v != null) await _rate([t], v < 0 ? null : v);
      case 'edit':
        await showTagEditor(context, lib, [t]);
      case 'mb':
        await showMusicBrainzDialog(context, lib, [t]);
      case 'mbalbum':
        await showMusicBrainzDialog(
            context, lib, lib.tracks.where((x) => x.album == t.album && x.browseArtist == t.browseArtist).toList());
      case 'rmpl':
        lib.removeFromPlaylist(inPlaylist!, [t]);
      case 'trash':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Delete “${t.title}”?'),
            content: const Text('This deletes the file from your phone. If its folder has no music left, that goes too.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
            ],
          ),
        );
        if (ok == true) await lib.trashTracks([t]);
    }
  }

  // ------------------------------------------------------------ tabs

  Widget _songList(List<Track> tracks, {Playlist? playlist}) {
    if (tracks.isEmpty) {
      return const Center(child: Text('No songs here yet.', style: TextStyle(color: Colors.white38)));
    }
    return ListView.builder(
      itemCount: tracks.length,
      itemExtent: 64,
      itemBuilder: (context, i) {
        final t = tracks[i];
        final current = player.current?.id == t.id;
        return ListTile(
          leading: ArtworkThumb(path: t.path, size: 46),
          title: Text(t.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: current ? kLemonColor : null, fontWeight: current ? FontWeight.w600 : null)),
          subtitle: Text([t.artist, t.album].where((s) => s.isNotEmpty).join(' · '),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.white54)),
          trailing: SizedBox(
            width: 48,
            height: 48,
            child: DragRating(rating: t.rating, fontSize: 17, align: Alignment.center, onCommit: (v) => _rate([t], v)),
          ),
          onTap: () => player.playList(tracks, i),
          onLongPress: () => _songActions(t, inPlaylist: playlist),
        );
      },
    );
  }

  void _pushSongs(String title, List<Track> Function() tracks, {Playlist? playlist}) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ListenableBuilder(
        listenable: Listenable.merge([lib, player]),
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: _songList(tracks(), playlist: playlist),
          bottomNavigationBar: _MiniPlayer(player: player, onOpen: _openNowPlaying),
        ),
      ),
    ));
  }

  Widget _libraryTab() {
    final all = _query.isEmpty
        ? lib.tracks
        : lib.tracks.where((t) => _query.toLowerCase().split(' ').every(t.searchText.contains)).toList();
    Widget body;
    if (lib.tracks.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('🍋', style: TextStyle(fontSize: 56)),
            const SizedBox(height: 10),
            Text(lib.scanning ? 'Reading your music…' : 'No music yet',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            if (!lib.scanning)
              FilledButton(onPressed: _chooseFolder, child: const Text('Choose Music Folder…')),
          ]),
        ),
      );
    } else if (_libraryView == 0) {
      body = _songList(sortTracks(all, SortKey.artist, true));
    } else if (_libraryView == 1) {
      final artists = groupAlbums(all, AlbumSort.artist, true, group: GridGroup.artists, prior: lib.ratingPrior);
      body = ListView.builder(
        itemCount: artists.length,
        itemBuilder: (context, i) {
          final a = artists[i];
          return ListTile(
            leading: ArtistPhoto(artist: a.title, size: 44, coverPath: a.coverPath),
            title: Text(a.title),
            subtitle: Text('${a.tracks.length} songs', style: const TextStyle(fontSize: 12, color: Colors.white54)),
            trailing: a.hasScore ? _ScoreText(a.score) : null,
            onTap: () => _pushSongs(a.title,
                () => sortTracks(lib.tracks.where((t) => t.browseArtist == a.title).toList(), SortKey.album, true)),
          );
        },
      );
    } else {
      final scores = albumScores(lib.tracks, lib.ratingPrior);
      final albums = <String, Track>{};
      for (final t in all) {
        albums.putIfAbsent('${t.browseArtist}\u0000${t.browseAlbum}', () => t);
      }
      final keys = albums.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      body = GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 200, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 0.78),
        itemCount: keys.length,
        itemBuilder: (context, i) {
          final t = albums[keys[i]]!;
          return GestureDetector(
            onTap: () => _pushSongs(
                t.browseAlbum,
                () => sortTracks(
                    lib.tracks.where((x) => x.browseAlbum == t.browseAlbum && x.browseArtist == t.browseArtist).toList(),
                    SortKey.album,
                    true)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              AspectRatio(aspectRatio: 1, child: LayoutBuilder(builder: (_, c) => ArtworkThumb(path: t.path, size: c.maxWidth))),
              const SizedBox(height: 6),
              Text(t.browseAlbum, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
              Row(children: [
                Expanded(
                  child: Text(t.browseArtist,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.white54)),
                ),
                if (scores[albumKeyOf(t)] != null) _ScoreText(scores[albumKeyOf(t)]!),
              ]),
            ]),
          );
        },
      );
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: TextField(
          onChanged: (v) => setState(() => _query = v.trim()),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Search your music',
            isDense: true,
            border: OutlineInputBorder(),
          ),
        ),
      ),
      SegmentedButton<int>(
        segments: const [
          ButtonSegment(value: 0, label: Text('Songs')),
          ButtonSegment(value: 1, label: Text('Artists')),
          ButtonSegment(value: 2, label: Text('Albums')),
        ],
        selected: {_libraryView},
        onSelectionChanged: (s) => setState(() => _libraryView = s.first),
      ),
      const SizedBox(height: 6),
      Expanded(child: body),
    ]);
  }

  Widget _playlistsTab() {
    return ListView(children: [
      ListTile(
        key: const ValueKey('mobile-unrated-radio'),
        leading: const Icon(Icons.radio, color: kLemonColor),
        title: const Text('Unrated Radio'),
        subtitle: Text('Only songs you haven\'t rated · ${unratedCount(lib)} left',
            style: const TextStyle(fontSize: 12, color: Colors.white54)),
        onTap: () async {
          await startUnratedRadio(context, player);
          if (mounted && player.radio) _openNowPlaying();
        },
      ),
      ListTile(
        leading: const Icon(Icons.add),
        title: const Text('New playlist'),
        onTap: () async {
          final name = await askName(context, 'New Playlist', 'Untitled Playlist');
          if (name != null) lib.createPlaylist(name);
        },
      ),
      ListTile(
        leading: const Icon(Icons.auto_awesome),
        title: const Text('New smart playlist'),
        onTap: () async {
          final r = await showSmartPlaylistDialog(context, name: 'Smart Playlist', rules: null);
          if (r != null) lib.createPlaylist(r.$1, smart: r.$2);
        },
      ),
      const Divider(),
      for (final p in lib.playlists)
        ListTile(
          leading: Icon(p.isSmart ? Icons.auto_awesome : Icons.queue_music, color: kLemonColor),
          title: Text(p.name),
          subtitle: Text('${lib.tracksFor(p).length} songs', style: const TextStyle(fontSize: 12, color: Colors.white54)),
          onTap: () => _pushSongs(p.name, () => lib.tracksFor(p), playlist: p),
          onLongPress: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text('Delete “${p.name}”?'),
                content: const Text('The songs stay in your library.'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                  FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                ],
              ),
            );
            if (ok == true) lib.deletePlaylist(p);
          },
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    const titles = ['Library', 'Playlists', 'Soulseek', 'Downloads'];
    return ListenableBuilder(
      listenable: Listenable.merge([lib, player, widget.client, widget.downloads]),
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: Row(children: [
            const Text('🍋 '),
            Text(titles[_tab]),
          ]),
          actions: [
            if (_tab == 0) IconButton(icon: const Icon(Icons.folder_open), tooltip: 'Music folder', onPressed: _chooseFolder),
            if (_tab == 0 && lib.musicFolder != null)
              IconButton(icon: const Icon(Icons.refresh), tooltip: 'Rescan', onPressed: lib.scanning ? null : lib.scan),
            IconButton(icon: const Icon(Icons.settings), tooltip: 'Settings', onPressed: _openSettings),
          ],
        ),
        body: switch (_tab) {
          0 => _libraryTab(),
          1 => _playlistsTab(),
          2 => SoulseekView(client: widget.client, library: widget.library, downloads: widget.downloads, onOpenSettings: _openSettings),
          _ => DownloadsView(downloads: widget.downloads, client: widget.client),
        },
        bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
          _MiniPlayer(player: player, onOpen: _openNowPlaying),
          NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: [
              const NavigationDestination(icon: Icon(Icons.library_music), label: 'Library'),
              const NavigationDestination(icon: Icon(Icons.queue_music), label: 'Playlists'),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: widget.client.isConnected,
                  backgroundColor: Colors.greenAccent,
                  smallSize: 7,
                  child: const Icon(Icons.travel_explore),
                ),
                label: 'Soulseek',
              ),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: widget.downloads.activeCount > 0,
                  label: Text('${widget.downloads.activeCount}'),
                  child: const Icon(Icons.download),
                ),
                label: 'Downloads',
              ),
            ],
          ),
        ]),
      ),
    );
  }
}

class _MiniPlayer extends StatelessWidget {
  const _MiniPlayer({required this.player, required this.onOpen});
  final PlayerController player;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final t = player.current;
        if (t == null) return const SizedBox.shrink();
        return Material(
          color: const Color(0xFF2A2A2C),
          child: InkWell(
            onTap: onOpen,
            child: SizedBox(
              height: 62,
              child: Row(children: [
                const SizedBox(width: 10),
                ArtworkThumb(path: t.path, size: 44),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(t.artist,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.white54)),
                  ]),
                ),
                IconButton(
                  iconSize: 34,
                  color: kLemonColor,
                  icon: Icon(player.playing ? Icons.pause_circle_filled : Icons.play_circle_filled),
                  onPressed: player.toggle,
                ),
                IconButton(icon: const Icon(Icons.skip_next), onPressed: player.next),
              ]),
            ),
          ),
        );
      },
    );
  }
}

class _NowPlaying extends StatelessWidget {
  const _NowPlaying({required this.player, required this.library, required this.analyzer, required this.onActions});
  final PlayerController player;
  final LibraryStore library;
  final AudioAnalyzer analyzer;
  final void Function(Track) onActions;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([player, library]),
      builder: (context, _) {
        final t = player.current;
        return Scaffold(
          appBar: AppBar(
            leading: IconButton(icon: const Icon(Icons.keyboard_arrow_down), onPressed: () => Navigator.pop(context)),
            title: const Text('Now Playing', style: TextStyle(fontSize: 16)),
            actions: [
              IconButton(
                icon: const Icon(Icons.blur_on),
                tooltip: 'Visualiser',
                onPressed: () => openVisualizer(context, player, analyzer),
              ),
              if (t != null) IconButton(icon: const Icon(Icons.more_vert), onPressed: () => onActions(t)),
            ],
          ),
          body: t == null
              ? const Center(child: Text('Nothing playing'))
              : SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Column(children: [
                      const Spacer(),
                      LayoutBuilder(
                          builder: (_, c) =>
                              ArtworkThumb(path: t.path, size: c.maxWidth.clamp(0, player.radio ? 220 : 340).toDouble())),
                      const SizedBox(height: 24),
                      Text(t.title,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text([t.artist, t.album].where((s) => s.isNotEmpty).join(' — '),
                          textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60)),
                      const SizedBox(height: 18),
                      PositionSlider(player: player),
                      const SizedBox(height: 10),
                      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        IconButton(iconSize: 36, icon: const Icon(Icons.skip_previous), onPressed: player.previous),
                        const SizedBox(width: 16),
                        IconButton(
                          iconSize: 72,
                          color: kLemonColor,
                          icon: Icon(player.playing ? Icons.pause_circle_filled : Icons.play_circle_filled),
                          onPressed: player.toggle,
                        ),
                        const SizedBox(width: 16),
                        IconButton(iconSize: 36, icon: const Icon(Icons.skip_next), onPressed: player.next),
                      ]),
                      ShuffleButton(player: player, size: 28),
                      const SizedBox(height: 16),
                      if (player.radio)
                        RadioRatingPanel(
                            player: player, library: library, compact: true, onRate: (t, v) => library.setRating([t], v))
                      else ...[
                      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        const Icon(Icons.star_rounded, color: kLemonColor, size: 34),
                        SizedBox(
                          width: 96,
                          height: 64,
                          child: DragRating(
                            rating: t.rating,
                            fontSize: 40,
                            align: Alignment.center,
                            pixelsPerStep: 12,
                            onCommit: (v) => library.setRating([t], v),
                          ),
                        ),
                      ]),
                      Text(t.rating == null ? 'Drag the number up or down to rate' : 'Drag to change',
                          style: const TextStyle(fontSize: 12, color: Colors.white38)),
                      ],
                      const Spacer(),
                    ]),
                  ),
                ),
        );
      },
    );
  }
}

/// An album's or artist's score, in lemon.
class _ScoreText extends StatelessWidget {
  const _ScoreText(this.score);
  final double score;

  @override
  Widget build(BuildContext context) => Text(score.toStringAsFixed(1),
      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: kLemonColor));
}
