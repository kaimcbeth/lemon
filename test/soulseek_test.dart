import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/soulseek/client.dart';
import 'package:lemon/soulseek/protocol.dart';
import 'package:lemon/soulseek/shares.dart';
import 'package:lemon/ui/soulseek_view.dart';

void main() {
  test('login message matches the protocol documentation example', () {
    // From the Nicotine+ protocol docs: username/password, version 177/1.
    final m = (Msg()
          ..str('username')
          ..str('password')
          ..u32(177)
          ..str('d51c9a7e9353746a6020f9602d452929')
          ..u32(1))
        .frame32(1);
    expect(m.sublist(0, 8), [0x48, 0, 0, 0, 1, 0, 0, 0]);
    expect(m.length, 0x48 + 4);
  });

  test('reader round-trips values', () {
    final m = (Msg()
          ..u8(7)
          ..u32(123456)
          ..u64(1 << 40)
          ..str('Café ✓')
          ..boolean(true)
          ..i32(-5))
        .body;
    final r = Reader(m);
    expect(r.u8(), 7);
    expect(r.u32(), 123456);
    expect(r.u64(), 1 << 40);
    expect(r.str(), 'Café ✓');
    expect(r.boolean(), isTrue);
    expect(r.i32(), -5);
    expect(r.done, isTrue);
  });

  test('IP addresses decode in the right order', () {
    // 1.2.3.4 is sent as the little-endian uint32 0x01020304.
    final r = Reader((Msg()..u32(0x01020304)).body);
    expect(r.ip(), '1.2.3.4');
  });

  test('search responses survive a build/parse round trip', () {
    final files = [
      SlskFile('Music\\Artist\\Album\\01 Song.mp3', 5000000, bitrate: 320, duration: 200),
      SlskFile('Music\\Artist\\Album\\02 Other.flac', 30000000, duration: 210, sampleRate: 44100, bitDepth: 16),
    ];
    final framed = buildSearchResponse('me', 42, files, freeSlot: true, speed: 1000, queue: 3);
    final r = Reader(framed);
    expect(r.u32(), framed.length - 4);
    expect(r.u32(), PeerCode.fileSearchResponse);
    final res = parseSearchResponse(Uint8List.fromList(zlib.decode(r.rest())));
    expect(res.user, 'me');
    expect(res.token, 42);
    expect(res.files.length, 2);
    expect(res.files[0].bitrate, 320);
    expect(res.files[0].folder, 'Music\\Artist\\Album');
    expect(res.files[0].name, '01 Song.mp3');
    expect(res.files[1].extension, 'flac');
    expect(res.freeSlot, isTrue);
    expect(res.queue, 3);
  });

  test('results are grouped into albums, best source first', () {
    final s = SearchSession('q', 1);
    s.add(SearchResponse('slow', [
      for (var i = 0; i < 10; i++) SlskFile('a\\Album\\$i.mp3', 100, bitrate: 320),
      SlskFile('a\\Album\\cover.jpg', 10),
    ], false, 1000, 20));
    s.add(SearchResponse('fast', [for (var i = 0; i < 10; i++) SlskFile('b\\Album\\$i.mp3', 100, bitrate: 320)], true,
        3000000, 0));
    final g = groupResults(s);
    expect(g.length, 2);
    expect(g.first.user, 'fast');
    expect(g.last.files.length, 10, reason: 'non-audio files are left out');
    expect(g.first.name, 'Album');
  });

  test('share search needs every word and honours exclusions', () {
    final idx = ShareIndex()
      ..files = [
        SharedFile('Lemon\\Velvet Harbor\\Lanterns\\01 Ocean Floor.mp3', '/x/1.mp3', 1, 128, 200),
        SharedFile('Lemon\\Velvet Harbor\\Live\\01 Ocean Floor (Live).mp3', '/x/2.mp3', 1, 128, 200),
      ];
    expect(idx.search('velvet ocean').length, 2);
    expect(idx.search('velvet ocean -live').length, 1);
    expect(idx.search('nothing here'), isEmpty);
  });
}
