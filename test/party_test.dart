import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/party/party_api.dart';
import 'package:lemon/ui/party_view.dart';

/// A tiny stand-in for the Supabase project: records requests, answers with canned replies.
class FakeServer {
  late HttpServer server;
  final requests = <(String, String, Object?, Map<String, String>)>[];
  final stored = <String, List<int>>{};
  String get url => 'http://127.0.0.1:${server.port}';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final bytes = await req.fold<List<int>>([], (a, b) => a..addAll(b));
      final path = req.uri.path;
      final headers = {'auth': req.headers.value('authorization') ?? '', 'apikey': req.headers.value('apikey') ?? ''};
      Object? body;
      if (path.startsWith('/storage/v1/object/lemon-party/') && req.method == 'POST') {
        stored[Uri.decodeComponent(path.substring('/storage/v1/object/lemon-party/'.length))] = bytes;
        body = bytes.length;
      } else if (bytes.isNotEmpty) {
        body = jsonDecode(utf8.decode(bytes));
      }
      requests.add((req.method, req.uri.toString(), body, headers));
      final res = req.response;
      void json(Object o, [int status = 200]) {
        res.statusCode = status;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(o));
      }

      final session = {
        'access_token': 'tok',
        'refresh_token': 'ref',
        'expires_in': 3600,
        'user': {'id': 'u1', 'email': 'kai@example.com'},
      };
      switch (path) {
        case '/auth/v1/signup':
          json((body as Map)['email'] == 'confirm@example.com' ? {'id': 'u2'} : session);
        case '/auth/v1/token':
          if ((body as Map)['password'] == 'wrong') {
            json({'error_code': 'invalid_credentials', 'msg': 'Invalid login credentials'}, 400);
          } else {
            json(session);
          }
        case '/rest/v1/rpc/lemon_my_friends':
          json([
            {'friend_id': 'u3', 'username': 'sam', 'status': 'friends'},
            {'friend_id': 'u4', 'username': 'alex', 'status': 'incoming'},
          ]);
        case '/rest/v1/rpc/lemon_add_friend':
          json('requested');
        case '/rest/v1/lemon_profiles':
          if (req.method == 'GET') {
            json([{'username': 'kai'}]);
          } else {
            json({'code': '23505', 'message': 'duplicate key'}, 409);
          }
        case '/rest/v1/lemon_party_files':
          if (req.method == 'GET') {
            json([
              {
                'id': 'f1',
                'sender': 'u3',
                'recipient': 'u1',
                'name': 'Song (live).mp3',
                'size': 3,
                'path': 'u3/1/Song (live).mp3',
                'message': 'listen!',
                'created_at': '2026-12-16T05:00:00Z',
                'saved_at': null,
                'from': {'username': 'sam'},
                'to': {'username': 'kai'},
              }
            ]);
          } else {
            res.statusCode = 201;
          }
        default:
          if (req.method == 'POST' && path.startsWith('/storage/v1/object/lemon-party/')) {
            json({'Key': path});
          } else if (path.startsWith('/storage/v1/object/authenticated/lemon-party/')) {
            res.add([1, 2, 3]);
          } else {
            json({'message': 'not found'}, 404);
          }
      }
      await res.close();
    });
  }
}

void main() {
  late FakeServer fake;
  setUp(() async {
    fake = FakeServer();
    await fake.start();
  });
  tearDown(() => fake.server.close(force: true));

  test('not configured until a server is set', () {
    expect(PartyApi(url: '', key: '').configured, isFalse);
    expect(PartyApi(url: 'https://x.supabase.co', key: 'k').configured, isTrue);
  });

  test('usernames and storage names', () {
    expect(usernameProblem('ab'), isNotNull);
    expect(usernameProblem('kai mc'), isNotNull);
    expect(usernameProblem('kai.mc_beth-1'), isNull);
    expect(storageSafeName('Björk – Jóga (live).mp3'), 'Bj_rk _ J_ga (live).mp3');
    expect(storageSafeName('..'), 'file');
  });

  test('sign up, sign in and plain-language errors', () async {
    final api = PartyApi(url: fake.url, key: 'pub');
    PartySession? saved;
    api.onSession = (s) => saved = s;
    expect(await api.signUp('kai@example.com', 'secret1', 'kai'), isTrue);
    expect(saved?.userId, 'u1');
    expect(fake.requests.last.$3, {
      'email': 'kai@example.com',
      'password': 'secret1',
      'data': {'lemon_username': 'kai'}
    });
    expect(await api.signUp('confirm@example.com', 'secret1', 'kai'), isFalse);

    await expectLater(api.signIn('kai@example.com', 'wrong'),
        throwsA(isA<PartyException>().having((e) => e.message, 'message', contains("don't match"))));
    await api.signIn('kai@example.com', 'right');
    expect(api.session!.accessToken, 'tok');
    await expectLater(api.setUsername('taken'),
        throwsA(isA<PartyException>().having((e) => e.message, 'message', contains('taken'))));
  });

  test('friends, sending and saving files', () async {
    final api = PartyApi(url: fake.url, key: 'pub');
    await api.signIn('kai@example.com', 'right');
    final friends = await api.friends();
    expect(friends.map((f) => (f.username, f.status)), [('sam', FriendStatus.friends), ('alex', FriendStatus.incoming)]);
    expect(await api.addFriend('jo'), 'requested');

    final dir = await Directory.systemTemp.createTemp('party');
    final f = File('${dir.path}/My Song.mp3')..writeAsBytesSync([9, 9, 9, 9]);
    await api.send(f, ['u3', 'u5'], message: 'hi');
    final upload = fake.stored.entries.single;
    expect(upload.key, startsWith('u1/'));
    expect(upload.key, endsWith('/My Song.mp3'));
    expect(upload.value, [9, 9, 9, 9]);
    final rows = fake.requests.last.$3 as List;
    expect(rows.map((r) => r['recipient']), ['u3', 'u5']);
    expect(rows.first['path'], upload.key);
    expect(fake.requests.last.$4['auth'], 'Bearer tok');

    final inbox = await api.inbox();
    expect(inbox.single.senderName, 'sam');
    expect(inbox.single.saved, isFalse);
    final dest = File('${dir.path}/out/Song (live).mp3');
    await api.download(inbox.single, dest);
    expect(dest.readAsBytesSync(), [1, 2, 3]);
    expect(fake.requests.last.$1, 'PATCH');
    await dir.delete(recursive: true);
  });

  test('refuses files over the size limit before uploading', () async {
    final api = PartyApi(url: fake.url, key: 'pub');
    await api.signIn('kai@example.com', 'right');
    final dir = await Directory.systemTemp.createTemp('party');
    final f = File('${dir.path}/big.wav');
    final raf = f.openSync(mode: FileMode.write)..truncateSync(kPartyMaxBytes + 1);
    raf.closeSync();
    await expectLater(api.send(f, ['u3']), throwsA(isA<PartyException>()));
    expect(fake.stored, isEmpty);
    await dir.delete(recursive: true);
  });

  test('file sizes read plainly', () {
    expect(formatBytes(1536), '2 KB');
    expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
  });
}
