import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/trash.dart';
import 'package:path/path.dart' as p;

/// Uses the computer's real Trash or Recycle Bin, so it only runs on a Mac or Windows (in the build).
void main() {
  const trash = SystemTrash();
  final skip = trash.canRestore ? false : 'needs a Mac or Windows';

  test('a song and its folder go to the Trash and come back', () async {
    final root = Directory(Directory.systemTemp.createTempSync('lemon-trash').resolveSymbolicLinksSync());
    addTearDown(() => root.deleteSync(recursive: true));
    final album = Directory(p.join(root.path, "It's a “Test” & más"))..createSync();
    final song = File(p.join(album.path, '01 Sóng.mp3'));
    File(p.join(album.path, 'cover.jpg')).writeAsStringSync('cover');

    // Twice over, so the second time the Trash has seen that name before.
    for (final words in ['first', 'second']) {
      song.writeAsStringSync(words);
      final songAt = await trash.move(song.path);
      expect(song.existsSync(), isFalse);
      final albumAt = await trash.move(album.path);
      expect(album.existsSync(), isFalse);

      await trash.restore(album.path, albumAt);
      expect(File(p.join(album.path, 'cover.jpg')).readAsStringSync(), 'cover');
      await trash.restore(song.path, songAt);
      expect(song.readAsStringSync(), words);
      // Nothing is overwritten by putting it back again.
      await expectLater(trash.restore(song.path, songAt), throwsA(isA<Exception>()));
      expect(song.readAsStringSync(), words);
    }
    await expectLater(trash.move(p.join(album.path, 'missing.mp3')), throwsA(isA<Exception>()));
  }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));
}
