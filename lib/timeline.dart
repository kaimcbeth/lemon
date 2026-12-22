// Rating timeline: how your ratings move with release year, so your favourite eras stand out.
import 'library.dart';

/// The release year in a year tag ("1997", "1997-03-14", "03/1997"), or null when there isn't a plausible one.
int? releaseYear(String tag) {
  final m = RegExp(r'(?<!\d)(1[89]\d\d|20\d\d)(?!\d)').firstMatch(tag);
  return m == null ? null : int.parse(m.group(1)!);
}

/// One album on the timeline.
class EraAlbum {
  EraAlbum(this.artist, this.title, this.score, this.tracks);
  final String artist, title;

  /// Null for a single: those aren't ranked (see [isSingle]).
  final double? score;
  final List<Track> tracks;
}

/// One point on the timeline: a year (or a decade, when [span] is 10).
class EraPoint {
  EraPoint(this.start, this.span, this.score, this.average, this.rated, this.albums);

  /// The first year it covers.
  final int start;

  /// 1 for a year, 10 for a decade.
  final int span;

  /// The Bayesian score of its rated songs (see [bayesianScore]): a year with two 10s doesn't beat a year
  /// with forty 9s.
  final double score;

  /// The plain average of its rated songs.
  final double average;

  /// How many of its songs are rated.
  final int rated;

  /// Its albums with a rated song, best first, then its singles.
  final List<EraAlbum> albums;

  String get label => span == 10 ? '${start}s' : '$start';
}

/// Every year (or decade, with [decades]) that has a rated song, oldest first, scored like albums are
/// (pulled toward [prior], the whole library's average).
List<EraPoint> ratingTimeline(Iterable<Track> tracks, RatingPrior prior, {bool decades = false}) {
  final span = decades ? 10 : 1;
  final byEra = <int, List<Track>>{};
  for (final t in tracks) {
    if (t.rating == null) continue;
    final y = releaseYear(t.year);
    if (y == null) continue;
    byEra.putIfAbsent(y - y % span, () => []).add(t);
  }
  // Album scores use every song of the album that was released in that era, rated or not, for playing.
  final allByAlbum = <String, List<Track>>{};
  for (final t in tracks) {
    final y = releaseYear(t.year);
    if (y == null) continue;
    allByAlbum.putIfAbsent('${y - y % span}\u0000${albumKeyOf(t)}', () => []).add(t);
  }
  final singles = singleKeys(tracks);
  final out = <EraPoint>[];
  for (final start in byEra.keys.toList()..sort()) {
    final rated = byEra[start]!;
    final sum = rated.fold(0.0, (a, t) => a + t.rating!);
    final albumSum = <String, double>{}, albumCount = <String, int>{};
    for (final t in rated) {
      final k = albumKeyOf(t);
      albumSum[k] = (albumSum[k] ?? 0) + t.rating!;
      albumCount[k] = (albumCount[k] ?? 0) + 1;
    }
    final albums = [
      for (final k in albumSum.keys)
        () {
          final songs = allByAlbum['$start\u0000$k']!;
          return EraAlbum(songs.first.browseArtist, songs.first.browseAlbum,
              singles.contains(k) ? null : bayesianScore(albumSum[k]!, albumCount[k]!, prior), songs);
        }()
    ]..sort((a, b) => (b.score ?? -1).compareTo(a.score ?? -1));
    out.add(EraPoint(start, span, bayesianScore(sum, rated.length, prior)!, sum / rated.length, rated.length, albums));
  }
  return out;
}

/// The highest-scoring point that has at least [minRated] rated songs (so one lucky song isn't your
/// favourite year), or null.
EraPoint? favouriteEra(List<EraPoint> points, {int minRated = 5}) {
  EraPoint? best;
  for (final p in points) {
    if (p.rated < minRated) continue;
    if (best == null || p.score > best.score) best = p;
  }
  return best;
}
