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
import 'package:lemon/ui/widgets.dart';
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

  test('every scored album gets its rank, and ties share one', () {
    expect(albumRanks({'a': 7, 'b': 9, 'c': 8, 'd': 8}), {'b': 1, 'c': 2, 'd': 2, 'a': 4});
    expect(albumRanks({}), isEmpty);
  });

  testWidgets('a setting puts the rank in the bottom left of album covers', (tester) async {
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
    final badge = find.byKey(const ValueKey('rank-badge'));
    expect(badge, findsNothing);

    // Turned on in Settings: the covers behind it change straight away.
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const ValueKey('show-album-ranks'));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(lib.showAlbumRanks, isTrue);

    final ranks = albumRanks(albumScores(lib.tracks, lib.ratingPrior));
    expect(badge, findsNWidgets(ranks.length));
    for (final e in ranks.entries) {
      final tile = find.byKey(ValueKey(e.key));
      final onTile = find.descendant(of: tile, matching: badge);
      expect(tester.widget<Text>(find.descendant(of: onTile, matching: find.byType(Text))).data, '${e.value}');
      final cover = tester.getRect(find.descendant(of: tile, matching: find.byType(ArtworkThumb)));
      expect(tester.getRect(onTile).left - cover.left, closeTo(5, 1));
      expect(cover.bottom - tester.getRect(onTile).bottom, closeTo(5, 1));
    }

    lib.showAlbumRanks = false;
    await tester.pump();
    expect(badge, findsNothing);
  });

  testWidgets('a long rank stays clear of the score on the smallest cover', (tester) async {
    final tracks = [
      for (var i = 0; i < 4; i++)
        Track(id: i, path: '/$i.mp3', title: 'T$i', artist: 'A', album: 'B', rating: i == 0 ? null : 9)
    ];
    final album = groupAlbums(tracks, AlbumSort.title, true).single;
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          width: kMinCoverSize + 12,
          child: AlbumTile(album: album, size: kMinCoverSize, selected: false, rating: ratingBadge(album), rank: 1234),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    final rank = tester.getRect(find.byKey(const ValueKey('rank-badge')));
    expect(rank.right, lessThan(tester.getRect(find.byKey(const ValueKey('rating-badge'))).left));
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
    final want = 'Ranked 3 of ${order.length} albums';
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
