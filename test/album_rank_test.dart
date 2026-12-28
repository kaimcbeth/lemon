import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/demo.dart';
import 'package:lemon/downloads.dart';
import 'package:lemon/library.dart';
import 'package:lemon/player.dart';
import 'package:lemon/soulseek/client.dart';
import 'package:lemon/soulseek/shares.dart';
import 'package:lemon/ui/album_grid.dart';
import 'package:lemon/ui/home.dart';
import 'package:lemon/visualizer.dart';

void main() {
  var id = 0;
  List<Track> album(String name, List<double?> ratings) => [
        for (final r in ratings)
          Track(id: ++id, path: '/$id.mp3', title: 'T$id', artist: 'Artist', album: name, rating: r),
      ];

  test('an album ranks by score among the scored albums', () {
    final best = album('Best', [9, 9, 9, 9]), tie1 = album('Tie 1', [8, 8, 8, 8]), tie2 = album('Tie 2', [8, 8, 8, 8]);
    final last = album('Last', [5, 5, 5, 5]);
    final few = album('Few', [10, null, null, null]), single = album('Hit - Single', [10, 10]);
    final all = [...last, ...tie1, ...few, ...best, ...single, ...tie2];
    final scores = albumScores(all, RatingPrior.of(all));

    expect(albumRank(best, scores), (rank: 1, total: 4));
    expect(albumRank(tie1, scores), (rank: 2, total: 4));
    expect(albumRank(tie2, scores), (rank: 2, total: 4));
    expect(albumRank(last, scores), (rank: 4, total: 4));
    // Some of its songs (a rating filter, say) still mean the album.
    expect(albumRank([best.first], scores), (rank: 1, total: 4));
    // No score, more than one album, or nothing at all: no rank.
    expect(albumRank(few, scores), isNull);
    expect(albumRank(single, scores), isNull);
    expect(albumRank([...best, ...last], scores), isNull);
    expect(albumRank([], scores), isNull);
  });

  testWidgets('selecting an album shows its rank under the songs, whatever the search', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('lemon-rank');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final lib = LibraryStore();
    await tester.runAsync(lib.open);
    lib.loadDemo(demoTracks());
    lib.setSetting('onboarded', '1');
    lib.setSetting('library_view', 'albums');
    final client = SoulseekClient(ShareIndex());
    await tester.pumpWidget(MaterialApp(
      home: HomeScreen(
        library: lib,
        player: PlayerController(lib),
        client: client,
        downloads: DownloadManager(client, lib),
        onSharesChanged: () async {},
        analyzer: AudioAnalyzer(),
      ),
    ));
    await tester.pump();
    final rank = find.byKey(const ValueKey('album-rank'));
    expect(rank, findsNothing);

    final scores = albumScores(lib.tracks, lib.ratingPrior);
    final order = scores.keys.toList()..sort((a, b) => scores[b]!.compareTo(scores[a]!));
    // The first two tie for #1, so the next is #3.
    final name = order[2].split('\u0000').last;
    final want = 'Ranked #3 of ${order.length} albums';
    Finder tile() => find.descendant(of: find.byType(AlbumGrid), matching: find.text(name)).first;

    await tester.ensureVisible(tile());
    await tester.tap(tile());
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(rank).data, want);

    await tester.enterText(find.byType(TextField).first, name);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(rank).data, want);
  });
}
