import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/album_grid.dart';

void main() {
  Track t(int id, String artist, String album, int no, {int added = 0, String year = '', int disc = 1}) => Track(
      id: id, path: '/$id.mp3', title: 'T$id', artist: artist, album: album, trackNo: no,
      discNo: disc, dateAdded: added, year: year);

  final tracks = [
    t(1, 'Beta', 'Zebra', 2, added: 50, year: '2001'),
    t(2, 'Beta', 'Zebra', 1, added: 10, year: '2001'),
    t(3, 'Alpha', 'Moon', 1, added: 30, year: '2010'),
    t(4, 'Alpha', 'Apple', 1, disc: 2, added: 20),
    t(5, 'Alpha', 'Apple', 9, disc: 1, added: 20),
  ];

  test('groups songs into albums in disc and track order', () {
    final albums = groupAlbums(tracks, AlbumSort.artist, true);
    expect(albums.map((a) => a.title), ['Apple', 'Moon', 'Zebra']);
    expect(albums.first.tracks.map((e) => e.id), [5, 4]);
    expect(albums.last.tracks.map((e) => e.id), [2, 1]);
  });

  test('sorts albums by title, date added and descending', () {
    expect(groupAlbums(tracks, AlbumSort.title, true).map((a) => a.title), ['Apple', 'Moon', 'Zebra']);
    expect(groupAlbums(tracks, AlbumSort.added, false).map((a) => a.title), ['Zebra', 'Moon', 'Apple']);
    expect(groupAlbums(tracks, AlbumSort.year, false).map((a) => a.title), ['Moon', 'Zebra', 'Apple']);
  });

  test('same album name by different artists stays separate', () {
    final albums = groupAlbums([t(1, 'A', 'Greatest Hits', 1), t(2, 'B', 'Greatest Hits', 1)], AlbumSort.artist, true);
    expect(albums.length, 2);
  });

  group('ratings', () {
    Track r(int id, String artist, String album, double? rating) =>
        Track(id: id, path: '/$id.mp3', title: 'T$id', artist: artist, album: album, rating: rating);
    var id = 0;
    List<Track> album(String artist, String title, List<double?> ratings) =>
        [for (final x in ratings) r(++id, artist, title, x)];
    final rated = [
      ...album('A', 'One', [10, 9, 10, 9]), // avg 9.5, total 38
      ...album('A', 'Two', [6, 6, 6, 6, null]), // avg 6, total 24
      ...album('B', 'Three', [8, 8, 8, 8]), // avg 8, total 32
      ...album('C', 'Four', [null]), // not rated
      ...album('D', 'Five', [10, 10, null, null]), // only half rated: no average, total 20
      ...album('E', 'Single', [10]), // a single: no album average, total 10
    ];

    test('albums by average and total rating; unranked ones last', () {
      expect(groupAlbums(rated, AlbumSort.averageRating, false).map((a) => a.title),
          ['One', 'Three', 'Two', 'Four', 'Five', 'Single']);
      expect(groupAlbums(rated, AlbumSort.totalRating, false).map((a) => a.title),
          ['One', 'Three', 'Two', 'Five', 'Single', 'Four']);
      expect(groupAlbums(rated, AlbumSort.averageRating, true).map((a) => a.title),
          ['Two', 'Three', 'One', 'Four', 'Five', 'Single']);
    });

    test('an album average needs more than half the songs rated, and no singles', () {
      final albums = {for (final a in groupAlbums(rated, AlbumSort.averageRating, false)) a.title: a};
      expect(albums['Five']!.hasAverage, isFalse);
      expect(ratingSummary(albums['Five']!, AlbumSort.averageRating), 'Too few rated');
      expect(ratingSummary(albums['Five']!, AlbumSort.totalRating), 'Total 20');
      expect(albums['Single']!.hasAverage, isFalse);
      expect(ratingSummary(albums['Single']!, AlbumSort.averageRating), 'Single');
      expect(ratingSummary(albums['One']!, AlbumSort.averageRating), 'Avg 9.5');
      expect(ratingSummary(albums['Four']!, AlbumSort.averageRating), 'Not rated');
    });

    test('artists by average and total rating', () {
      final byAvg = groupAlbums(rated, AlbumSort.averageRating, false, group: GridGroup.artists);
      expect(byAvg.map((a) => a.title), ['E', 'B', 'A', 'C', 'D']); // A: 62/8 = 7.75
      final a = byAvg[2];
      expect(a.albumCount, 2);
      expect(a.tracks.map((t) => t.album).toSet(), {'One', 'Two'});
      expect(ratingSummary(a, AlbumSort.averageRating), 'Avg 7.8');
      final byTotal = groupAlbums(rated, AlbumSort.totalRating, false, group: GridGroup.artists);
      expect(byTotal.map((a) => a.title), ['A', 'B', 'D', 'E', 'C']);
      expect(ratingSummary(byTotal.first, AlbumSort.totalRating), 'Total 62');
    });

    test('the corner badge is just the number, and only when there is one to show', () {
      final albums = {for (final a in groupAlbums(rated, AlbumSort.averageRating, false)) a.title: a};
      expect(ratingBadge(albums['One']!, AlbumSort.artist), '9.5');
      expect(ratingBadge(albums['One']!, AlbumSort.averageRating), '9.5');
      expect(ratingBadge(albums['One']!, AlbumSort.totalRating), '38');
      expect(ratingBadge(albums['Five']!, AlbumSort.averageRating), isNull); // too few rated
      expect(ratingBadge(albums['Five']!, AlbumSort.totalRating), '20');
      expect(ratingBadge(albums['Single']!, AlbumSort.averageRating), isNull);
      expect(ratingBadge(albums['Four']!, AlbumSort.totalRating), isNull); // not rated
    });
  });
}
