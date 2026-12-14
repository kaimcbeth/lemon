import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/id3.dart';

/// Fake MP3 audio: MPEG-1 Layer III, 128 kbps, 44.1 kHz (417-byte frames).
Uint8List fakeAudio(int frames) {
  final b = BytesBuilder();
  for (var i = 0; i < frames; i++) {
    final f = Uint8List(417);
    f[0] = 0xFF;
    f[1] = 0xFB;
    f[2] = 0x90;
    f[3] = 0x00;
    for (var j = 4; j < 417; j++) {
      f[j] = (i * 7 + j) % 200;
    }
    b.add(f);
  }
  return b.takeBytes();
}

Uint8List utf16Text(String s) {
  final units = <int>[0xFF, 0xFE];
  for (final u in s.codeUnits) {
    units..add(u & 0xff)..add(u >> 8);
  }
  return Uint8List.fromList([1, ...units]);
}

Uint8List audioPart(File f) {
  final bytes = f.readAsBytesSync();
  final total = Id3Tag.headerSize(bytes);
  return Uint8List.sublistView(bytes, total);
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('lemon_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('formats ratings', () {
    expect(formatRating(7), '7');
    expect(formatRating(7.5), '7.5');
    expect(formatRating(10), '10');
    expect(formatRating(null), '');
    expect(normalizeRating(7.3), 7.5);
    expect(normalizeRating(12), 10);
  });

  test('adds, changes and removes a rating on a file with no tag', () {
    final audio = fakeAudio(100);
    final f = File('${dir.path}/a.mp3')..writeAsBytesSync(audio);

    expect(Id3Tag.writeRating(f.path, 7.5), isTrue);
    var info = readTrackFile(f.path)!;
    expect(info['rating'], 7.5);
    expect(audioPart(f), audio, reason: 'audio must be untouched');
    expect((info['duration_ms'] as int) - 2612, inInclusiveRange(-20, 20));
    expect(info['bitrate'], 128);
    expect(info['title'], 'a');

    // Second write fits in the padding: file size must not change.
    final len = f.lengthSync();
    expect(Id3Tag.writeRating(f.path, 8), isTrue);
    expect(f.lengthSync(), len);
    expect(readTrackFile(f.path)!['rating'], 8.0);
    expect(audioPart(f), audio);

    expect(Id3Tag.writeRating(f.path, null), isTrue);
    expect(readTrackFile(f.path)!['rating'], isNull);
    expect(audioPart(f), audio);
  });

  test('keeps existing ID3v2.3 fields', () {
    final audio = fakeAudio(50);
    final tag = Id3Tag.render(3, [
      Id3Frame('TIT2', 0, Uint8List.fromList([0, ...latin1.encode('Hello')])),
      Id3Frame('TPE1', 0, utf16Text('Wörld ✓')),
      Id3Frame('TALB', 0, Uint8List.fromList([0, ...latin1.encode('The Album')])),
      Id3Frame('TCON', 0, Uint8List.fromList([0, ...latin1.encode('(17)')])),
      Id3Frame('TRCK', 0, Uint8List.fromList([0, ...latin1.encode('3/12')])),
    ], 0);
    final f = File('${dir.path}/b.mp3')..writeAsBytesSync([...tag, ...audio]);

    expect(Id3Tag.writeRating(f.path, 9.5), isTrue);
    final info = readTrackFile(f.path)!;
    expect(info['title'], 'Hello');
    expect(info['artist'], 'Wörld ✓');
    expect(info['album'], 'The Album');
    expect(info['genre'], 'Rock');
    expect(info['track_no'], 3);
    expect(info['rating'], 9.5);
    expect(audioPart(f), audio);
  });

  test('works with ID3v2.4 and UTF-8 text', () {
    final audio = fakeAudio(20);
    final tag = Id3Tag.render(4, [
      Id3Frame('TIT2', 0, Uint8List.fromList([3, ...utf8.encode('Café Ñ')])),
      Id3Frame('TXXX', 0, Uint8List.fromList([3, ...utf8.encode('OTHER'), 0, ...utf8.encode('keep me')])),
    ], 100);
    final f = File('${dir.path}/c.mp3')..writeAsBytesSync([...tag, ...audio]);
    final len = f.lengthSync();

    expect(Id3Tag.writeRating(f.path, 6), isTrue);
    expect(f.lengthSync(), len, reason: 'fits in existing padding');
    final info = readTrackFile(f.path)!;
    expect(info['title'], 'Café Ñ');
    expect(info['rating'], 6.0);
    final parsed = Id3Tag.parse(f.readAsBytesSync())!;
    expect(parsed.frames.where((x) => x.id == 'TXXX').length, 2);
    expect(audioPart(f), audio);
  });

  test('replaces an old rating instead of adding a second one', () {
    final f = File('${dir.path}/d.mp3')..writeAsBytesSync(fakeAudio(10));
    for (final r in [3.0, 4.5, 10.0, 1.0]) {
      expect(Id3Tag.writeRating(f.path, r), isTrue);
    }
    final parsed = Id3Tag.parse(f.readAsBytesSync())!;
    expect(parsed.frames.where(parsed.isRatingFrame).length, 1);
    expect(parsed.rating, 1.0);
  });

  test('reads ID3v1 when there is no ID3v2 tag', () {
    final v1 = Uint8List(128);
    v1.setAll(0, latin1.encode('TAG'));
    v1.setAll(3, latin1.encode('Old Song'));
    v1.setAll(33, latin1.encode('Old Artist'));
    v1[127] = 8; // Jazz
    final f = File('${dir.path}/e.mp3')..writeAsBytesSync([...fakeAudio(10), ...v1]);
    final info = readTrackFile(f.path)!;
    expect(info['title'], 'Old Song');
    expect(info['artist'], 'Old Artist');
    expect(info['genre'], 'Jazz');
  });

  test('edits text fields and cover art, keeping the rating and audio', () {
    final audio = fakeAudio(30);
    final f = File('${dir.path}/f.mp3')..writeAsBytesSync(audio);
    expect(Id3Tag.writeRating(f.path, 8.5), isTrue);
    expect(
        Id3Tag.writeFields(f.path, {'title': 'Nouveau Titre ✓', 'artist': 'Some Band', 'year': '2021', 'track_no': '4/10'},
            picture: Uint8List.fromList([0xFF, 0xD8, 1, 2, 3])),
        isTrue);
    var info = readTrackFile(f.path)!;
    expect(info['title'], 'Nouveau Titre ✓');
    expect(info['artist'], 'Some Band');
    expect(info['year'], '2021');
    expect(info['track_no'], 4);
    expect(info['rating'], 8.5);
    expect(readPicture(f.path), [0xFF, 0xD8, 1, 2, 3]);
    expect(audioPart(f), audio);

    // Clearing a field removes it; removing art works.
    expect(Id3Tag.writeFields(f.path, {'artist': ''}, removePicture: true), isTrue);
    info = readTrackFile(f.path)!;
    expect(info['artist'], '');
    expect(info['title'], 'Nouveau Titre ✓');
    expect(readPicture(f.path), isNull);
    expect(audioPart(f), audio);
  });
}
