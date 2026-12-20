import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/player.dart';
import 'package:lemon/playlists.dart';
import 'package:lemon/ui/playlists_ui.dart';
import 'package:lemon/ui/track_drag.dart';
import 'package:lemon/ui/widgets.dart';

/// A library with no database: adding to a playlist just updates the list in memory.
class _Lib extends LibraryStore {
  @override
  String? getSetting(String key) => null;

  @override
  int addToPlaylist(Playlist pl, List<Track> add) {
    if (pl.isSmart) return 0;
    var n = 0;
    for (final t in add) {
      if (pl.trackIds.contains(t.id)) continue;
      pl.trackIds.add(t.id);
      n++;
    }
    notifyListeners();
    return n;
  }
}

void main() {
  final tracks = [
    for (var i = 1; i <= 4; i++)
      Track(id: i, path: '/$i.mp3', title: 'Song $i', artist: 'Artist', album: 'Album', trackNo: i),
  ];

  Future<_Lib> pump(WidgetTester tester, Set<int> selected, {void Function(Track, double?)? onRate}) async {
    await tester.binding.setSurfaceSize(const Size(1000, 500));
    final lib = _Lib();
    lib.playlists
      ..add(Playlist(1, 'Road Trip'))
      ..add(Playlist(2, 'Top Rated', smart: SmartRules()));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: Row(children: [
          SizedBox(
            width: 200,
            child: ListenableBuilder(
              listenable: lib,
              builder: (context, _) => PlaylistSidebar(library: lib, selectedId: null, onSelect: (_) {}),
            ),
          ),
          Expanded(
            child: TrackTable(
              tracks: tracks,
              current: null,
              playing: false,
              selected: selected,
              sortKey: null,
              ascending: true,
              onSort: (_) {},
              onRowDown: (_, __) {},
              scroll: ScrollController(),
              onRate: onRate ?? (_, __) {},
              dragTracks: (i) =>
                  selected.contains(tracks[i].id) ? tracks.where((t) => selected.contains(t.id)).toList() : [tracks[i]],
            ),
          ),
        ]),
      ),
    ));
    return lib;
  }

  Future<void> dragTo(WidgetTester tester, String from, String to) async {
    final g = await tester.startGesture(tester.getCenter(find.text(from)), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(-20, 0));
    await tester.pump();
    await g.moveTo(tester.getCenter(find.text(to)));
    await tester.pump();
    await g.up();
    await tester.pump();
  }

  testWidgets('dragging a song onto a playlist adds it', (tester) async {
    final lib = await pump(tester, {});
    await dragTo(tester, 'Song 3', 'Road Trip');
    expect(lib.playlists.first.trackIds, [3]);
    expect(find.text('Added 1 song to “Road Trip”.'), findsOneWidget);
  });

  testWidgets('dragging one of several selected songs adds them all, skipping ones already there', (tester) async {
    final lib = await pump(tester, {1, 2, 4});
    lib.playlists.first.trackIds.add(2);
    await dragTo(tester, 'Song 4', 'Road Trip');
    expect(lib.playlists.first.trackIds, [2, 1, 4]);
    expect(find.text('Added 2 songs to “Road Trip” (1 already there).'), findsOneWidget);
  });

  testWidgets('smart playlists do not take drops', (tester) async {
    final lib = await pump(tester, {});
    await dragTo(tester, 'Song 1', 'Top Rated');
    expect(lib.playlists[1].trackIds, isEmpty);
  });

  testWidgets('dragging a rating up and down still rates the song instead of dragging it', (tester) async {
    final rated = <double?>[];
    final lib = await pump(tester, {}, onRate: (_, v) => rated.add(v));
    final cell = tester.getCenter(find.byType(DragRating).first);
    final g = await tester.startGesture(cell, kind: PointerDeviceKind.mouse);
    for (var y = 2.0; y <= 30; y += 2) {
      await g.moveTo(cell - Offset(0, y));
      await tester.pump();
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(rated, hasLength(1));
    expect(rated.single, isNotNull);
    expect(lib.playlists.first.trackIds, isEmpty);
    expect(find.byType(SlopDraggable<TrackDrag>), findsWidgets);
  });

  testWidgets('a click that wobbles a few pixels does not show the drag label', (tester) async {
    await pump(tester, {});
    final g = await tester.startGesture(tester.getCenter(find.text('Song 2')), kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(find.byIcon(Icons.music_note), findsNothing);
    await g.moveBy(const Offset(3, 2));
    await tester.pump();
    expect(find.byIcon(Icons.music_note), findsNothing);
    await g.up();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.music_note), findsNothing);
  });

  testWidgets('the drag label shows once the pointer really moves', (tester) async {
    await pump(tester, {});
    final g = await tester.startGesture(tester.getCenter(find.text('Song 2')), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(-12, 0));
    await tester.pump();
    expect(find.byIcon(Icons.music_note), findsOneWidget);
    await g.up();
    await tester.pumpAndSettle();
  });

  test('drop messages', () {
    expect(playlistDropMessage('Mix', 1, 0), 'That song is already in “Mix”.');
    expect(playlistDropMessage('Mix', 3, 0), 'Those songs are already in “Mix”.');
    expect(playlistDropMessage('Mix', 3, 3), 'Added 3 songs to “Mix”.');
  });

  group('the now-playing bar', () {
    Future<(_Lib, PlayerController, List<double?>)> pumpBar(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 500));
      final lib = _Lib();
      lib.playlists.add(Playlist(1, 'Road Trip'));
      final player = PlayerController(lib);
      final rated = <double?>[];
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Column(children: [
            ListenableBuilder(
              listenable: player,
              builder: (context, _) => PlayerBar(
                player: player,
                search: TextEditingController(),
                onSearch: (_) {},
                onRateCurrent: rated.add,
                onVisualizer: () {},
              ),
            ),
            Expanded(
              child: Row(children: [
                SizedBox(
                  width: 200,
                  child: ListenableBuilder(
                    listenable: lib,
                    builder: (context, _) => PlaylistSidebar(library: lib, selectedId: null, onSelect: (_) {}),
                  ),
                ),
                const Expanded(child: SizedBox()),
              ]),
            ),
          ]),
        ),
      ));
      return (lib, player, rated);
    }

    Future<void> dragFrom(WidgetTester tester, Offset from) async {
      final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(0, 20));
      await tester.pump();
      await g.moveTo(tester.getCenter(find.text('Road Trip')));
      await tester.pump();
      await g.up();
      await tester.pump();
    }

    testWidgets('dragging the title, the cover or the blank space onto a playlist adds the playing song',
        (tester) async {
      final (lib, player, _) = await pumpBar(tester);
      player.showDemo(tracks, 2);
      await tester.pump();
      final bar = find.byType(PlayerBar);

      await dragFrom(tester, tester.getCenter(find.descendant(of: bar, matching: find.text('Song 3'))));
      expect(lib.playlists.first.trackIds, [3]);
      expect(find.text('Added 1 song to “Road Trip”.'), findsOneWidget);

      lib.playlists.first.trackIds.clear();
      await dragFrom(tester, tester.getCenter(find.byKey(const ValueKey('now-playing-cover'))));
      expect(lib.playlists.first.trackIds, [3]);

      // Blank space at the bar's top edge, between the cover and the title.
      lib.playlists.first.trackIds.clear();
      final cover = tester.getRect(find.byKey(const ValueKey('now-playing-cover')));
      await dragFrom(tester, Offset(cover.right + 40, tester.getTopLeft(bar).dy + 4));
      expect(lib.playlists.first.trackIds, [3]);
      // Let the pending click timers run out.
      await tester.pumpAndSettle(const Duration(seconds: 1));
    });

    testWidgets('the rating and the search box keep their own drags', (tester) async {
      final (lib, player, rated) = await pumpBar(tester);
      player.showDemo(tracks, 0);
      await tester.pump();

      final cell = tester.getCenter(find.descendant(of: find.byType(PlayerBar), matching: find.byType(DragRating)));
      final g = await tester.startGesture(cell, kind: PointerDeviceKind.mouse);
      for (var y = 2.0; y <= 30; y += 2) {
        await g.moveTo(cell - Offset(0, y));
        await tester.pump();
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(rated, hasLength(1));
      expect(lib.playlists.first.trackIds, isEmpty);

      // (The cover shows a note icon too, as the test songs have no artwork.)
      final notes = find.byIcon(Icons.music_note).evaluate().length;
      final search = tester.getCenter(find.byType(TextField));
      final s = await tester.startGesture(search, kind: PointerDeviceKind.mouse);
      await s.moveBy(const Offset(-30, 0));
      await tester.pump();
      expect(find.byIcon(Icons.music_note), findsNWidgets(notes));
      await s.up();
      await tester.pumpAndSettle();
    });

    testWidgets('with nothing playing there is nothing to drag', (tester) async {
      final (lib, _, _) = await pumpBar(tester);
      await dragFrom(tester, tester.getCenter(find.text('Not playing')));
      expect(find.byIcon(Icons.music_note), findsNothing);
      expect(lib.playlists.first.trackIds, isEmpty);
    });
  });
}
