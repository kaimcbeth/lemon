import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  var id = 0;
  List<Track> album(String artist, String title, List<double?> ratings) => [
        for (final r in ratings)
          Track(id: ++id, path: '/${id}.mp3', title: 'T$id', artist: artist, album: title, trackNo: id, rating: r)
      ];

  test('the Bayesian score pulls short albums toward the library average more than long ones', () {
    const prior = RatingPrior(7.4, 5);
    final ep = bayesianScore(4 * 9, 4, prior)!; // 4 songs averaging 9
    final lp = bayesianScore(12 * 9, 12, prior)!; // 12 songs averaging 9
    expect(ep, closeTo(8.11, 0.01));
    expect(lp, closeTo(8.53, 0.01));
    expect(bayesianScore(0, 0, prior), isNull);
    expect(bayesianScore(36, 4, RatingPrior.none), 9); // no pull: plain average
  });

  test('the prior is the average of every rated song', () {
    final p = RatingPrior.of(album('A', 'X', [6, 8, null]), weight: 3);
    expect(p.mean, 7);
    expect(p.weight, 3);
    expect(RatingPrior.of(album('A', 'Y', [null])).weight, 0); // nothing rated: nothing to pull toward
  });

  test('every library uses the same pull, even one with a value saved by the old slider', () {
    final library = LibraryStore()..openDatabase(sqlite3.openInMemory());
    library.setSetting('score_weight', '0');
    library.tracks.addAll(album('A', 'X', [6, 8]));
    expect(library.ratingPrior.weight, kScoreWeight);
  });

  final tracks = [
    ...album('A', 'Good', [8, 8, 9, 9]), // avg 8.5
    ...album('A', 'Okay', [6, 6, 6, null, 6]), // avg 6.0
    ...album('B', 'Half', [10, 10, null, null]), // only half rated: no score
    ...album('C', 'Unrated', [null, null]),
  ];

  test('albums with more than half their songs rated get a score', () {
    final prior = RatingPrior.of(tracks); // mean 7.8 over 10 songs
    final s = albumScores(tracks, prior);
    expect(s.length, 2);
    expect(s.containsKey(albumKeyOf(tracks[9])), isFalse);
    expect(s[albumKeyOf(tracks.first)], closeTo((34 + kScoreWeight * 7.8) / (4 + kScoreWeight), 1e-9));
    expect(s[albumKeyOf(tracks[4])], closeTo((24 + kScoreWeight * 7.8) / (4 + kScoreWeight), 1e-9)); // 4 of 5 rated is enough
  });

  test('singles are known by their songs or by name', () {
    expect(isSingle('Song', ['Song']), isTrue);
    expect(isSingle('Song - Single', ['A', 'B', 'C', 'D']), isTrue);
    expect(isSingle('Song (Single)', ['A', 'B', 'C', 'D']), isTrue);
    expect(isSingle('Song [single]', ['A', 'B', 'C', 'D']), isTrue);
    expect(isSingle('Every Single', ['A', 'B', 'C', 'D']), isFalse);
    expect(isSingle('The Singles', ['A', 'B', 'C', 'D']), isFalse);
  });

  test('a single with B-sides is still a single; an EP is not', () {
    expect(isSingle('Watch Me Burn', ['Watch Me Burn', 'Disobey']), isTrue);
    expect(isSingle('This / That', ['This', 'That']), isTrue);
    expect(isSingle('Hit', ['Hit (feat. Someone)', 'B-side', 'Hit [Live]']), isTrue);
    expect(isSingle("Don't Stop", ['Don’t Stop', 'B', 'C']), isTrue);
    expect(isSingle('Senpai EP', ['One', 'Two', 'Three']), isFalse);
    expect(isSingle('Hit EP', ['Hit', 'Two', 'Three']), isFalse);
    expect(isSingle('Short (E.P.)', ['One', 'Two']), isFalse);
    expect(isSingle('Three Songs', ['One', 'Two', 'Three']), isFalse);
    expect(isSingle('???', ['!!!', 'Two', 'Three']), isFalse); // nothing left to compare
    expect(isSingle('Hit', ['Hit', 'Two', 'Three', 'Four']), isFalse);
  });

  test('singles get no album score', () {
    final all = [
      ...tracks,
      ...album('D', 'Lone', [10]),
      ...album('D', 'Hit - Single', [10, 9]),
      ...album('D', 'With B-side', [7.5, 8.5]),
    ];
    final s = albumScores(all, RatingPrior.of(all));
    expect(s.keys, {albumKeyOf(tracks[0]), albumKeyOf(tracks[4])});
  });

  test('songs sort by their album score; albums without one go last', () {
    final s = albumScores(tracks, RatingPrior.of(tracks));
    final sorted = sortTracks(tracks, SortKey.albumAverage, false, albumAverage: s);
    expect(sorted.map((t) => t.album).toSet().toList(), ['Good', 'Okay', 'Half', 'Unrated']);
  });
}
