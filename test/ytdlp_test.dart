import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/youtube.dart';
import 'package:lemon/ytdlp.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('lemon_ytdlp'));
  tearDown(() => dir.deleteSync(recursive: true));
  final fake = File('test/fixtures/fake_yt_dlp.sh').absolute.path;

  test('looks up, downloads with progress, and names the song', () async {
    final src = YtDlpSource(ytDlpPath: fake);
    YouTubeVideoInfo? seen;
    final progress = <(int, int)>[];
    final (info, file) = await src.fetch('sZALWV6Af_A', dir,
        onInfo: (i) => seen = i, onProgress: (a, b) => progress.add((a, b)));
    expect(seen, isNotNull);
    expect(info.artist, 'Velvet Harbor');
    expect(info.title, 'Half Light');
    expect(info.extension, 'm4a');
    expect(file.path, endsWith('yt_sZALWV6Af_A.m4a'));
    expect(file.lengthSync(), 3000);
    expect(progress.last, (3000, 3000));
    // The saved details are tidied away.
    expect(dir.listSync().map((f) => f.path.split(Platform.pathSeparator).last), ['yt_sZALWV6Af_A.m4a']);
  });

  test("passes on yt-dlp's reason in plain words", () async {
    final src = YtDlpSource(ytDlpPath: fake);
    await expectLater(
      src.fetch('privatevid1', dir, onInfo: (_) {}, onProgress: (_, __) {}),
      throwsA(isA<YouTubeProblem>().having((e) => e.message, 'message', 'this video is private')),
    );
  });

  test('gives up when yt-dlp goes quiet instead of hanging', () async {
    final src = YtDlpSource(ytDlpPath: fake, stallLimit: const Duration(seconds: 1));
    await expectLater(
      src.fetch('stuckvideo1', dir, onInfo: (_) {}, onProgress: (_, __) {}),
      throwsA(isA<YouTubeProblem>().having((e) => e.message, 'message', contains('stopped answering'))),
    );
  });

  test('lists a playlist', () async {
    expect(await YtDlpSource(ytDlpPath: fake).playlistVideos('PLx'), ['aaaaaaaaaaa', 'bbbbbbbbbbb']);
  });

  test('reads progress lines and error text', () {
    expect(parseYtDlpProgress('LEMON 1024 NA 4096.0'), (1024, 4096));
    expect(parseYtDlpProgress('[download] something else'), isNull);
    expect(ytDlpErrorText(['ERROR: [youtube] abc: Sign in to confirm you’re not a bot']), contains('bot'));
    expect(ytDlpErrorText(['ERROR: [youtube] sZALWV6Af_A: Something new broke']), 'Something new broke');
    expect(ytDlpErrorText([]), contains('without saying why'));
  });

  test('uses YouTube Music names when yt-dlp has them', () {
    final i = ytDlpVideoInfo('x', {'title': 'Whatever (Official Audio)', 'channel': 'Label', 'artist': 'Real Artist', 'track': 'Real Song', 'ext': 'webm', 'filesize_approx': 99.5});
    expect((i.artist, i.title, i.extension, i.size), ('Real Artist', 'Real Song', 'webm', 99));
  });
}
