import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';

void main() {
  test('sorts by artist, then album, then track number', () {
    Track t(int id, String artist, String album, int no) => Track(
        id: id, path: '/$id.mp3', title: 'T$id', artist: artist, album: album, trackNo: no);
    final sorted = sortTracks([t(1, 'B', 'X', 1), t(2, 'A', 'Y', 2), t(3, 'A', 'Y', 1)], SortKey.artist, true);
    expect(sorted.map((e) => e.id), [3, 2, 1]);
  });
}
