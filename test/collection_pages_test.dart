import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/demo.dart';
import 'package:lemon/downloads.dart';
import 'package:lemon/library.dart';
import 'package:lemon/player.dart';
import 'package:lemon/soulseek/client.dart';
import 'package:lemon/soulseek/shares.dart';
import 'package:lemon/ui/album_grid.dart';
import 'package:lemon/ui/artist_page.dart';
import 'package:lemon/ui/home.dart';
import 'package:lemon/ui/soulseek_view.dart';
import 'package:lemon/ui/widgets.dart';
import 'package:lemon/visualizer.dart';

void main() {
  testWidgets('double-clicking an artist, album or genre in the song list opens its page', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    // The library keeps its settings in a small database: put it in a scratch folder.
    final dir = Directory.systemTemp.createTempSync('lemon-pages');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final lib = LibraryStore();
    await tester.runAsync(lib.open);
    lib.loadDemo(demoTracks());
    lib.setSetting('onboarded', '1');
    final client = SoulseekClient(ShareIndex());
    await tester.pumpWidget(MaterialApp(
      home: HomeScreen(
        library: lib,
        player: PlayerController(lib),
        client: client,
        downloads: DownloadManager(client, lib),
        onSharesChanged: () async {},
        analyzer: AudioAnalyzer(),
      ),
    ));
    await tester.pump();

    // Double-click a cell of the song table (two clicks close together).
    Future<void> doubleClick(Finder f) async {
      await tester.tap(f);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Finder inTable(String text) => find.descendant(of: find.byType(TrackTable), matching: find.text(text)).first;
    String shown(String key) => tester.widget<Text>(find.byKey(ValueKey(key))).data!;

    // The album name opens the album's page, with its songs in album order.
    await doubleClick(inTable('Golden Hour Tapes'));
    expect(shown('album-page-name'), 'Golden Hour Tapes');
    expect(find.text('ALBUM'), findsOneWidget);
    final album = lib.tracks.where((t) => t.album == 'Golden Hour Tapes').toList();
    final rows = tester.widget<TrackTable>(find.byType(TrackTable)).tracks;
    expect(rows.map((t) => t.trackNo), [for (var n = 1; n <= album.length; n++) n]);

    // Its artist's name goes on to their page; Back comes back to the album.
    await tester.tap(find.byKey(const ValueKey('album-page-artist')));
    await tester.pumpAndSettle();
    expect(shown('artist-page-name'), 'Cassie Reyes');
    expect(find.text('Golden Hour Tapes'), findsWidgets); // the Back button and the album row
    await tester.tap(find.byKey(const ValueKey('artist-page-back')));
    await tester.pumpAndSettle();
    expect(shown('album-page-name'), 'Golden Hour Tapes');

    // Escape goes back to the library, sorted as it was.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(CollectionPage), findsNothing);
    expect(tester.widget<TrackTable>(find.byType(TrackTable)).sortKey, SortKey.artist);

    // The artist and genre names open their pages too.
    await doubleClick(inTable('Juniper Drive'));
    expect(shown('artist-page-name'), 'Juniper Drive');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await doubleClick(inTable('Indie'));
    expect(shown('genre-page-name'), 'Indie');
    expect(find.textContaining('3 artists · 4 albums'), findsOneWidget);
    expect(find.byKey(const ValueKey('cover-mosaic')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // The Genres view: a tile per genre; double-clicking one opens its page.
    await tester.tap(find.byKey(const ValueKey('view-genres')));
    await tester.pumpAndSettle();
    final grid = tester.widget<AlbumGrid>(find.byType(AlbumGrid));
    expect(grid.albums.map((a) => a.title), containsAll(['Indie', 'Electronic', 'Pop', 'Ambient']));
    final pop = find.byKey(ValueKey(genreKey(lib.tracks.firstWhere((t) => t.genre == 'Pop'))));
    await doubleClick(pop);
    expect(shown('genre-page-name'), 'Pop');
    await tester.tap(find.byKey(const ValueKey('genre-page-back')));
    await tester.pumpAndSettle();
    expect(find.byType(AlbumGrid), findsOneWidget);

    // In the Tracks view, double-clicking a song's cover opens its album's page too.
    await tester.tap(find.byKey(const ValueKey('view-tracks')));
    await tester.pumpAndSettle();
    final first = tester.widget<TrackTable>(find.byType(TrackTable)).tracks.first;
    await doubleClick(find.descendant(of: find.byType(TrackTable), matching: find.byType(ArtworkThumb)).first);
    expect(shown('album-page-name'), first.album);
  });

  testWidgets('double-clicking the now playing bar opens the album page, or the artist page for the name',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('lemon-nowplaying');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final lib = LibraryStore();
    await tester.runAsync(lib.open);
    lib.loadDemo(demoTracks());
    lib.setSetting('onboarded', '1');
    final client = SoulseekClient(ShareIndex());
    final player = PlayerController(lib);
    await tester.pumpWidget(MaterialApp(
      home: HomeScreen(
        library: lib,
        player: player,
        client: client,
        downloads: DownloadManager(client, lib),
        onSharesChanged: () async {},
        analyzer: AudioAnalyzer(),
      ),
    ));
    await tester.pump();
    final song = lib.tracks.firstWhere((t) => t.album == 'Golden Hour Tapes');
    player.showDemo([song], 0);
    await tester.pump();

    Future<void> doubleClickAt(Offset at) async {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(at);
      await tester.pumpAndSettle();
    }

    String shown(String key) => tester.widget<Text>(find.byKey(ValueKey(key))).data!;
    final bar = find.byType(PlayerBar);
    final subtitle = find.byKey(const ValueKey('now-playing-subtitle'));

    // The song's title opens its album's page.
    await doubleClickAt(tester.getCenter(find.descendant(of: bar, matching: find.text(song.title))));
    expect(shown('album-page-name'), 'Golden Hour Tapes');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // So does the album's name (the end of "Artist — Album").
    await doubleClickAt(tester.getTopRight(subtitle) + const Offset(-4, 6));
    expect(shown('album-page-name'), 'Golden Hour Tapes');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // The cover opens a big preview of itself instead; a click anywhere closes it.
    await doubleClickAt(tester.getCenter(find.byKey(const ValueKey('now-playing-cover'))));
    expect(find.byKey(const ValueKey('cover-preview')), findsOneWidget);
    expect(find.byKey(const ValueKey('album-page-name')), findsNothing);
    await tester.tapAt(const Offset(20, 500));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cover-preview')), findsNothing);

    // The artist's name (the start of the line) opens the artist's page instead, even from the Search section.
    await tester.tap(find.byIcon(Icons.travel_explore));
    await tester.pumpAndSettle();
    expect(find.byType(SoulseekView), findsOneWidget);
    await doubleClickAt(tester.getTopLeft(subtitle) + const Offset(4, 6));
    expect(shown('artist-page-name'), song.artist);
    expect(find.byType(SoulseekView), findsNothing);
  });

  testWidgets('double-clicking the blank space beside a name plays the song instead of opening a page',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('lemon-blank');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final lib = LibraryStore();
    await tester.runAsync(lib.open);
    lib.loadDemo(demoTracks());
    lib.setSetting('onboarded', '1');
    final client = SoulseekClient(ShareIndex());
    final player = _RecordingPlayer(lib);
    await tester.pumpWidget(MaterialApp(
      home: HomeScreen(
        library: lib,
        player: player,
        client: client,
        downloads: DownloadManager(client, lib),
        onSharesChanged: () async {},
        analyzer: AudioAnalyzer(),
      ),
    ));
    await tester.pump();

    Future<void> doubleClickAt(Offset first, [Offset? second]) async {
      await tester.tapAt(first);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(second ?? first);
      await tester.pumpAndSettle();
    }

    final name = find.descendant(of: find.byType(TrackTable), matching: find.text('Juniper Drive')).first;
    // The far end of the Artist column, past the end of the name.
    final column = tester.getRect(find.ancestor(of: find.text('Artist'), matching: find.byType(InkWell)).first);
    final blank = Offset(column.right - 10, tester.getCenter(name).dy);
    expect(tester.getRect(name).right, lessThan(blank.dx));

    // Just past the end of the artist's name is ordinary row: the song plays.
    await doubleClickAt(blank);
    expect(find.byType(CollectionPage), findsNothing);
    expect(player.played, hasLength(1));

    // A double-click that starts on the blank space and ends on the name plays too.
    await doubleClickAt(blank, tester.getCenter(name));
    expect(find.byType(CollectionPage), findsNothing);
    expect(player.played, hasLength(2));

    // Both clicks on the name still open the artist's page.
    await doubleClickAt(tester.getCenter(name));
    expect(tester.widget<Text>(find.byKey(const ValueKey('artist-page-name'))).data, 'Juniper Drive');
    expect(player.played, hasLength(2));
  });
}

/// Notes which songs were asked to play instead of loading any audio.
class _RecordingPlayer extends PlayerController {
  _RecordingPlayer(super.library);
  final played = <Track>[];

  @override
  Future<void> playList(List<Track> tracks, [int? start]) async => played.add(tracks[start ?? 0]);
}
