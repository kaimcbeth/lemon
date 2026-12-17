import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/artist_photos.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/album_grid.dart';
import 'package:lemon/ui/confetti.dart';
import 'package:lemon/ui/widgets.dart';

void main() {
  group('library milestones', () {
    test('fires for the highest milestone passed on the way up', () {
      expect(libraryMilestoneCrossed(99, 100, 1000), 10);
      expect(libraryMilestoneCrossed(100, 101, 1000), isNull); // already past 10%
      expect(libraryMilestoneCrossed(240, 510, 1000), 50); // jumped past 25% and 50%
      expect(libraryMilestoneCrossed(999, 1000, 1000), 100);
    });

    test('never fires going down or with an empty library', () {
      expect(libraryMilestoneCrossed(100, 99, 1000), isNull);
      expect(libraryMilestoneCrossed(0, 0, 0), isNull);
    });

    test('a milestone needs the whole percentage, not a rounded one', () {
      // 12,504 songs: 10% is 1,250.4, so 1,250 rated isn't there yet.
      expect(libraryMilestoneCrossed(1249, 1250, 12504), isNull);
      expect(libraryMilestoneCrossed(1250, 1251, 12504), 10);
    });

    test('the meter says how far to the next milestone', () {
      expect(completionDetail(0, 12504), '1,251 to go to 10%');
      expect(completionDetail(1251, 12504), '1,875 to go to 25%');
      expect(completionDetail(12503, 12504), '1 to go to 100%');
      expect(completionDetail(12504, 12504), 'Every song rated');
      expect(completionPercent(1, 12504), '<1%');
      expect(completionPercent(3124, 12504), '24%'); // 24.98: rounded down
      expect(completionPercent(12503, 12504), '99%');
      expect(completionPercent(12504, 12504), '100%');
    });

    testWidgets('the milestone note shows and goes away', (tester) async {
      final tens = StreamController<int>.broadcast(), milestones = StreamController<int>.broadcast();
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => Confetti(perfectTens: tens.stream, milestones: milestones.stream, child: child!),
        home: const Scaffold(body: Text('library')),
      ));
      milestones.add(25);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text("You've rated 25% of your library!"), findsOneWidget);
      expect(tester.hasRunningAnimations, isTrue); // the cannons
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('milestone-note')), findsNothing);
      await tens.close();
      await milestones.close();
    });
  });

  group('album progress', () {
    var id = 0;
    List<Track> album(String title, List<double?> ratings) => [
          for (final r in ratings)
            Track(id: ++id, path: '/$id.mp3', title: 'T$id', artist: 'A', album: title, rating: r)
        ];

    test('counts what is still needed for the score', () {
      final a =
          groupAlbums(album('Ten', [8, 7, 9, null, null, null, null, null, null, null]), AlbumSort.title, true).single;
      expect(albumProgress(a), (rated: 3, songs: 10, needed: 3));
      expect(progressTooltip(a), '3 of 10 rated · rate 3 more to reveal the score');
      final none = groupAlbums(album('Blank', [null, null]), AlbumSort.title, true).single;
      expect(albumProgress(none), isNull);
    });

    Widget grid(List<Track> tracks) => MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => Confetti(perfectTens: const Stream.empty(), child: child!),
          home: Scaffold(
            body: AlbumGrid(
              albums: groupAlbums(tracks, AlbumSort.title, true, prior: RatingPrior.of(tracks)),
              selected: const {},
              onSelect: (_) {},
              onPlay: (_) {},
              onContextMenu: (_, __) {},
              sort: AlbumSort.title,
              ascending: true,
              onSort: (_, __) {},
              group: GridGroup.albums,
              coverSize: 150,
              onCoverSize: (_) {},
            ),
          ),
        );

    testWidgets('a ring shows progress, then the score pops in with confetti', (tester) async {
      ArtistPhotos.instance.enabled = false;
      await tester.binding.setSurfaceSize(const Size(560, 260));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final tracks = album('Halfway', [8, 9, null, null]);
      await tester.pumpWidget(grid(tracks));
      expect(find.byKey(const ValueKey('progress-badge')), findsOneWidget);
      expect(find.text('2/4'), findsOneWidget);
      expect(find.byKey(const ValueKey('rating-badge')), findsNothing);

      // Rate one more: more than half, so the score is revealed.
      tracks[2].rating = 7;
      await tester.pumpWidget(grid(tracks));
      await tester.pump();
      expect(find.byKey(const ValueKey('progress-badge')), findsNothing);
      expect(find.byKey(const ValueKey('rating-badge')), findsOneWidget);
      expect(find.byType(ProgressRing), findsOneWidget); // still filling toward every song rated
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  testWidgets('artist and genre tiles have a completion bar', (tester) async {
    ArtistPhotos.instance.enabled = false;
    await tester.binding.setSurfaceSize(const Size(700, 300));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var id = 0;
    final tracks = [
      for (var i = 0; i < 12; i++)
        Track(id: ++id, path: '/$id.mp3', title: 'T$id', artist: 'Bar', album: 'X', genre: 'Rock', rating: i < 3 ? 8 : null),
    ];
    for (final g in [GridGroup.artists, GridGroup.genres]) {
      final albums = groupAlbums(tracks, AlbumSort.artist, true, group: g, prior: RatingPrior.of(tracks));
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AlbumGrid(
            albums: albums,
            selected: const {},
            onSelect: (_) {},
            onPlay: (_) {},
            onContextMenu: (_, __) {},
            sort: AlbumSort.artist,
            ascending: true,
            onSort: (_, __) {},
            group: g,
            coverSize: 150,
            onCoverSize: (_) {},
          ),
        ),
      ));
      expect(find.byKey(const ValueKey('completion-bar')), findsOneWidget);
      expect(tester.takeException(), isNull); // fits in the tile
      expect(completionTooltip(albums.single), '3 of 12 songs rated · 7 more for a score');
    }
  });
}
