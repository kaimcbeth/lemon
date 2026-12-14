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
}
