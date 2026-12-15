import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';

void main() {
  var id = 0;
  List<Track> album(String artist, String title, List<double?> ratings) => [
        for (final r in ratings)
          Track(id: ++id, path: '/${id}.mp3', title: 'T$id', artist: artist, album: title, trackNo: id, rating: r)
      ];
  final tracks = [
    ...album('A', 'Good', [8, 8, 9, 9]), // 8.5
    ...album('A', 'Okay', [6, 6, 6, null, 6]), // 6.0
    ...album('B', 'Half', [10, 10, null, null]), // only half rated: none
    ...album('C', 'Single', [10, 10]), // a single: none
  ];

  test('album averages follow the more-than-half and no-singles rule', () {
    final avg = albumAverages(tracks);
    expect(avg[albumKeyOf(tracks.first)], 8.5);
    expect(avg[albumKeyOf(tracks[4])], 6.0);
    expect(avg.length, 2);
  });

  test('songs sort by their album average; albums without one go last', () {
    final avg = albumAverages(tracks);
    final sorted = sortTracks(tracks, SortKey.albumAverage, false, albumAverage: avg);
    expect(sorted.map((t) => t.album).toSet().toList(), ['Good', 'Okay', 'Half', 'Single']);
  });
}
