import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late String music;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('lemon_trash');
    music = p.join(tmp.path, 'Music');
    Directory(music).createSync();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  void make(String path) => File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync('x');

  test('a folder with only cover art and clutter left is a leftover', () {
    final album = p.join(music, 'Artist', 'Album');
    make(p.join(album, 'cover.jpg'));
    make(p.join(album, '.DS_Store'));
    make(p.join(album, 'rip.log'));
    expect(LibraryStore.leftoverFolder(album, music), isTrue);
  });

  test('an empty folder is a leftover', () {
    final album = p.join(music, 'Album');
    Directory(album).createSync();
    expect(LibraryStore.leftoverFolder(album, music), isTrue);
  });

  test('a folder that still has music, a subfolder or other files is kept', () {
    final a = p.join(music, 'A');
    make(p.join(a, 'cover.jpg'));
    make(p.join(a, '02 Song.mp3'));
    expect(LibraryStore.leftoverFolder(a, music), isFalse);

    final b = p.join(music, 'B');
    make(p.join(b, 'Disc 2', 'cover.jpg'));
    expect(LibraryStore.leftoverFolder(b, music), isFalse);

    final c = p.join(music, 'C');
    make(p.join(c, 'notes.pdf'));
    expect(LibraryStore.leftoverFolder(c, music), isFalse);
  });

  test('never the music folder itself, or anything outside it', () {
    expect(LibraryStore.leftoverFolder(music, music), isFalse);
    final outside = p.join(tmp.path, 'Elsewhere');
    Directory(outside).createSync();
    expect(LibraryStore.leftoverFolder(outside, music), isFalse);
    expect(LibraryStore.leftoverFolder(outside, null), isFalse);
  });
}
