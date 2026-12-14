import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late String music;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('lemon_import');
    music = p.join(tmp.path, 'Music');
    Directory(music).createSync();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  File make(String path, [String body = 'x']) => File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(body);

  test('copies dropped folders and loose files into the music folder', () {
    final album = p.join(tmp.path, 'Desktop', 'Some Album');
    make(p.join(album, '01 One.mp3'));
    make(p.join(album, 'CD2', '01 Two.flac'));
    make(p.join(album, 'cover.jpg'));
    make(p.join(album, '.DS_Store'));
    final loose = make(p.join(tmp.path, 'Downloads', 'Single.MP3'));

    final r = importPathsSync([album, loose.path], music);
    final paths = (r[0] as List).cast<String>();
    expect(paths, unorderedEquals([
      p.join(music, 'Some Album', '01 One.mp3'),
      p.join(music, 'Some Album', 'CD2', '01 Two.flac'),
      p.join(music, 'Imported', 'Single.MP3'),
    ]));
    expect(r[1], 3);
    expect(r[2], 1); // cover.jpg
    for (final path in paths) {
      expect(File(path).existsSync(), isTrue);
    }
    expect(File(loose.path).existsSync(), isTrue, reason: 'originals are left alone');
  });

  test('leaves songs already in the music folder where they are', () {
    final inside = make(p.join(music, 'Artist', 'Song.mp3'));
    final r = importPathsSync([p.join(music, 'Artist')], music);
    expect(r[0], [inside.path]);
    expect(r[1], 0);
  });

  test('dropping the same file twice does not duplicate it; a different one gets a new name', () {
    final a = make(p.join(tmp.path, 'a', 'Song.mp3'), 'aaaa');
    importPathsSync([a.path], music);
    final again = importPathsSync([a.path], music);
    expect(again[0], [p.join(music, 'Imported', 'Song.mp3')]);
    expect(again[1], 0);

    final b = make(p.join(tmp.path, 'b', 'Song.mp3'), 'bbbbbbbb');
    final other = importPathsSync([b.path], music);
    expect(other[0], [p.join(music, 'Imported', 'Song 2.mp3')]);
  });
}
