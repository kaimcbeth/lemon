// Sample songs shown when Lemon is started with LEMON_DEMO=1 (used for screenshots).
import 'downloads.dart';
import 'library.dart';
import 'soulseek/client.dart';
import 'soulseek/protocol.dart';
import 'ui/soulseek_view.dart';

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
        playCount: a == albums.length - 1 ? 0 : (id * 7) % 23, // the newest album hasn't been played yet
        dateAdded: DateTime(2026, 11, 2, 9, 15).add(Duration(days: a * 4, minutes: n * 5)).millisecondsSinceEpoch,
      ));
      id++;
    }
  }
  return out;
}

/// Screenshot mode for the Soulseek screens: a finished search and some downloads.
void showDemoSoulseek(SoulseekClient client, DownloadManager downloads) {
  final s = SearchSession('velvet harbor lanterns', 1);
  const tracks = ['Ocean Floor', 'Half Light', 'Paper Planes', 'Glasshouse', 'Run the Tape', 'Satellites', 'Sunday Static', 'Wildflower', 'Tin Roof', 'Afterglow'];
  List<SlskFile> album(String root, String ext, int? br, int count) => [
        for (var i = 0; i < count; i++)
          SlskFile('$root\\${(i + 1).toString().padLeft(2, '0')} ${tracks[i % tracks.length]}.$ext',
              ext == 'flac' ? 28000000 + i * 911000 : (br ?? 320) * 1000 ~/ 8 * (190 + i * 7),
              bitrate: br, duration: 190 + i * 7),
      ];
  s.add(SearchResponse('nightowl_77', album('@@music\\Velvet Harbor\\2022 - Lanterns', 'flac', null, 10), true, 4200000, 0));
  s.add(SearchResponse('crate_digger', album('Music\\V\\Velvet Harbor - Lanterns (2022) [320]', 'mp3', 320, 10), true, 1900000, 0));
  s.add(SearchResponse('bluemoon', album('share\\Indie\\Velvet Harbor\\Lanterns', 'mp3', 256, 9), false, 800000, 4));
  s.add(SearchResponse('tapehiss', album('mp3\\Velvet Harbor - Lanterns', 'mp3', 192, 10), false, 350000, 12));
  s.add(SearchResponse('frankie_s', album('Downloads\\Velvet Harbor - Lanterns - Single', 'mp3', 320, 2), true, 600000, 0));
  client.showDemo(s);
  final a = groupResults(s);
  downloads.add(a[0].user, a[0].files.take(6).toList(), a[0].name, request: false);
  final states = [DlState.done, DlState.done, DlState.converting, DlState.transferring, DlState.transferring, DlState.queued];
  for (var i = 0; i < downloads.items.length; i++) {
    final it = downloads.items[i]
      ..state = states[i]
      ..received = (downloads.items[i].size * (i == 3 ? 0.64 : 0.21)).round()
      ..place = i == 5 ? 3 : null;
    if (i == 5) it.state = DlState.queued;
  }
  downloads.add('tapehiss', [a.last.files.first], a.last.name, request: false);
  downloads.items.last
    ..state = DlState.failed
    ..error = 'refused by tapehiss';
  downloads.items.add(DownloadItem('YouTube', SlskFile('youtube\\demo', 0), 'Velvet Harbor')
    ..youtubeId = 'demo0000000'
    ..title = 'Velvet Harbor - Half Light'
    ..size = 3900000
    ..received = 3900000
    ..state = DlState.done);
}
