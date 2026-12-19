import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/album_grid.dart';
import 'package:lemon/ui/artist_page.dart';

void main() {
  final tracks = [
    Track(
        id: 1,
        path: '/1.mp3',
        title: 'One',
        artist: 'Velvet',
        album: 'Later',
        year: '2010',
        durationMs: 200000,
        rating: 8),
    Track(id: 2, path: '/2.mp3', title: 'Two', artist: 'Velvet', album: 'Later', year: '2010', durationMs: 200000),
    Track(id: 3, path: '/3.mp3', title: 'Three', artist: 'Velvet', album: 'Earlier', year: '2001', durationMs: 3400000),
    Track(id: 4, path: '/4.mp3', title: 'Four', artist: 'Velvet', album: 'Loose', durationMs: 60000),
  ];
  final artist = groupAlbums(tracks, AlbumSort.artist, true, group: GridGroup.artists).single;

  test('albums on the page go oldest first, undated last', () {
    expect(artistPageAlbums(artist, RatingPrior.none).map((a) => a.title), ['Earlier', 'Later', 'Loose']);
  });

  test('the facts line counts albums, songs and time', () {
    expect(artistPageFacts(artist), '3 albums · 4 songs · 1 h 4 min');
  });

  test("an album's facts give its year first; a genre's count its artists", () {
    final later = groupAlbums(tracks, AlbumSort.artist, true).firstWhere((a) => a.title == 'Later');
    expect(albumPageFacts(later), '2010 · 2 songs · 6 min');
    final genre = groupAlbums([
      ...tracks,
      Track(id: 5, path: '/5.mp3', title: 'Five', artist: 'Other', album: 'Later', durationMs: 60000),
    ], AlbumSort.artist, true, group: GridGroup.genres).single;
    expect(genre.title, 'Unknown Genre');
    // "Later" by Velvet and "Later" by Other are two albums.
    expect(genrePageFacts(genre), '2 artists · 4 albums · 5 songs · 1 h 5 min');
    expect(genrePageAlbums(genre, RatingPrior.none).map((a) => '${a.artist}/${a.title}'),
        ['Other/Later', 'Velvet/Earlier', 'Velvet/Later', 'Velvet/Loose']);
  });

  testWidgets('clicking an album picks it, double-clicking opens its page, Back goes back', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final albums = artistPageAlbums(artist, RatingPrior.none);
    String? selected;
    Album? opened;
    var back = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => CollectionPage(
            kind: PageKind.artist,
            collection: artist,
            albums: albums,
            selectedAlbum: selected,
            onSelectAlbum: (a) => setState(() => selected = a?.key),
            onOpenAlbum: (a) => opened = a,
            onAlbumMenu: (_, __) {},
            onBack: () => back++,
            onPlay: () {},
            onShuffle: () {},
            onMenu: (_) {},
            songs: const SizedBox(),
          ),
        ),
      ),
    ));
    expect(find.text('Velvet'), findsWidgets);
    expect(find.text('All songs'), findsOneWidget);

    final later = find.byKey(ValueKey('artist-album-${albums[1].key}'));
    await tester.tap(later);
    await tester.pump(const Duration(milliseconds: 500));
    expect(selected, albums[1].key);
    expect(find.text('Show all songs'), findsOneWidget);

    await tester.tap(later);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(later);
    await tester.pump();
    expect(opened?.title, 'Later');

    await tester.tap(find.byKey(const ValueKey('artist-page-back')));
    expect(back, 1);
  });
}
