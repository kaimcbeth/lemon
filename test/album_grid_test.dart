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
      ...album('B', 'Three', [8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8]), // avg 8 over 12, total 96
      ...album('C', 'Four', [null]), // not rated
      ...album('D', 'Five', [10, 10, null, null]), // avg 10 over 2, total 20
      ...album('E', 'Single', [10]), // total 10
    ];
    // Library average: (38 + 24 + 96 + 20 + 10) / 23 = 8.17
    final prior = RatingPrior.of(rated);
    List<Album> grouped(AlbumSort sort, bool asc, [GridGroup g = GridGroup.albums]) =>
        groupAlbums(rated, sort, asc, group: g, prior: prior);
    Map<String, Album> byTitle() => {for (final a in grouped(AlbumSort.averageRating, false)) a.title: a};

    test('albums by score and total rating; unrated ones last', () {
      // Scores: One 8.84, Five 8.70, Single 8.48, Three 8.06, Two 7.20.
      expect(grouped(AlbumSort.averageRating, false).map((a) => a.title),
          ['One', 'Five', 'Single', 'Three', 'Two', 'Four']);
      expect(grouped(AlbumSort.averageRating, true).map((a) => a.title),
          ['Two', 'Three', 'Single', 'Five', 'One', 'Four']);
      expect(grouped(AlbumSort.totalRating, false).map((a) => a.title),
          ['Three', 'One', 'Two', 'Five', 'Single', 'Four']);
    });

    test('a short album needs more than a long one to rank high', () {
      final a = byTitle();
      expect(a['Five']!.score, lessThan(a['One']!.score)); // two 10s vs four songs averaging 9.5
      expect(a['Single']!.score, lessThan(9)); // one 10 alone doesn't make a 10
    });

    test('summaries and badges show the score whatever the sort', () {
      final a = byTitle();
      expect(ratingSummary(a['One']!, AlbumSort.averageRating), 'Score 8.8');
      expect(ratingSummary(a['Five']!, AlbumSort.totalRating), 'Total 20');
      expect(ratingSummary(a['Four']!, AlbumSort.averageRating), 'Not rated');
      for (final sort in [AlbumSort.artist, AlbumSort.title, AlbumSort.year, AlbumSort.added, AlbumSort.plays]) {
        expect(ratingBadge(a['One']!, sort), '8.8');
        expect(ratingBadge(a['Single']!, sort), '8.5');
      }
      expect(ratingBadge(a['One']!, AlbumSort.totalRating), '38');
      expect(ratingBadge(a['Four']!, AlbumSort.artist), isNull);
      expect(ratingBadge(a['Four']!, AlbumSort.totalRating), isNull);
    });

    test('artists need 10 rated songs for a score', () {
      final artists = {for (final a in grouped(AlbumSort.artist, true, GridGroup.artists)) a.title: a};
      expect(artists['A']!.ratedCount, 8);
      expect(artists['A']!.hasScore, isFalse);
      expect(ratingBadge(artists['A']!, AlbumSort.artist), isNull);
      expect(ratingSummary(artists['A']!, AlbumSort.averageRating), '8 of 10 rated');
      expect(artists['B']!.hasScore, isTrue);
      expect(ratingBadge(artists['B']!, AlbumSort.plays), '8.1'); // (96 + 5 * 8.17) / 17
      // By score, only B is ranked; the rest follow by name.
      expect(grouped(AlbumSort.averageRating, false, GridGroup.artists).map((a) => a.title),
          ['B', 'A', 'C', 'D', 'E']);
      final byTotal = grouped(AlbumSort.totalRating, false, GridGroup.artists);
      expect(byTotal.map((a) => a.title), ['B', 'A', 'D', 'E', 'C']);
      expect(ratingSummary(byTotal[1], AlbumSort.totalRating), 'Total 62');
      expect(byTotal[1].albumCount, 2);
    });
  });
}
