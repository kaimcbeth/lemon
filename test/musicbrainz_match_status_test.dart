import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/tags.dart';

import 'flac_test.dart' show fakeFlac;
import 'id3_test.dart' show fakeAudio;

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('lemon_mbid'));
  tearDown(() => dir.deleteSync(recursive: true));

  const id = '0f2a1b2c-3d4e-5f60-7182-93a4b5c6d7e8';

  test('Apply saves the MusicBrainz release in MP3 and FLAC, and it reads back', () {
    final mp3 = File('${dir.path}/a.mp3')..writeAsBytesSync(fakeAudio(30));
    final flac = File('${dir.path}/b.flac')..writeAsBytesSync(fakeFlac(Uint8List.fromList(List.filled(500, 3))));
    for (final f in [mp3, flac]) {
      expect(readTrackInfo(f.path)!['mb_album_id'], '');
      expect(writeFieldsAny(f.path, {'title': 'Creep', 'mb_album_id': id}), isTrue);
      final info = readTrackInfo(f.path)!;
      expect(info['mb_album_id'], id);
      expect(info['title'], 'Creep');
    }
    // Matching again replaces it rather than adding a second one.
    expect(writeFieldsAny(mp3.path, {'mb_album_id': 'another'}), isTrue);
    expect(readTrackInfo(mp3.path)!['mb_album_id'], 'another');
    // Other edits leave it alone.
    expect(writeFieldsAny(mp3.path, {'title': 'Akudama'}), isTrue);
    expect(readTrackInfo(mp3.path)!['mb_album_id'], 'another');
  });

  Track t(int n, {String album = 'A Quiet Place to Die', String mb = ''}) =>
      Track(id: n, path: '/$n.mp3', title: 'Song $n', artist: 'Alpha Wolf', album: album, mbAlbumId: mb);

  test('the line under the songs says whether the album is matched', () {
    expect(musicBrainzMatch([t(1, mb: id), t(2, mb: id)]), (all: true, matched: 2, total: 2));
    expect(musicBrainzMatch([t(1), t(2)]), (all: false, matched: 0, total: 2));
    expect(musicBrainzMatch([t(1, mb: id), t(2)]), (all: false, matched: 1, total: 2));
    // Not a single album: nothing to say.
    expect(musicBrainzMatch([t(1), t(2, album: 'Fault')]), isNull);
    expect(musicBrainzMatch([t(1, album: '')]), isNull);
    expect(musicBrainzMatch([]), isNull);
  });
}
