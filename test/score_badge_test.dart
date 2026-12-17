import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/artist_photos.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/album_grid.dart';

void main() {
  testWidgets('the score on a cover has a small star; unrated covers show none', (tester) async {
    ArtistPhotos.instance.enabled = false;
    await tester.binding.setSurfaceSize(const Size(560, 260));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var id = 0;
    List<Track> album(String title, List<double?> ratings) => [
          for (final r in ratings)
            Track(id: ++id, path: '/$id.mp3', title: 'T$id', artist: 'A', album: title, rating: r)
        ];
    final tracks = [
      ...album('Lanterns', [9, 8.5, 9, 8]),
      ...album('Undertow', [7, 6.5, 7]),
      ...album('Blank', [null])
    ];
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: AlbumGrid(
          albums: groupAlbums(tracks, AlbumSort.title, true, prior: RatingPrior.of(tracks)),
          selected: const {},
          onSelect: (_) {},
          onPlay: (_) {},
          onContextMenu: (_, __) {},
          sort: AlbumSort.title,
          ascending: true,
          onSort: (_, __) {},
          group: GridGroup.albums,
          coverSize: 150,
          onCoverSize: (_) {},
        ),
      ),
    ));
    expect(find.byKey(const ValueKey('rating-badge')), findsNWidgets(2));
    expect(find.byKey(const ValueKey('rating-star')), findsNWidgets(2));
    expect(
        find.descendant(
            of: find.widgetWithText(AlbumTile, 'Blank'), matching: find.byKey(const ValueKey('rating-star'))),
        findsNothing);
  });
}
