import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/musicbrainz.dart';

void main() {
  test('matches messy local titles to the right MusicBrainz tracks', () {
    Track local(int id, String title, {int? no, int ms = 0}) =>
        Track(id: id, path: '/$id.mp3', title: title, trackNo: no, durationMs: ms);
    final mine = [
      local(1, '03 - glasshouse', ms: 241000),
      local(2, 'Ocean Floor (Remastered)', ms: 200000),
      local(3, 'Half_Light', no: 2, ms: 188000),
      local(4, 'Something Else Entirely', ms: 60000),
    ];
    final mb = [
      MbTrack(disc: 1, number: 1, title: 'Ocean Floor', artist: 'A', lengthMs: 199500),
      MbTrack(disc: 1, number: 2, title: 'Half Light', artist: 'A', lengthMs: 188200),
      MbTrack(disc: 1, number: 3, title: 'Glasshouse', artist: 'A', lengthMs: 241300),
    ];
    final m = matchTracks(mine, mb);
    expect(m, [2, 0, 1, null]);
  });

  test('title normalising ignores track numbers and punctuation', () {
    expect(normTitle('07. Run the Tape!'), 'run the tape');
    expect(titleSimilarity('Run_the_Tape', 'Run the Tape'), 1.0);
  });

  MbRelease rel(String id, int tracks, {int score = 100}) =>
      MbRelease(id: id, title: 'Singularity', artist: 'Northlane', trackCount: tracks, score: score);

  test('12 songs: exact count first, then releases that can hold them all, then smaller', () {
    final ranked = rankReleases([rel('cd10', 10), rel('dig10', 10), rel('deluxe20', 20), rel('d13', 13), rel('e12', 12)], 12);
    expect(ranked.map((r) => r.id), ['e12', 'd13', 'deluxe20', 'cd10', 'dig10']);
  });

  group('busy MusicBrainz', () {
    late HttpServer server;
    late int requests;
    late int failFirst;
    late int status;

    setUp(() async {
      requests = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) {
        requests++;
        if (requests <= failFirst) {
          req.response.statusCode = status;
        } else {
          req.response.write(jsonEncode({
            'releases': [
              {'id': 'r1', 'title': 'Singularity', 'track-count': 10}
            ]
          }));
        }
        req.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    MusicBrainz mb() => MusicBrainz(
        base: Uri.parse('http://127.0.0.1:${server.port}/ws/2/'),
        minGap: Duration.zero,
        retryDelay: const Duration(milliseconds: 10));

    test('tries again by itself and succeeds', () async {
      failFirst = 2;
      status = 503;
      var retries = 0;
      final client = mb()..onRetry = () => retries++;
      final r = await client.searchReleases('Northlane', 'Singularity');
      expect(r.single.id, 'r1');
      expect(requests, 3);
      expect(retries, 2);
    });

    test('gives up with a plain message, no "Exception:"', () async {
      failFirst = 100;
      status = 503;
      final f = mb().searchReleases('Northlane', 'Singularity');
      await expectLater(
          f,
          throwsA(isA<MusicBrainzException>()
              .having((e) => e.toString(), 'text', startsWith('MusicBrainz is very busy'))));
      expect(requests, MusicBrainz.maxAttempts);
    });

    test('a server that never finishes its answer does not hang Lemon', () async {
      final silent = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var hits = 0;
      silent.listen((req) {
        hits++;
        req.response.statusCode = 200;
        req.response.write('{"releases": ['); // ...and never finishes.
      });
      final client = MusicBrainz(
          base: Uri.parse('http://127.0.0.1:${silent.port}/ws/2/'),
          minGap: Duration.zero,
          retryDelay: const Duration(milliseconds: 10),
          attemptTimeout: const Duration(milliseconds: 200));
      final watch = Stopwatch()..start();
      await expectLater(client.searchReleases('a', 'b'), throwsA(isA<MusicBrainzException>()));
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(hits, MusicBrainz.maxAttempts);
      // And the next search isn't stuck behind it.
      await expectLater(client.searchReleases('a', 'b'), throwsA(isA<MusicBrainzException>()));
      await silent.close(force: true);
    });

    test('gives up once it has been trying too long', () async {
      failFirst = 100;
      status = 503;
      final client = MusicBrainz(
          base: Uri.parse('http://127.0.0.1:${server.port}/ws/2/'),
          minGap: Duration.zero,
          retryDelay: const Duration(milliseconds: 300),
          giveUpAfter: const Duration(milliseconds: 500));
      await expectLater(client.searchReleases('a', 'b'), throwsA(isA<MusicBrainzException>()));
      expect(requests, lessThan(MusicBrainz.maxAttempts));
    });

    test('does not retry a missing release', () async {
      failFirst = 100;
      status = 404;
      await expectLater(mb().searchReleases('a', 'b'), throwsA(isA<MusicBrainzException>()));
      expect(requests, 1);
    });
  });

  test('cover thumbnails: falls back to the album cover, and fetches each once', () async {
    final hits = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) {
      hits.add(req.uri.path);
      if (req.uri.path == '/release-group/g1/front-250') {
        req.response.add([1, 2, 3]);
      } else {
        req.response.statusCode = 404;
      }
      req.response.close();
    });
    final mb = MusicBrainz(coverBase: Uri.parse('http://127.0.0.1:${server.port}/'));
    final r = MbRelease(id: 'r1', title: 'Singularity', artist: 'Northlane', releaseGroupId: 'g1');
    expect(await mb.thumbnail(r), [1, 2, 3]);
    expect(await mb.thumbnail(r), [1, 2, 3]);
    expect(hits, ['/release/r1/front-250', '/release-group/g1/front-250']);

    final none = MbRelease(id: 'r2', title: 'X', artist: 'Y');
    expect(await mb.thumbnail(none), isNull);
    await server.close(force: true);
  });
}
