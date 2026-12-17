import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/genres.dart';
import 'package:lemon/library.dart';
import 'package:lemon/musicbrainz.dart';

void main() {
  const official = {
    'metalcore': 'metalcore',
    'deathcore': 'deathcore',
    'progressivemetal': 'progressive metal',
    'hiphop': 'hip hop',
    'postrock': 'post-rock',
    'r&b': 'r&b',
  };

  test('genre names match however they are written, and are filed in title case', () {
    expect(genreKey('Hip-Hop'), genreKey('hip hop'));
    expect(genreKey('Post Rock'), genreKey('post-rock'));
    expect(genreTitle('post-rock'), 'Post-Rock');
    expect(genreTitle('progressive metal'), 'Progressive Metal');
    expect(genreTitle('r&b'), 'R&B');
    expect(genreTitle('uk garage'), 'UK Garage');
  });

  test('Last.fm junk is dropped and only real genres are kept, most used first', () {
    final kept = filterToGenres([
      (name: 'seen live', votes: 100),
      (name: 'Metalcore', votes: 90),
      (name: 'favourites', votes: 80),
      (name: 'Progressive Metal', votes: 60),
      (name: 'australian', votes: 50),
      (name: 'metalcore', votes: 4),
      (name: 'deathcore', votes: 3),
    ], {for (final e in official.entries) e.key: e.value}, minVotes: 5);
    expect(kept.map((v) => v.name), ['metalcore', 'progressive metal']);
  });

  test('genres within 10% of the top one are tied, and Discogs styles settle it', () {
    final ranked = sortVotes([(name: 'deathcore', votes: 3), (name: 'metalcore', votes: 3), (name: 'djent', votes: 1)]);
    expect(contenders(ranked).map((v) => v.name), ['deathcore', 'metalcore']);
    expect(discogsTiebreak(['deathcore', 'metalcore'], ['Metalcore', 'Hardcore'], ['Rock']), 'metalcore');
    expect(discogsTiebreak(['deathcore', 'metalcore'], ['Grindcore'], ['Rock']), isNull);
    // A clear winner isn't a tie.
    expect(contenders(sortVotes([(name: 'a', votes: 100), (name: 'b', votes: 80)])).length, 1);
  });

  test('songs are grouped by album and every song on the album gets the genre', () {
    Track t(int id, String album, {String genre = ''}) =>
        Track(id: id, path: '/$id.mp3', title: 'T$id', artist: 'Northlane', album: album, genre: genre);
    final library = [t(1, 'Node'), t(2, 'Node', genre: 'Metal'), t(3, 'Node'), t(4, 'Mesmer'), t(5, '')];
    final albums = albumsFor([library[0], library[4]], library);
    expect(albums.length, 1);
    expect(albums.single.album, 'Node');
    expect(albums.single.tracks.map((t) => t.id), [1, 2, 3]);
    albums.single.genre = 'Metalcore';
    expect(albums.single.changing.length, 3);
  });

  group('looking genres up', () {
    late HttpServer server;
    late List<String> asked;
    // What each fake service has.
    late List<Map<String, Object>> mbReleaseGenres, mbGroupGenres;
    late List<Map<String, Object>> lastFmAlbumTags;
    late List<String> discogsStyles;

    setUp(() async {
      asked = [];
      mbReleaseGenres = [];
      mbGroupGenres = [];
      lastFmAlbumTags = [];
      discogsStyles = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) {
        final path = req.uri.path;
        asked.add(path);
        Object body = const {};
        if (path == '/mb/genre/all') {
          req.response.write(official.values.join('\n'));
          req.response.close();
          return;
        } else if (path == '/mb/release') {
          body = {
            'releases': [
              {'id': 'rel1', 'title': 'Node', 'score': 100, 'track-count': 3, 'release-group': {'id': 'rg1'}},
            ]
          };
        } else if (path == '/mb/release/rel1') {
          body = {'id': 'rel1', 'genres': mbReleaseGenres, 'release-group': {'id': 'rg1'}};
        } else if (path == '/mb/release-group/rg1') {
          body = {'id': 'rg1', 'genres': mbGroupGenres};
        } else if (path == '/lastfm/') {
          expect(req.uri.queryParameters['api_key'], 'key');
          body = req.uri.queryParameters['method'] == 'album.gettoptags'
              ? {'toptags': {'tag': lastFmAlbumTags}}
              : {'error': 6, 'message': 'not found'};
        } else if (path == '/discogs/database/search') {
          expect(req.headers.value('authorization'), 'Discogs token=tok');
          body = {
            'results': [
              {'title': 'Northlane - Node', 'style': discogsStyles, 'genre': ['Rock']},
            ]
          };
        }
        req.response.write(jsonEncode(body));
        req.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    GenreFetcher fetcher({String lastFm = '', String discogs = ''}) {
      final base = 'http://127.0.0.1:${server.port}';
      return GenreFetcher(
        musicBrainz: MusicBrainz(base: Uri.parse('$base/mb/'), minGap: Duration.zero),
        lastFmKey: lastFm,
        discogsToken: discogs,
        lastFmBase: Uri.parse('$base/lastfm/'),
        discogsBase: Uri.parse('$base/discogs/'),
        discogsGap: Duration.zero,
      );
    }

    AlbumGenre node() => AlbumGenre(artist: 'Northlane', album: 'Node', tracks: [
          for (var i = 1; i <= 3; i++) Track(id: i, path: '/$i.mp3', title: 'T$i', artist: 'Northlane', album: 'Node'),
        ]);

    test('MusicBrainz votes win when the album has them (release and album votes added up)', () async {
      mbGroupGenres = [
        {'name': 'metalcore', 'count': 2},
        {'name': 'progressive metal', 'count': 2},
      ];
      mbReleaseGenres = [
        {'name': 'progressive metal', 'count': 1},
      ];
      lastFmAlbumTags = [
        {'name': 'deathcore', 'count': 100},
      ];
      final a = node();
      await fetcher(lastFm: 'key').fetch(a);
      expect(a.genre, 'Progressive Metal');
      expect(a.source, 'MusicBrainz');
      expect(a.options, ['Progressive Metal', 'Metalcore']);
      expect(asked.where((p) => p.startsWith('/lastfm')), isEmpty, reason: 'Last.fm only fills gaps');
    });

    test('with no MusicBrainz genres, Last.fm fills in, without the junk', () async {
      lastFmAlbumTags = [
        {'name': 'seen live', 'count': 100},
        {'name': 'Hip-Hop', 'count': 70},
        {'name': 'favourites', 'count': 50},
      ];
      final a = node();
      final f = fetcher(lastFm: 'key')..useLibrarySpellings(['Hip-Hop']);
      await f.fetch(a);
      expect(a.genre, 'Hip-Hop', reason: 'the spelling already in the library is kept');
      expect(a.source, 'Last.fm');
    });

    test('Discogs settles a tie at the top', () async {
      mbGroupGenres = [
        {'name': 'deathcore', 'count': 3},
        {'name': 'metalcore', 'count': 3},
      ];
      discogsStyles = ['Metalcore'];
      final a = node();
      await fetcher(discogs: 'tok').fetch(a);
      expect(a.genre, 'Metalcore');
      expect(a.tieBroken, isTrue);
    });

    test('Discogs is the last resort, and nothing found says so', () async {
      discogsStyles = ['Post Rock'];
      final a = node();
      await fetcher(discogs: 'tok').fetch(a);
      expect(a.genre, 'Post-Rock');
      expect(a.source, 'Discogs');

      discogsStyles = [];
      final b = node();
      await fetcher().fetch(b);
      expect(b.genre, isNull);
      expect(b.problem, 'No genre on MusicBrainz');
    });
  });
}
