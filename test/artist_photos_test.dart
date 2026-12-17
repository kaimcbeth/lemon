import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/artist_photos.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/album_grid.dart';

void main() {
  test('artist names match without "the", accents, case or punctuation', () {
    expect(normalizeArtist('The Beatles'), normalizeArtist('beatles'));
    expect(normalizeArtist('Sigur Rós'), normalizeArtist('sigur ros'));
    expect(normalizeArtist('AC/DC'), 'acdc');
    expect(normalizeArtist('Simon & Garfunkel'), normalizeArtist('Simon and Garfunkel'));
    expect(normalizeArtist('Beatles'), isNot(normalizeArtist('Beatles Tribute Band')));
  });

  test('collaborations also try the main artist', () {
    expect(artistQueries('Daft Punk feat. Pharrell Williams'), ['Daft Punk feat. Pharrell Williams', 'Daft Punk']);
    expect(artistQueries('Bob Dylan & The Band'), ['Bob Dylan & The Band', 'Bob Dylan']);
    expect(artistQueries('Radiohead'), ['Radiohead']);
  });

  test('unknown and various artists get no photo', () {
    expect(isPhotoless('Unknown Artist'), isTrue);
    expect(isPhotoless('Various Artists'), isTrue);
    expect(isPhotoless('Björk'), isFalse);
  });

  // Shaped like a real answer from https://api.deezer.com/search/artist?q=the%20beatles
  final results = [
    {
      'name': 'The Beatles Revival',
      'picture_xl': 'https://cdn-images.dzcdn.net/images/artist/aaa111/1000x1000-000000-80-0-0.jpg'
    },
    {
      'name': 'The Beatles',
      'picture_xl':
          'https://cdn-images.dzcdn.net/images/artist/16925ed8f96eb621ecd56c2c8ba3da6e/1000x1000-000000-80-0-0.jpg'
    },
    {'name': 'Nobody', 'picture_xl': 'https://cdn-images.dzcdn.net/images/artist//1000x1000-000000-80-0-0.jpg'},
  ];

  test('only an exact name match is used', () {
    expect(pickDeezerArtist('beatles', results)?['name'], 'The Beatles');
    expect(pickDeezerArtist('The Beatle', results), isNull);
  });

  test('photo address is the 640 pixel version; the blank silhouette counts as none', () {
    expect(deezerPictureUrl(results[1]),
        'https://cdn-images.dzcdn.net/images/artist/16925ed8f96eb621ecd56c2c8ba3da6e/640x640-000000-80-0-0.jpg');
    expect(deezerPictureUrl(results[2]), isNull);
    expect(deezerPictureUrl({'name': 'x'}), isNull);
  });

  Track t(int id, String artist, String album) =>
      Track(id: id, path: '/nowhere/$id.mp3', title: 'T$id', artist: artist, album: album);
  final tracks = [
    t(1, 'Velvet Harbor', 'Lanterns'),
    t(2, 'Velvet Harbor', 'Glasshouse'),
    t(3, 'Paper Moons', 'Harbor Lights'),
    t(4, 'June Static', 'Velvet'),
  ];

  test('finding artists searches names only; finding albums searches album and artist', () {
    final artists = groupAlbums(tracks, AlbumSort.artist, true, group: GridGroup.artists);
    expect(filterAlbums(artists, 'harbor').map((a) => a.title), ['Velvet Harbor']);
    expect(filterAlbums(artists, 'v har').map((a) => a.title), ['Velvet Harbor']);
    expect(filterAlbums(artists, '').length, 3);
    final albums = groupAlbums(tracks, AlbumSort.artist, true);
    expect(filterAlbums(albums, 'harbor').map((a) => a.title), ['Harbor Lights', 'Glasshouse', 'Lanterns']);
    expect(artistSummary(artists.last), '2 albums · 2 songs');
  });

  testWidgets('artist view: typing in Find artist narrows the grid, Enter picks the first', (tester) async {
    ArtistPhotos.instance.enabled = false;
    Set<String>? picked;
    final artists = groupAlbums(tracks, AlbumSort.artist, true, group: GridGroup.artists);
    await tester.binding.setSurfaceSize(const Size(1200, 600));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: AlbumGrid(
          albums: artists,
          selected: const {},
          onSelect: (a) => picked = a,
          onPlay: (_) {},
          onContextMenu: (_, __) {},
          sort: AlbumSort.artist,
          ascending: true,
          onSort: (_, __) {},
          group: GridGroup.artists,
          coverSize: 120,
          onCoverSize: (_) {},
        ),
      ),
    ));
    expect(find.text('3 artists'), findsOneWidget);
    expect(find.text('Paper Moons'), findsOneWidget);
    expect(find.text('2 albums · 2 songs'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('grid-find')), 'velvet');
    await tester.pump();
    expect(find.text('1 of 3 artists'), findsOneWidget);
    expect(find.text('Paper Moons'), findsNothing);
    expect(find.text('Velvet Harbor'), findsOneWidget);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(picked, {artistKey(tracks.firstWhere((t) => t.browseArtist == 'Velvet Harbor'))});

    // A narrow window still fits the toolbar (the labels step aside).
    await tester.binding.setSurfaceSize(const Size(640, 600));
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.enterText(find.byKey(const ValueKey('grid-find')), 'zzz');
    await tester.pump();
    expect(find.text('No artists match “zzz”'), findsOneWidget);
  });
}
