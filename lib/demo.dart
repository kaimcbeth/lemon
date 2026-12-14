// Sample songs shown when Lemon is started with LEMON_DEMO=1 (used for screenshots).
import 'library.dart';

List<Track> demoTracks() {
  const albums = [
    ('Velvet Harbor', 'Night Swimming', 'Indie', 2019),
    ('Velvet Harbor', 'Lanterns', 'Indie', 2022),
    ('The Paper Kites Club', 'Northbound', 'Folk', 2018),
    ('Moss & Ember', 'Slow Fire', 'Electronic', 2021),
    ('Juniper Drive', 'Static Bloom', 'Alternative', 2020),
    ('Cassie Reyes', 'Golden Hour Tapes', 'Pop', 2023),
    ('Low Tide Orchestra', 'Undertow', 'Ambient', 2017),
  ];
  const titles = [
    'Ocean Floor', 'Half Light', 'Paper Planes', 'Glasshouse', 'Run the Tape', 'Satellites',
    'Sunday Static', 'Wildflower', 'Tin Roof', 'Afterglow', 'Copper Sky',
  ];
  const ratings = [9.5, 8.0, 7.5, null, 6.0, 10.0, 8.5, null, 7.0, 5.5, 9.0];
  final out = <Track>[];
  var id = 1;
  for (var a = 0; a < albums.length; a++) {
    final (artist, album, genre, year) = albums[a];
    final count = 7 + (a * 3) % 5;
    for (var n = 1; n <= count; n++) {
      final k = (a * 5 + n) % titles.length;
      out.add(Track(
        id: id,
        path: '/demo/$id.mp3',
        title: titles[k],
        artist: artist,
        album: album,
        genre: genre,
        year: '$year',
        trackNo: n,
        durationMs: 150000 + ((id * 37) % 140) * 1000,
        bitrate: 128,
        rating: ratings[(id * 3) % ratings.length],
        playCount: (id * 7) % 23,
      ));
      id++;
    }
  }
  return out;
}
