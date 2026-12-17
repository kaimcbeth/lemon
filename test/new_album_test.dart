import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/artist_photos.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/album_grid.dart';

void main() {
  Track t(int id, String album, {int added = 0, int plays = 0}) => Track(
      id: id, path: '/$id.mp3', title: 'T$id', artist: 'A', album: album, dateAdded: added, playCount: plays);

  final tracks = [
    t(1, 'Old', added: 100),
    t(2, 'Fresh', added: 500),
    t(3, 'Fresh', added: 500),
    t(4, 'Played', added: 500),
    t(5, 'Played', added: 500, plays: 1),
  ];

  test('an album is new when added after the cut-off and none of it has been played', () {
    final albums = {for (final a in groupAlbums(tracks, AlbumSort.title, true)) a.title: a};
    expect(albums['Fresh']!.isNewSince(200), isTrue);
    expect(albums['Old']!.isNewSince(200), isFalse); // was already there
    expect(albums['Played']!.isNewSince(200), isFalse); // one song played clears it
  });

  testWidgets('new albums get a dot in the grid; artists never do', (tester) async {
    ArtistPhotos.instance.enabled = false;
    await tester.binding.setSurfaceSize(const Size(1200, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Widget grid(GridGroup group) => MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: AlbumGrid(
              albums: groupAlbums(tracks, AlbumSort.artist, true, group: group),
              selected: const {},
              onSelect: (_) {},
              onPlay: (_) {},
              onContextMenu: (_, __) {},
              sort: AlbumSort.artist,
              ascending: true,
              onSort: (_, __) {},
              group: group,
              coverSize: 120,
              onCoverSize: (_) {},
              newSince: 200,
            ),
          ),
        );
    await tester.pumpWidget(grid(GridGroup.albums));
    expect(find.byKey(const ValueKey('new-dot')), findsOneWidget);
    expect(find.descendant(of: find.widgetWithText(AlbumTile, 'Fresh'), matching: find.byKey(const ValueKey('new-dot'))),
        findsOneWidget);
    await tester.pumpWidget(grid(GridGroup.artists));
    expect(find.byKey(const ValueKey('new-dot')), findsNothing);
  });
}
