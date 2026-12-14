import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/flac.dart';
import 'package:lemon/tags.dart';

Uint8List fakeFlac(Uint8List audio) {
  final b = BytesBuilder()..add(latin1.encode('fLaC'));
  // STREAMINFO: 44.1 kHz, stereo, 16-bit, 441000 samples (10 s).
  final si = Uint8List(34);
  si[10] = 0x0A;
  si[11] = 0xC4;
  si[12] = 0x42;
  si[13] = 0xF0;
  si.setAll(14, [0x00, 0x06, 0xBA, 0xA8]);
  b.add([0x00, 0, 0, 34]);
  b.add(si);
  // VORBIS_COMMENT with TITLE=Hi
  final vc = BytesBuilder();
  void u32(int v) => vc.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
  u32(4);
  vc.add(latin1.encode('test'));
  u32(1);
  u32(8);
  vc.add(latin1.encode('TITLE=Hi'));
  final vcb = vc.takeBytes();
  b.add([0x80 | 4, 0, 0, vcb.length]);
  b.add(vcb);
  b.add(audio);
  return b.takeBytes();
}

Uint8List audioOf(File f) {
  final raf = f.openSync();
  try {
    final ff = FlacFile.read(raf)!;
    return Uint8List.fromList(f.readAsBytesSync().sublist(ff.audioOffset));
  } finally {
    raf.closeSync();
  }
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('lemon_flac'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('reads, rates and edits FLAC files without touching the audio', () {
    final audio = Uint8List.fromList([for (var i = 0; i < 5000; i++) (i * 13) % 256]);
    final f = File('${dir.path}/a.flac')..writeAsBytesSync(fakeFlac(audio));

    var info = readTrackInfo(f.path)!;
    expect(info['title'], 'Hi');
    expect(info['duration_ms'], 10000);
    expect(info['rating'], isNull);

    expect(writeRatingAny(f.path, 7.5), isTrue);
    expect(readTrackInfo(f.path)!['rating'], 7.5);
    expect(audioOf(f), audio);

    final len = f.lengthSync();
    expect(writeRatingAny(f.path, 9), isTrue);
    expect(f.lengthSync(), len, reason: 'second write fits in the padding');
    expect(readTrackInfo(f.path)!['rating'], 9.0);

    expect(
        writeFieldsAny(f.path, {'title': 'Nouveau ✓', 'artist': 'Band', 'track_no': '3'},
            picture: Uint8List.fromList([1, 2, 3, 4])),
        isTrue);
    info = readTrackInfo(f.path)!;
    expect(info['title'], 'Nouveau ✓');
    expect(info['artist'], 'Band');
    expect(info['track_no'], 3);
    expect(info['rating'], 9.0);
    expect(readArtwork(f.path), [1, 2, 3, 4]);
    expect(audioOf(f), audio);

    expect(writeRatingAny(f.path, null), isTrue);
    expect(readTrackInfo(f.path)!['rating'], isNull);
    expect(audioOf(f), audio);
  });

  test('picks the right output format for each quality', () {
    expect(targetExtension('flac', Quality.original), 'flac');
    expect(targetExtension('wav', Quality.original), 'flac');
    expect(targetExtension('m4a', Quality.original), 'mp3');
    expect(targetExtension('mp3', Quality.original), 'mp3');
    expect(targetExtension('flac', Quality.k320), 'mp3');
    expect(Quality.parse(null), Quality.k128);
    expect(Quality.parse('k256'), Quality.k256);
  });
}
