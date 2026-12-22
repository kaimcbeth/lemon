import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/album_grid.dart';

void main() {
  Track t(int id, String artist, String album, int no, {int added = 0, String year = '', int disc = 1}) => Track(
      id: id,
      path: '/$id.mp3',
      title: 'T$id',
      artist: artist,
      album: album,
      trackNo: no,
      discNo: disc,
      dateAdded: added,
      year: year);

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
      ...album('A', 'One', [10, 9, 10, 9]), // avg 9.5, sum 38
      ...album('A', 'Two', [6, 6, 6, 6, null]), // avg 6, total 24
      ...album('B', 'Three', [8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8]), // avg 8 over 12, total 96
      ...album('C', 'Four', [null]), // not rated
      ...album('D', 'Five', [10, 10, null, null]), // only half rated: no score
      ...album('E', 'Single', [10]), // total 10
    ];
    // Library average: (38 + 24 + 96 + 20 + 10) / 23 = 8.17
    final prior = RatingPrior.of(rated);
    List<Album> grouped(AlbumSort sort, bool asc, [GridGroup g = GridGroup.albums]) =>
        groupAlbums(rated, sort, asc, group: g, prior: prior);
    Map<String, Album> byTitle() => {for (final a in grouped(AlbumSort.score, false)) a.title: a};

    test('albums by score; unrated ones last either way', () {
      // Scores: One 8.55, Three 8.08, Two 7.55; Five has only half its songs rated, and Single is a single.
      expect(grouped(AlbumSort.score, false).map((a) => a.title), ['One', 'Three', 'Two', 'Four', 'Five', 'Single']);
      expect(grouped(AlbumSort.score, true).map((a) => a.title), ['Two', 'Three', 'One', 'Four', 'Five', 'Single']);
    });

    test('the score is the only rating sort; old saved rating sorts become it', () {
      expect(AlbumSort.values.map((s) => s.label), isNot(contains('Total Rating')));
      expect(AlbumSort.parse('totalRating'), AlbumSort.score);
      expect(AlbumSort.parse('averageRating'), AlbumSort.score);
      expect(AlbumSort.forGroup(GridGroup.artists), contains(AlbumSort.score));
    });

    test('a single has no score, badge or progress ring', () {
      final s = byTitle()['Single']!;
      expect(s.single, isTrue);
      expect(s.hasScore, isFalse);
      expect(ratingBadge(s), isNull);
      expect(albumProgress(s), isNull);
      expect(ratingSummary(s), 'Single');
    });

    test('an album with one song matching a search is not a single', () {
      final one = rated.take(1).toList(); // one song of "One"
      expect(groupAlbums(one, AlbumSort.title, true, prior: prior).single.single, isTrue);
      final shown = groupAlbums(one, AlbumSort.title, true, prior: prior, singles: singleKeys(rated)).single;
      expect(shown.single, isFalse);
      expect(shown.hasScore, isTrue);
    });

    test('summaries and badges show the score', () {
      final a = byTitle();
      expect(ratingSummary(a['One']!), 'Score 8.6');
      expect(ratingSummary(a['Four']!), 'Not rated');
      expect(a['Five']!.hasScore, isFalse); // 2 of 4 rated isn't most of them
      expect(ratingSummary(a['Five']!), 'Too few rated');
      expect(ratingBadge(a['Five']!), isNull);
      expect(a['Two']!.hasScore, isTrue); // 4 of 5 is
      expect(ratingBadge(a['One']!), '8.6');
      expect(ratingBadge(a['Four']!), isNull);
    });

    test('artists need 10 rated songs for a score', () {
      final artists = {for (final a in grouped(AlbumSort.artist, true, GridGroup.artists)) a.title: a};
      expect(artists['A']!.ratedCount, 8);
      expect(artists['A']!.albumCount, 2);
      expect(artists['A']!.hasScore, isFalse);
      expect(ratingBadge(artists['A']!), isNull);
      expect(ratingSummary(artists['A']!), '8 of 10 rated');
      expect(artists['B']!.hasScore, isTrue);
      expect(ratingBadge(artists['B']!), '8.1'); // (96 + 10 * 8.17) / 22
      // By score, only B is ranked; the rest follow by name.
      expect(grouped(AlbumSort.score, false, GridGroup.artists).map((a) => a.title), ['B', 'A', 'C', 'D', 'E']);
    });
  });

  test('clicking covers: plain picks one, Cmd adds or removes, Shift picks a range', () {
    final albums = groupAlbums(tracks, AlbumSort.artist, true); // Apple, Moon, Zebra
    final apple = albums[0].key, moon = albums[1].key, zebra = albums[2].key;
    expect(selectionAfterClick(albums, {apple}, zebra, apple), {zebra});
    expect(selectionAfterClick(albums, {apple}, zebra, apple, toggle: true), {apple, zebra});
    expect(selectionAfterClick(albums, {apple, zebra}, apple, zebra, toggle: true), {zebra});
    expect(selectionAfterClick(albums, {zebra}, apple, zebra, range: true), {apple, moon, zebra});
    expect(selectionAfterClick(albums, {moon}, zebra, moon, range: true), {moon, zebra});
    // No anchor yet: Shift-click just picks the cover.
    expect(selectionAfterClick(albums, const {}, moon, null, range: true), {moon});
  });
}
