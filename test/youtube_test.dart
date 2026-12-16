import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/downloads.dart';
import 'package:lemon/library.dart';
import 'package:lemon/soulseek/client.dart';
import 'package:lemon/soulseek/protocol.dart';
import 'package:lemon/soulseek/shares.dart';
import 'package:lemon/ui/soulseek_view.dart';
import 'package:lemon/youtube.dart';

void main() {
  group('reading pasted links', () {
    String? video(String s) => switch (YouTubeLink.parse(s)) { YouTubeVideoLink(:final id) => id, _ => null };
    String? list(String s) => switch (YouTubeLink.parse(s)) { YouTubePlaylistLink(:final id) => id, _ => null };

    test('video links in every usual shape', () {
      expect(video('https://www.youtube.com/watch?v=dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
      expect(video('  https://youtu.be/dQw4w9WgXcQ?si=abc  '), 'dQw4w9WgXcQ');
      expect(video('https://m.youtube.com/watch?v=dQw4w9WgXcQ&t=42s'), 'dQw4w9WgXcQ');
      expect(video('https://music.youtube.com/watch?v=dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
      expect(video('https://www.youtube.com/shorts/dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
      expect(video('youtube.com/watch?v=dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
    });

    test('a video inside a playlist means just that video', () {
      expect(video('https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI'), 'dQw4w9WgXcQ');
    });

    test('a playlist link means the whole playlist', () {
      expect(list('https://www.youtube.com/playlist?list=PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI'),
          'PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI');
    });

    test('anything else is not YouTube', () {
      expect(YouTubeLink.parse(''), isNull);
      expect(YouTubeLink.parse('hello there'), isNull);
      expect(YouTubeLink.parse('dQw4w9WgXcQ'), isNull);
      expect(YouTubeLink.parse('https://vimeo.com/12345678'), isNull);
      expect(YouTubeLink.parse('https://notyoutube.com/watch?v=dQw4w9WgXcQ'), isNull);
    });
  });

  group('artist and title from the video', () {
    test('"Artist - Song (Official Video)"', () {
      final g = guessArtistTitle('Velvet Harbor - Half Light (Official Music Video)', 'VelvetHarborVEVO');
      expect(g.artist, 'Velvet Harbor');
      expect(g.title, 'Half Light');
    });

    test('topic channels lose " - Topic"', () {
      final g = guessArtistTitle('Half Light', 'Velvet Harbor - Topic');
      expect(g.artist, 'Velvet Harbor');
      expect(g.title, 'Half Light');
    });

    test('plain title uses the channel', () {
      final g = guessArtistTitle('Half Light [Lyrics]', 'Velvet Harbor');
      expect(g.artist, 'Velvet Harbor');
      expect(g.title, 'Half Light');
    });

    test('keeps remix and live notes', () {
      final g = guessArtistTitle('Velvet Harbor – Half Light (Live at the Barn) [HD]', 'someone');
      expect(g.artist, 'Velvet Harbor');
      expect(g.title, 'Half Light (Live at the Barn)');
    });
  });

  testWidgets('the YouTube box says when a link is not YouTube', (t) async {
    await t.binding.setSurfaceSize(const Size(1600, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final client = SoulseekClient(ShareIndex());
    final downloads = DownloadManager(client, LibraryStore());
    await t.pumpWidget(MaterialApp(home: Scaffold(body: DownloadsView(downloads: downloads, client: client))));
    expect(find.text('Get MP3'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'https://vimeo.com/123');
    await t.tap(find.text('Get MP3'));
    await t.pumpAndSettle();
    expect(find.text("That doesn't look like a YouTube link."), findsOneWidget);
    expect(downloads.items, isEmpty);
  });

  testWidgets('YouTube downloads show in the list with their own wording', (t) async {
    await t.binding.setSurfaceSize(const Size(1600, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final client = SoulseekClient(ShareIndex());
    final downloads = DownloadManager(client, LibraryStore());
    downloads.items
      ..add(DownloadItem('YouTube', SlskFile('youtube\\abc', 0), 'Velvet Harbor')
        ..youtubeId = 'abcdefghijk'
        ..title = 'Velvet Harbor - Half Light'
        ..size = 4000000
        ..state = DlState.queued)
      ..add(DownloadItem('YouTube', SlskFile('youtube\\def', 0), 'YouTube')
        ..youtubeId = 'bcdefghijkl'
        ..title = 'YouTube video bcdefghijkl'
        ..state = DlState.failed
        ..error = "the video isn't available (private, removed or blocked)");
    await t.pumpWidget(MaterialApp(home: Scaffold(body: DownloadsView(downloads: downloads, client: client))));
    expect(find.text('Velvet Harbor - Half Light'), findsOneWidget);
    expect(find.text('Waiting its turn'), findsOneWidget);
    expect(find.textContaining("Failed: the video isn't available"), findsOneWidget);
    expect(find.textContaining('YouTube  ·  '), findsOneWidget);
  });
}
