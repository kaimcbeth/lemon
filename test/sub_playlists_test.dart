import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/playlists.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late LibraryStore lib;
  late List<Track> songs;

  setUp(() {
    lib = LibraryStore()..openDatabase(sqlite3.openInMemory());
    songs = [
      for (var i = 1; i <= 8; i++)
        Track(id: i, path: '/$i.mp3', title: 'Song $i', artist: 'Artist', album: 'Album', trackNo: i),
    ];
    lib.loadDemo(songs);
  });

  List<int> ids(List<Track> t) => [for (final x in t) x.id];
  Playlist byName(String n) => lib.playlists.firstWhere((p) => p.name == n);

  test('a playlist plays its own songs, then each sub-playlist in order', () {
    final life = lib.createPlaylist('Soundtrack to Life', tracks: [songs[0]]);
    lib.createPlaylist('Uni', parent: life, tracks: [songs[1], songs[2]]);
    lib.createPlaylist('Sydney', parent: life, tracks: [songs[3], songs[1]]);
    expect(childPlaylists(life.id, lib.playlists).map((p) => p.name), ['Uni', 'Sydney']);
    expect(ids(lib.tracksFor(byName('Soundtrack to Life'))), [1, 2, 3, 4]);
    expect(ids(lib.ownTracksFor(byName('Soundtrack to Life'))), [1]);
    // Only top-level playlists are in name order; sub-playlists keep theirs.
    lib.reorderPlaylist(byName('Sydney'), -1);
    expect(childPlaylists(life.id, lib.playlists).map((p) => p.name), ['Sydney', 'Uni']);
    expect(ids(lib.tracksFor(byName('Soundtrack to Life'))), [1, 4, 2, 3]);
  });

  test('a playlist cannot go inside itself or its own sub-playlists', () {
    final a = lib.createPlaylist('A');
    final b = lib.createPlaylist('B', parent: a);
    final c = lib.createPlaylist('C', parent: b);
    expect(lib.movePlaylist(byName('A'), byName('C')), isFalse);
    expect(lib.movePlaylist(byName('A'), byName('A')), isFalse);
    expect(lib.movePlaylist(byName('C'), null), isTrue);
    expect(byName('C').parentId, isNull);
    expect(lib.movePlaylist(byName('C'), byName('A')), isTrue);
    expect(byName('C').parentId, a.id);
    expect(playlistOutline(lib.playlists).map((e) => '${e.$1.name}${e.$2}'), ['A0', 'B1', 'C1']);
    expect(b.id, isNot(c.id));
  });

  test('deleting a playlist moves its sub-playlists up a level', () {
    final a = lib.createPlaylist('A');
    final b = lib.createPlaylist('B', parent: a);
    lib.createPlaylist('C', parent: b, tracks: [songs[0]]);
    lib.deletePlaylist(byName('B'));
    expect(byName('C').parentId, a.id);
    expect(ids(lib.tracksFor(byName('A'))), [1]);
  });

  test('details and notes are saved, and the note follows the playing song', () {
    final life = lib.createPlaylist('Life');
    final uni = lib.createPlaylist('Uni', parent: life, tracks: [songs[0], songs[1]]);
    lib.updatePlaylistDetails(uni, name: 'Uni year 2', dates: ' Feb 2017 – Nov 2017 ', description: 'Glebe');
    lib.setNote(byName('Uni year 2'), songs[1], '  Driving back from Byron  ');
    final again = LibraryStore()..openDatabase(lib.debugDatabase);
    final u = again.playlists.firstWhere((p) => p.name == 'Uni year 2');
    expect(u.dates, 'Feb 2017 – Nov 2017');
    expect(u.description, 'Glebe');
    expect(u.notes, {2: 'Driving back from Byron'});
    expect(again.noteFor(songs[1])?.note, 'Driving back from Byron');
    expect(again.noteFor(songs[1])?.playlist.name, 'Uni year 2');
    expect(again.noteFor(songs[0]), isNull);
    lib.setNote(byName('Uni year 2'), songs[1], '');
    expect(lib.noteFor(songs[1]), isNull);
  });

  test('dragging songs reorders them, and moves them (with their notes) between sub-playlists', () {
    final life = lib.createPlaylist('Life');
    final uni = lib.createPlaylist('Uni', parent: life, tracks: [songs[0], songs[1], songs[2], songs[3]]);
    final syd = lib.createPlaylist('Sydney', parent: life, tracks: [songs[4]]);
    // Song 4 to the top.
    lib.placeInPlaylist(uni, [songs[3]], 0, within: life);
    expect(byName('Uni').trackIds, [4, 1, 2, 3]);
    // Song 4 back down, before song 3 (index 3 counts song 4 itself, which leaves).
    lib.placeInPlaylist(uni, [songs[3]], 3, within: life);
    expect(byName('Uni').trackIds, [1, 2, 4, 3]);
    lib.setNote(uni, songs[1], 'O-week');
    // Songs 2 and 3 over to Sydney, at the start.
    lib.placeInPlaylist(syd, [songs[1], songs[2]], 0, within: life);
    expect(byName('Uni').trackIds, [1, 4]);
    expect(byName('Sydney').trackIds, [2, 3, 5]);
    expect(byName('Sydney').notes, {2: 'O-week'});
    // And it stays that way in the database.
    final again = LibraryStore()..openDatabase(lib.debugDatabase);
    expect(again.playlists.firstWhere((p) => p.name == 'Uni').trackIds, [1, 4]);
    expect(again.playlists.firstWhere((p) => p.name == 'Sydney').trackIds, [2, 3, 5]);
    expect(again.playlists.firstWhere((p) => p.name == 'Sydney').notes, {2: 'O-week'});
  });

  test('removing a song from a playlist takes it out of its sub-playlists too', () {
    final life = lib.createPlaylist('Life', tracks: [songs[0]]);
    lib.createPlaylist('Uni', parent: life, tracks: [songs[1], songs[2]]);
    lib.removeFromPlaylist(byName('Life'), [songs[0], songs[2]]);
    expect(ids(lib.tracksFor(byName('Life'))), [2]);
  });
}
