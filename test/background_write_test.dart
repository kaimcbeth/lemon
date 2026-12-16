import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/tags.dart';

import 'flac_test.dart' show fakeFlac;
import 'id3_test.dart' show fakeAudio;

/// Stands in for a dialog: it holds something that can't be copied to another
/// isolate (like a network client or the widget tree) and uses `this` in a
/// closure, the way setState(() { ... }) does.
class _FakeDialog {
  final _port = ReceivePort();
  String step = 'review';

  void setState(void Function() f) => f();

  Future<int> apply(List<(String, Map<String, String>)> jobs, Uint8List art) async {
    setState(() => step = 'saving');
    try {
      return await writeFieldsInBackground(jobs, picture: art);
    } finally {
      setState(() => step = 'done');
      _port.close();
    }
  }

  /// The old way: Isolate.run with a closure written inside the method.
  Future<int> applyInline(List<(String, Map<String, String>)> jobs) async {
    setState(() => step = 'saving');
    try {
      return await Isolate.run(() => jobs.length);
    } finally {
      _port.close();
    }
  }
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('lemon_bg'));
  tearDown(() => dir.deleteSync(recursive: true));

  final cover = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 0xFF, 0xD9]);
  const fields = {
    'title': 'Acid Romance',
    'artist': 'Alpha Wolf',
    'album': 'A Quiet Place to Die',
    'album_artist': 'Alpha Wolf',
    'year': '2020',
    'track_no': '5',
  };

  test('the old inline way fails from a class like the dialog (the bug)', () async {
    await expectLater(_FakeDialog().applyInline([('x', {})]), throwsArgumentError);
  });

  test('saving matched tags from the dialog writes every MP3 and FLAC', () async {
    final mp3 = File('${dir.path}/05 acid romance.mp3')..writeAsBytesSync(fakeAudio(40));
    final flac = File('${dir.path}/06.flac')..writeAsBytesSync(fakeFlac(Uint8List.fromList(List.filled(600, 7))));
    final missing = '${dir.path}/gone.mp3';

    final dialog = _FakeDialog();
    final failed = await dialog.apply([
      (mp3.path, fields),
      (flac.path, {...fields, 'title': 'Rot in Pieces', 'track_no': '6'}),
      (missing, fields),
    ], cover);

    expect(failed, 1, reason: 'only the missing file fails');
    expect(dialog.step, 'done');

    final m = readTrackInfo(mp3.path)!;
    expect(m['title'], 'Acid Romance');
    expect(m['album'], 'A Quiet Place to Die');
    expect(m['track_no'] ?? m['trackNo'], anyOf(5, '5'));
    expect(readArtwork(mp3.path), cover);

    final f = readTrackInfo(flac.path)!;
    expect(f['title'], 'Rot in Pieces');
    expect(f['album'], 'A Quiet Place to Die');
    expect(readArtwork(flac.path), cover);
  });
}
