import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/artist_photos.dart';
import 'package:lemon/downloads.dart';
import 'package:lemon/id3.dart';
import 'package:lemon/library.dart';
import 'package:lemon/player.dart';
import 'package:lemon/playlists.dart';
import 'package:lemon/soulseek/client.dart';
import 'package:lemon/soulseek/shares.dart';
import 'package:lemon/tags.dart';
import 'package:lemon/trash.dart';
import 'package:lemon/ui/home.dart';
import 'package:lemon/ui/widgets.dart';
import 'package:lemon/undo.dart';
import 'package:lemon/visualizer.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'flac_test.dart' show fakeFlac;
import 'id3_test.dart' show fakeAudio;

/// A Trash that's just another folder.
class _FolderTrash extends SystemTrash {
  _FolderTrash(this.dir);
  final Directory dir;
  var _n = 0;

  @override
  bool get canRestore => true;

  @override
  Future<String?> move(String path) async {
    final to = p.join(dir.path, '${_n++}');
    if (FileSystemEntity.isDirectorySync(path)) {
      Directory(path).renameSync(to);
    } else {
      File(path).renameSync(to);
    }
    return to;
  }
}

final _art1 = Uint8List.fromList([0xFF, 0xD8, 1, 1, 1, 0xFF, 0xD9]);
final _art2 = Uint8List.fromList([0xFF, 0xD8, 2, 2, 2, 2, 0xFF, 0xD9]);

