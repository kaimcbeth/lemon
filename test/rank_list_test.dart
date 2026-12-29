import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
          Track(id: ++id, path: '/$id.mp3', title: '$name $id', artist: 'Artist', album: name, rating: r),
      ];
  List<Track> library() => [
        ...album('Last', [5, 5, 5, 5]),
        ...album('Tie B', [8, 8, 8, 8]),
        ...album('Few', [10, null, null, null]),
        ...album('Best', [9, 9, 9, 9]),
        ...album('Hit - Single', [10, 10]),
        ...album('Tie A', [8, 8, 8, 8]),
      ];

  test('ranks every scored album, ties sharing a place, and agrees with albumRank', () {
    final all = library();
    final scores = albumScores(all, RatingPrior.of(all));
    final ranks = albumRanks(scores);
    expect(ranks.map((k, v) => MapEntry(k.split('\u0000').last, v)), {'Best': 1, 'Tie A': 2, 'Tie B': 2, 'Last': 4});
    for (final a in groupAlbums(all, AlbumSort.artist, true)) {
      expect(ranks[a.key], albumRank(a.tracks, scores)?.rank);
    }
  });

  test('a search keeps the real places and scores', () {
    final all = library();
    final scores = albumScores(all, RatingPrior.of(all));
    // One song of an album matches: too few for the tile's own numbers to be right.
    final some = [all.firstWhere((t) => t.album == 'Last'), all.firstWhere((t) => t.album == 'Few')];
    final r = rankAlbums(groupAlbums(some, AlbumSort.artist, true), scores);
    expect(r.albums.map((a) => a.title), ['Last']);
    expect(r.ranking[r.albums.single.key], (rank: 4, score: scores[r.albums.single.key]!));
  });

  for (final width in [1600.0, 900.0]) {
    testWidgets('the Albums view switches between covers and the ranking ($width wide)', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final dir = Directory.systemTemp.createTempSync('lemon-rank-list');
      addTearDown(() => dir.deleteSync(recursive: true));
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
      final lib = LibraryStore();
      await tester.runAsync(lib.open);
      lib.loadDemo(library());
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
      await tester.pumpAndSettle();
      List<(int, String)> rows() => [
            for (final r in tester.widgetList<RankRow>(find.byType(RankRow))) (r.place.rank, r.album.title),
          ];
      expect(find.byType(AlbumTile), findsWidgets);
      expect(rows(), isEmpty);

      await tester.tap(find.byKey(const ValueKey('albums-ranking')));
      await tester.pumpAndSettle();
      expect(rows(), [(1, 'Best'), (2, 'Tie A'), (2, 'Tie B'), (4, 'Last')]);
      expect(find.byType(AlbumTile), findsNothing);
      await tester.pump(const Duration(milliseconds: 500));
      expect(lib.getSetting('album_rank_list'), 'true');

      // Picking a row lists that album's songs, and the line under them agrees with the row.
      await tester.tap(find.descendant(of: find.byType(RankRow), matching: find.text('Last')));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const ValueKey('album-rank'))).data, 'Ranked 4 of 4 albums');

      // Clicking under the last row clears it.
      final list = tester.getRect(find.byKey(const ValueKey('rank-list')));
      await tester.tapAt(list.bottomCenter - const Offset(0, 10));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('album-rank')), findsNothing);

      // Artists have no ranking list; Albums comes back to it.
      await tester.tap(find.byKey(const ValueKey('view-artists')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('albums-ranking')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('view-albums')));
      await tester.pumpAndSettle();
      expect(rows(), hasLength(4));

      await tester.tap(find.byKey(const ValueKey('albums-covers')));
      await tester.pumpAndSettle();
      expect(find.byType(AlbumTile), findsWidgets);
      await tester.pump(const Duration(milliseconds: 500));
      expect(lib.getSetting('album_rank_list'), 'false');
    });
  }
}
