import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/artist_photos.dart';
import 'package:lemon/library.dart';
import 'package:lemon/timeline.dart';
import 'package:lemon/ui/timeline.dart';

class _Lib extends LibraryStore {
  @override
  String? getSetting(String key) => null;
  @override
  void setSetting(String key, String value) {}
}

void main() {
  var id = 0;
  List<Track> album(String artist, String title, String year, List<double?> ratings) => [
        for (final r in ratings)
          Track(
              id: ++id,
              path: '/$id.mp3',
              title: 'T$id',
              artist: artist,
              album: title,
              year: year,
              trackNo: id,
              rating: r)
      ];

  final tracks = [
    ...album('A', 'Early', '1994', [6, 7, 6, 7, 6]),
    ...album('A', 'Peak', '1997-03-14', [9, 9, 10, 9, 9, null]),
    ...album('B', 'Also 97', '1997', [8, 8]),
    ...album('C', 'Lucky', '2003', [10]),
    ...album('D', 'Undated', '', [10, 10]),
    ...album('E', 'Unrated', '2010', [null, null]),
  ];

  test('reads the year out of common tag formats', () {
    expect(releaseYear('1997'), 1997);
    expect(releaseYear('1997-03-14'), 1997);
    expect(releaseYear('03/2004'), 2004);
    expect(releaseYear(''), isNull);
    expect(releaseYear('12345'), isNull);
  });

  test('one point per year with a rated song, scored like albums', () {
    final prior = RatingPrior.of(tracks, weight: 5);
    final pts = ratingTimeline(tracks, prior);
    expect(pts.map((p) => p.start), [1994, 1997, 2003]); // no undated or unrated years
    final y97 = pts[1];
    expect(y97.rated, 7);
    expect(y97.average, closeTo(62 / 7, 1e-9));
    expect(y97.score, closeTo((62 + 5 * prior.mean) / 12, 1e-9));
    expect(y97.albums.map((a) => a.title), ['Peak', 'Also 97']);
    expect(y97.albums.first.tracks.length, 6); // the unrated song still plays with its album
  });

  test('singles are listed after the ranked albums, without a score', () {
    final all = [...tracks, ...album('F', 'Hit', '1997', [10])];
    final y97 = ratingTimeline(all, RatingPrior.none).firstWhere((p) => p.start == 1997);
    expect(y97.albums.map((a) => a.title), ['Peak', 'Also 97', 'Hit']);
    expect(y97.albums.last.score, isNull);
    expect(y97.rated, 8); // its rating still counts for the year
  });

  test('decades group years together', () {
    final pts = ratingTimeline(tracks, RatingPrior.none, decades: true);
    expect(pts.map((p) => p.label), ['1990s', '2000s']);
    expect(pts.first.rated, 12);
  });

  test('one lucky song is not the favourite year', () {
    final pts = ratingTimeline(tracks, RatingPrior.none);
    expect(pts.last.score, 10); // 2003's single 10
    expect(favouriteEra(pts)!.label, '1997');
  });

  testWidgets('the Timeline page names the favourite era and lists its albums', (tester) async {
    ArtistPhotos.instance.enabled = false;
    await tester.binding.setSurfaceSize(const Size(900, 620));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final lib = _Lib()..tracks.addAll(tracks);
    List<Track>? played;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(body: RatingTimelineView(library: lib, onPlay: (t) => played = t)),
    ));
    final summary = tester.widget<Text>(find.byKey(const ValueKey('timeline-summary'))).data!;
    expect(summary, contains('Favourite decade: 1990s'));
    expect(summary, contains('Best year: 1997'));
    expect(find.text('Peak'), findsNothing); // album names are inside rich text
    expect(find.textContaining('Peak', findRichText: true), findsOneWidget);

    await tester.tap(find.byIcon(Icons.play_arrow).first);
    await tester.pump();
    expect(played!.first.album, 'Peak');

    await tester.tap(find.byKey(const ValueKey('timeline-Decades')));
    await tester.pump();
    expect(find.textContaining('1990s', findRichText: true), findsWidgets);
  });

  testWidgets('an unrated library explains what to do', (tester) async {
    final lib = _Lib()..tracks.addAll(album('X', 'Y', '2001', [null]));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: RatingTimelineView(library: lib, onPlay: (_) {}))));
    expect(find.textContaining('Rate some songs'), findsOneWidget);
  });
}