void main() {
  late Directory root;
  late String music;
  late LibraryStore lib;

  String song(String name) => p.join(music, 'Band', 'Album', name);
  Track track(String name) => lib.tracks.firstWhere((t) => t.path == song(name));

  Future<void> setUpLibrary() async {
    Directory(p.join(music, 'Band', 'Album')).createSync(recursive: true);
    Directory(p.join(root.path, 'trash')).createSync();
    for (final n in ['a.mp3', 'b.mp3', 'c.flac']) {
      File(song(n)).writeAsBytesSync(n.endsWith('flac') ? fakeFlac(Uint8List.fromList(List.filled(600, 7))) : fakeAudio(40));
      writeFieldsAny(song(n), {'title': n[0].toUpperCase(), 'artist': 'Band', 'album': 'Album'}, picture: _art1);
    }
    File(p.join(music, 'Band', 'Album', 'cover.jpg')).writeAsBytesSync(_art1);
    lib = LibraryStore()
      ..openDatabase(sqlite3.openInMemory(), dataDir: p.join(root.path, 'data'))
      ..trash = _FolderTrash(Directory(p.join(root.path, 'trash')));
    await lib.setMusicFolder(music);
    expect(lib.tracks, hasLength(3));
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('lemon-undo');
    music = p.join(root.path, 'Music');
  });
  tearDown(() => root.deleteSync(recursive: true));

  Object? fileRating(String name) => readTrackInfo(song(name))!['rating'];

  test('ratings go back one at a time, in the files too', () async {
    await setUpLibrary();
    final a = track('a.mp3'), b = track('b.mp3');
    await lib.setRating([a], 4);
    await lib.setRating([a, b, track('c.flac')], 9);
    expect(await lib.undo(), (label: 'rating 3 songs', failed: 0));
    expect([fileRating('a.mp3'), fileRating('b.mp3'), fileRating('c.flac')], [4.0, null, null]);
    expect([track('a.mp3').rating, track('b.mp3').rating], [4.0, null]);
    expect((await lib.undo())!.label, 'rating “A”');
    expect(fileRating('a.mp3'), null);
    expect(await lib.undo(), null);
  });

  test('"7" then "." is one step, and undo waits for a rating still being written', () async {
    await setUpLibrary();
    final a = track('a.mp3');
    await lib.setRating([a], 3);
    final group = Object();
    await lib.setRating([a], 7, group: group);
    final writing = lib.setRating([a, track('b.mp3')], 7.5, group: group);
    expect((await lib.undo())!.failed, 0);
    await writing;
    expect([fileRating('a.mp3'), fileRating('b.mp3')], [3.0, null]);
  });

  test('a rating that could not be saved leaves nothing to undo', () async {
    await setUpLibrary();
    final a = track('a.mp3');
    File(a.path).deleteSync();
    expect(await lib.setRating([a], 5), 1);
    expect(lib.undoHistory.length, 0);
  });

  test('song info and artwork go back exactly as they were', () async {
    await setUpLibrary();
    // A back cover beside the front one: undo has to keep both.
    Id3Tag.rewrite(song('a.mp3'), (tag, frames) {
      frames.add(Id3Frame('APIC', 0, Uint8List.fromList([0, ...'image/png'.codeUnits, 0, 4, ...'back'.codeUnits, 0, 9, 9])));
    });
    List<String> frames() {
      final tag = Id3Tag.parse(File(song('a.mp3')).readAsBytesSync())!;
      return [for (final f in tag.frames) '${f.id}${f.flags}${f.data}']..sort();
    }

    final before = frames();
    final infoBefore = [for (final n in ['a.mp3', 'b.mp3', 'c.flac']) readTrackInfo(song(n))!..remove('bitrate')];
    final failed = await lib.writeTags('changes', [
      for (final n in ['a.mp3', 'b.mp3', 'c.flac'])
        (song(n), {'title': 'New', 'album': '', 'genre': 'Rock', 'year': '1999', 'mb_album_id': 'x-1'}),
    ], picture: _art2);
    expect(failed, 0);
    expect(track('a.mp3').title, 'New');
    expect(readArtwork(song('c.flac')), _art2);

    expect((await lib.undo())!.failed, 0);
    expect(frames(), before);
    expect([for (final n in ['a.mp3', 'b.mp3', 'c.flac']) readTrackInfo(song(n))!..remove('bitrate')], infoBefore);
    expect(readArtwork(song('b.mp3')), _art1);
    expect(readArtwork(song('c.flac')), _art1);
    expect([track('a.mp3').title, track('a.mp3').genre, track('a.mp3').mbAlbumId], ['A', '', '']);
  });

  test('songs come back from the Trash with their plays and playlist places', () async {
    await setUpLibrary();
    final a = track('a.mp3');
    lib.recordPlay(a);
    final pl = lib.createPlaylist('Mix', tracks: [track('b.mp3'), a, track('c.flac')]);
    lib.setNote(pl, a, 'why');
    final ids = [...lib.playlists.single.trackIds];

    expect(await lib.trashTracks(List.of(lib.tracks)), 0);
    expect(Directory(p.dirname(a.path)).existsSync(), isFalse, reason: 'the folder with only a cover goes too');
    expect(lib.playlists.single.trackIds, isEmpty);
    // A song added meanwhile never takes a trashed song's id.
    final other = p.join(music, 'other.mp3');
    File(other).writeAsBytesSync(fakeAudio(40));
    await lib.addFiles([other]);
    expect(ids, isNot(contains(lib.tracks.single.id)));

    expect(await lib.undo(), (label: 'moving 3 songs to the $trashName', failed: 0));
    expect(File(p.join(p.dirname(a.path), 'cover.jpg')).existsSync(), isTrue);
    expect(lib.tracks, hasLength(4));
    expect(track('a.mp3').playCount, 1);
    expect(lib.playlists.single.trackIds, ids);
    expect(lib.playlists.single.notes[a.id], 'why');
  });

  test('a song whose place is taken is reported, and nothing is overwritten', () async {
    await setUpLibrary();
    await lib.trashTracks([track('a.mp3')]);
    File(song('a.mp3')).writeAsStringSync('new');
    expect((await lib.undo())!.failed, 1);
    expect(File(song('a.mp3')).readAsStringSync(), 'new');
  });

  test('every kind of playlist change goes back', () async {
    await setUpLibrary();
    final a = track('a.mp3'), b = track('b.mp3');
    String state() => [
          for (final (pl, depth) in playlistOutline(lib.playlists))
            '$depth ${pl.id} ${pl.name} ${pl.dates} ${pl.description} ${pl.photo} ${pl.trackIds} ${pl.notes} ${pl.smart?.encode()}',
        ].join('\n');
    final photo = p.join(root.path, 'p.jpg');
    File(photo).writeAsBytesSync(_art1);

    final states = <String>[];
    Future<void> step(Object? Function() change) async {
      states.add(state());
      final n = lib.undoHistory.length;
      final r = change();
      if (r is Future) await r;
      expect(lib.undoHistory.length, n + 1, reason: 'one step each');
      expect(state(), isNot(states.last));
    }

    Playlist named(String n) => lib.playlists.firstWhere((x) => x.name == n);
    await step(() => lib.createPlaylist('Top', tracks: [a]));
    await step(() => lib.createPlaylist('One', parent: named('Top')));
    await step(() => lib.createPlaylist('Two', parent: named('Top'), tracks: [b]));
    await step(() => lib.addToPlaylist(named('One'), [a, b]));
    await step(() => lib.setNote(named('One'), a, 'note'));
    await step(() => lib.placeInPlaylist(named('Two'), [a], 0, within: named('Top')));
    await step(() => lib.reorderPlaylist(named('Two'), -1));
    await step(() => lib.placePlaylist(named('Two'), named('One'), after: true));
    await step(() => lib.movePlaylist(named('Two'), null));
    await step(() => lib.renamePlaylist(named('Two'), 'Deux'));
    await step(() => lib.setPlaylistPhoto(named('Top'), photo));
    final firstPhoto = named('Top').photo!;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await step(() => lib.updatePlaylistDetails(named('Top'), name: 'Top', dates: '2019', description: 'd', photo: photo));
    await step(() => lib.removeFromPlaylist(named('Top'), [b]));
    await step(() => lib.deletePlaylist(named('Top')));

    while (states.isNotEmpty) {
      await lib.undo();
      expect(state(), states.removeLast());
      if (states.length == 11) expect(File(firstPhoto).existsSync(), isTrue);
    }
    expect(lib.playlists, isEmpty);
    // Pictures nothing uses any more go the next time Lemon opens.
    LibraryStore().openDatabase(lib.debugDatabase, dataDir: p.join(root.path, 'data'));
    expect(File(firstPhoto).existsSync(), isFalse);
  });

  test('adding songs already in the playlist is not a step', () async {
    await setUpLibrary();
    final pl = lib.createPlaylist('Mix', tracks: [track('a.mp3')]);
    lib.addToPlaylist(pl, [track('a.mp3')]);
    expect(lib.undoHistory.length, 1);
  });

  test('old steps are dropped', () async {
    final h = UndoSteps();
    for (var i = 0; i < 150; i++) {
      h.add(UndoStep('$i', () async => 0));
    }
    expect(h.length, UndoSteps.maxSteps);
    h.add(UndoStep('big', () async => 0, bytes: UndoSteps.maxBytes + 1));
    expect(h.length, 1);
    expect((await h.undo())!.label, 'big');
  });

  test('an artist photo goes back', () async {
    final photos = ArtistPhotos()..enabled = false;
    await photos.open(folder: Directory(p.join(root.path, 'photos')));
    final one = File(p.join(root.path, '1.jpg'))..writeAsBytesSync(_art1);
    await photos.setCustom('Band', one.path);
    final back = await photos.keep('Band');
    await photos.remove('Band');
    expect(photos.photoFor('Band'), null);
    await back();
    expect(photos.photoFor('Band')!.readAsBytesSync(), _art1);
    expect(photos.isCustom('Band'), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 1100)); // its index saves a second later
  });

  testWidgets('Ctrl+Z and Cmd+Z in the app, but not while typing', (tester) async {
    ArtistPhotos.instance.enabled = false;
    await tester.binding.setSurfaceSize(const Size(1600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(setUpLibrary);
    lib.setSetting('onboarded', '1');
    final client = SoulseekClient(ShareIndex());
    await tester.pumpWidget(MaterialApp(
      home: HomeScreen(
        library: lib,
        player: PlayerController(lib),
        client: client,
        downloads: DownloadManager(client, lib),
        onSharesChanged: () async {},
        analyzer: AudioAnalyzer(),
      ),
    ));
    await tester.pump();

    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> undo(LogicalKeyboardKey mod) async {
      await tester.sendKeyDownEvent(mod);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(mod);
      await settle();
    }

    await tester.tap(find.descendant(of: find.byType(TrackTable), matching: find.text('A')).first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyEvent(LogicalKeyboardKey.digit7);
    await settle();
    await tester.sendKeyEvent(LogicalKeyboardKey.period);
    await settle();
    expect(track('a.mp3').rating, 7.5);
    await undo(LogicalKeyboardKey.controlLeft);
    expect(track('a.mp3').rating, null);
    expect(find.text('Undid rating “A”.'), findsOneWidget);
    await undo(LogicalKeyboardKey.metaLeft);
    expect(find.text('Nothing to undo.'), findsOneWidget);

    lib.createPlaylist('Mix');
    await tester.pump();
    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    await undo(LogicalKeyboardKey.controlLeft);
    expect(lib.playlists, hasLength(1), reason: 'in the search box it undoes the typing');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await undo(LogicalKeyboardKey.metaLeft);
    expect(lib.playlists, isEmpty);
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });
}
