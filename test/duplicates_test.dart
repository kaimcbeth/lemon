import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/tag_editor.dart';

void main() {
  var nextId = 1;
  Track t(String title, {String path = '', int ms = 200000, double? rating, int plays = 0, int bitrate = 0, int added = 0}) =>
      Track(
        id: nextId++,
        path: path.isEmpty ? '/m/$title-$nextId.mp3' : path,
        title: title,
        artist: 'Artist',
        album: 'Album',
        durationMs: ms,
        rating: rating,
        playCount: plays,
        bitrate: bitrate,
        dateAdded: added,
      );

  test('an album imported twice: one copy of each song is removed', () {
    final album = [
      for (final n in ['Ritual Hymns', 'Ov Sword and Nails', 'Chalice'])
        for (final p in ['/m/$n.flac', '/m/$n 1.flac']) t(n, path: p),
    ];
    final extras = extraCopies(findDuplicates(album));
    expect(extras.map((e) => e.path), unorderedEquals(['/m/Ritual Hymns 1.flac', '/m/Ov Sword and Nails 1.flac', '/m/Chalice 1.flac']));
  });

  test('keeps the rated copy, then the most played, then the better file, then the oldest', () {
    final rated = t('A', rating: 7);
    expect(keeperOf([t('A', plays: 9, bitrate: 320), rated]), same(rated));
    final played = t('A', plays: 3);
    expect(keeperOf([t('A', bitrate: 320), played]), same(played));
    final better = t('A', bitrate: 320, added: 5);
    expect(keeperOf([t('A', bitrate: 128, added: 1), better]), same(better));
    final older = t('A', added: 1);
    expect(keeperOf([t('A', added: 2), older]), same(older));
  });

  test('different versions and different songs are left alone', () {
    final tracks = [t('Song'), t('Song (Live)', ms: 260000), t('Other')];
    expect(extraCopies(findDuplicates(tracks)), isEmpty);
  });

  test('three copies leave one', () {
    final tracks = [t('Song'), t('Song'), t('Song')];
    expect(extraCopies(findDuplicates(tracks)), hasLength(2));
  });
}
