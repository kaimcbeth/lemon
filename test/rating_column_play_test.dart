import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/demo.dart';
import 'package:lemon/downloads.dart';
import 'package:lemon/library.dart';
import 'package:lemon/player.dart';
import 'package:lemon/soulseek/client.dart';
import 'package:lemon/soulseek/shares.dart';
import 'package:lemon/ui/home.dart';
import 'package:lemon/ui/playlist_page.dart';
import 'package:lemon/ui/widgets.dart';
import 'package:lemon/visualizer.dart';

/// Remembers what was rated instead of writing files.
class _Store extends LibraryStore {
  final rated = <(Set<int>, double?)>[];

  @override
  Future<int> setRating(List<Track> list, double? rating) async {
    rated.add(({for (final t in list) t.id}, rating));
    return 0;
  }
}

/// Remembers what was played instead of playing it.
class _Player extends PlayerController {
  _Player(super.library);
  final played = <int>[];

  @override
  Future<void> playList(List<Track> tracks, [int? start]) async => played.add(tracks[start ?? 0].id);
}

void main() {
  late _Store lib;
  late _Player player;

  Future<void> open(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('lemon-rating-play');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    lib = _Store();
    await tester.runAsync(lib.open);
    lib.loadDemo(demoTracks());
    lib.setSetting('onboarded', '1');
    player = _Player(lib);
    final client = SoulseekClient(ShareIndex());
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
  }

  TrackTable table(WidgetTester tester) => tester.widget<TrackTable>(find.byType(TrackTable));
  Finder cell(int row) => find.descendant(of: find.byType(TrackTable), matching: find.byType(DragRating)).at(row);
  Finder number(int row) => find.descendant(of: cell(row), matching: find.byType(Text));

  /// The first row on screen that has a rating, or has none.
  int rowWhere(WidgetTester tester, {required bool rated}) =>
      table(tester).tracks.indexWhere((t) => (t.rating != null) == rated);

  Future<void> doubleClickAt(WidgetTester tester, Offset at) async {
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
  }

  testWidgets("double-clicking an unrated song's dot, or beside it, plays the song", (tester) async {
    await open(tester);
    final row = rowWhere(tester, rated: false);
    final id = table(tester).tracks[row].id;
    await doubleClickAt(tester, tester.getCenter(number(row)));
    expect(player.played, [id]);
    await doubleClickAt(tester, tester.getCenter(cell(row)));
    expect(player.played, [id, id]);
    expect(lib.rated, isEmpty);
  });

  testWidgets('double-clicking beside a rating plays the song and keeps the rating', (tester) async {
    await open(tester);
    final row = rowWhere(tester, rated: true);
    await doubleClickAt(tester, tester.getCenter(cell(row)).translate(-tester.getSize(cell(row)).width / 2 + 3, 0));
    expect(player.played, [table(tester).tracks[row].id]);
    expect(lib.rated, isEmpty);
  });

  testWidgets('double-clicking a rating number clears it and plays nothing', (tester) async {
    await open(tester);
    final row = rowWhere(tester, rated: true);
    await doubleClickAt(tester, tester.getCenter(number(row)));
    expect(player.played, isEmpty);
    expect(lib.rated.single.$1, {table(tester).tracks[row].id});
    expect(lib.rated.single.$2, isNull);
  });

  testWidgets('double-clicking the Plays column plays the song, blank or not, on every stripe', (tester) async {
    await open(tester);
    final header = find.descendant(of: find.byType(TrackTable), matching: find.text('Plays'));
    for (final row in [0, 1, 2, 3]) {
      player.played.clear();
      await doubleClickAt(tester, Offset(tester.getCenter(header).dx, tester.getCenter(cell(row)).dy));
      expect(player.played, [table(tester).tracks[row].id], reason: 'row $row');
    }
  });

  testWidgets('a click and then a drag on the dot rates the song without playing it', (tester) async {
    await open(tester);
    final row = rowWhere(tester, rated: false);
    final id = table(tester).tracks[row].id;
    final at = tester.getCenter(number(row));
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 100));
    final g = await tester.startGesture(at, kind: PointerDeviceKind.mouse);
    for (var d = 1.0; d <= 20; d++) {
      await g.moveTo(at - Offset(0, d));
      await tester.pump();
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(player.played, isEmpty);
    expect(lib.rated.single.$1, {id});
    expect(lib.rated.single.$2, isNotNull);
  });

  testWidgets('Shift-double-clicking a dot still clears the selected songs instead of playing', (tester) async {
    await open(tester);
    final row = rowWhere(tester, rated: false);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await doubleClickAt(tester, tester.getCenter(number(row)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(player.played, isEmpty);
    expect(lib.rated.single.$2, isNull);
  });

  testWidgets('a playlist page plays from its rating dot too', (tester) async {
    await open(tester);
    final pl = lib.createPlaylist('Mix', tracks: lib.tracks.take(4).toList());
    final songs = lib.tracksFor(pl);
    final played = <int>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PlaylistPage(
          library: lib,
          playlist: pl,
          shown: songs,
          current: null,
          playing: false,
          selected: const {},
          onRowDown: (_, __) {},
          onPlayRow: played.add,
          onRowUp: (_) {},
          dragTracks: (i) => [songs[i]],
          onDragStarted: () {},
          onRate: (_, __) {},
          onPlay: (_) {},
          onShuffle: (_) {},
          onOpen: (_) {},
          onMenu: (_, __) {},
          onListView: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final left = tester.getTopLeft(find.byType(DragRating).first) + const Offset(3, 14);
    await doubleClickAt(tester, left);
    expect(played, [0]);
  });
}
