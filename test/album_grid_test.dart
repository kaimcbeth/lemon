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
    final rated = [
      r(1, 'A', 'One', 10), r(2, 'A', 'One', 9), // avg 9.5, total 19
      r(3, 'A', 'Two', 6), r(4, 'A', 'Two', 6), r(5, 'A', 'Two', 6), r(6, 'A', 'Two', null), // avg 6, total 18
      r(7, 'B', 'Three', 8), r(8, 'B', 'Three', 8), r(9, 'B', 'Three', 8), // avg 8, total 24
      r(10, 'C', 'Four', null), // not rated
    ];

    test('albums by average and total rating, unrated last', () {
      expect(groupAlbums(rated, AlbumSort.averageRating, false).map((a) => a.title), ['One', 'Three', 'Two', 'Four']);
      expect(groupAlbums(rated, AlbumSort.totalRating, false).map((a) => a.title), ['Three', 'One', 'Two', 'Four']);
      expect(groupAlbums(rated, AlbumSort.averageRating, true).map((a) => a.title), ['Two', 'Three', 'One', 'Four']);
    });

    test('artists by average and total rating', () {
      final byAvg = groupAlbums(rated, AlbumSort.averageRating, false, group: GridGroup.artists);
      expect(byAvg.map((a) => a.title), ['B', 'A', 'C']); // A: 37/5 = 7.4
      expect(byAvg[1].albumCount, 2);
      expect(byAvg[1].tracks.map((t) => t.id), [1, 2, 3, 4, 5, 6]);
      final byTotal = groupAlbums(rated, AlbumSort.totalRating, false, group: GridGroup.artists);
      expect(byTotal.map((a) => a.title), ['A', 'B', 'C']);
      expect(ratingSummary(byTotal.first, AlbumSort.totalRating), 'Total 37 · 5 of 6 rated');
      expect(ratingSummary(byAvg.first, AlbumSort.averageRating), 'Avg 8.0 · 3 rated');
      expect(ratingSummary(byAvg.last, AlbumSort.averageRating), 'Not rated');
    });
  });
}
