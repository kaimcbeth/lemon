import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/playlists.dart';
import 'package:lemon/ui/playlist_page.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late LibraryStore lib;
  late List<Track> songs;

  setUp(() {
    lib = LibraryStore()..openDatabase(sqlite3.openInMemory());
    songs = [
      for (var i = 1; i <= 6; i++)
        Track(id: i, path: '/$i.mp3', title: 'Song $i', artist: 'Artist', album: 'Album $i', trackNo: i * 3),
    ];
    lib.loadDemo(songs);
    final life = lib.createPlaylist('Soundtrack to Life');
    final uni = lib.createPlaylist('Uni year 2', parent: life, tracks: songs.sublist(0, 4));
    lib.updatePlaylistDetails(uni, name: 'Uni year 2', dates: 'Feb 2017 – Nov 2017', description: 'The share house');
    lib.createPlaylist('Sydney', parent: life, tracks: songs.sublist(4));
    lib.setNote(uni, songs[1], 'Driving back from Byron');
  });

  Playlist byName(String n) => lib.playlists.firstWhere((p) => p.name == n);

  final opened = <String>[];

  Future<void> pump(WidgetTester tester, Playlist pl) async {
    opened.clear();
    await tester.binding.setSurfaceSize(const Size(1200, 1400));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: lib,
          builder: (context, _) => PlaylistPage(
            library: lib,
            playlist: lib.playlists.firstWhere((p) => p.id == pl.id),
            shown: lib.tracksFor(pl),
            current: null,
            playing: false,
            selected: const {},
            onRowDown: (_, __) {},
            onRowUp: (_) {},
            dragTracks: (i) => [lib.tracksFor(pl)[i]],
            onDragStarted: () {},
            onRate: (_, __) {},
            onPlay: (_) {},
            onShuffle: (_) {},
            onOpen: (_) {},
            onMenu: (_, __) {},
            onListView: () {},
            onOpenArtist: (t) => opened.add('artist ${t.artist}'),
            onOpenAlbum: (t) => opened.add('album ${t.album}'),
          ),
        ),
      ),
    ));
    await tester.pump();
  }

  testWidgets('shows each sub-playlist with its dates, description and notes', (tester) async {
    await pump(tester, byName('Soundtrack to Life'));
    expect(find.text('Soundtrack to Life'), findsOneWidget);
    expect(find.text('Uni year 2'), findsOneWidget);
    expect(find.text('Feb 2017 – Nov 2017'), findsOneWidget);
    expect(find.text('The share house'), findsOneWidget);
    expect(find.text('Driving back from Byron'), findsOneWidget);
    expect(find.text('1 OF 2'), findsOneWidget);
    expect(find.textContaining('2 sub-playlists · 6 songs'), findsOneWidget);
    // Rows are numbered in playlist order, not by track number.
    final row = find.byKey(const ValueKey('song-row-4'));
    expect(find.descendant(of: row, matching: find.text('4')), findsOneWidget);
  });

  testWidgets("clicking a song's artist or album name under its title opens that page", (tester) async {
    await pump(tester, byName('Uni year 2'));
    final names = find.byKey(const ValueKey('song-names-3'));
    expect(find.descendant(of: names, matching: find.text('Artist · Album 3', findRichText: true)), findsOneWidget);
    await tester.tapAt(tester.getTopLeft(names) + const Offset(4, 6));
    await tester.pump();
    await tester.tapAt(tester.getTopRight(names) + const Offset(-4, 6));
    await tester.pump();
    // The dot between them is neither.
    await tester.tapAt(tester.getCenter(names));
    await tester.pump();
    expect(opened, ['artist Artist', 'album Album 3']);
  });

  test('the facts include the average rating of the rated songs', () {
    final life = byName('Soundtrack to Life');
    expect(playlistFacts(lib, life), isNot(contains('avg')));
    songs[0].rating = 8;
    songs[4].rating = 7;
    expect(playlistFacts(lib, life), endsWith('6 songs · avg 7.5 · 1 note'));
    expect(playlistFacts(lib, byName('Sydney')), '2 songs · avg 7.0');
  });

  testWidgets('dragging a song onto another puts it before that one', (tester) async {
    await pump(tester, byName('Soundtrack to Life'));
    final g = await tester.startGesture(tester.getCenter(find.text('Song 4')), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(0, -20));
    await tester.pump();
    await g.moveTo(tester.getCenter(find.text('Song 1')));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(byName('Uni year 2').trackIds, [4, 1, 2, 3]);

    // And across to the other sub-playlist, with its note.
    final h = await tester.startGesture(tester.getCenter(find.text('Song 2')), kind: PointerDeviceKind.mouse);
    await h.moveBy(const Offset(0, 20));
    await tester.pump();
    await h.moveTo(tester.getCenter(find.text('Song 5')));
    await tester.pump();
    await h.up();
    await tester.pump();
    expect(byName('Uni year 2').trackIds, [4, 1, 3]);
    expect(byName('Sydney').trackIds, [2, 5, 6]);
    expect(byName('Sydney').notes, {2: 'Driving back from Byron'});
  });
}
