// End-to-end check of the Soulseek client against a pretend Soulseek server
// and a pretend person sharing a file, all on this machine: sign in (which
// creates the account), search, and download a file.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/soulseek/client.dart';
import 'package:lemon/soulseek/protocol.dart';
import 'package:lemon/soulseek/shares.dart';

int _ipToWire(String ip) {
  final o = ip.split('.').map(int.parse).toList();
  return (o[0] << 24) | (o[1] << 16) | (o[2] << 8) | o[3];
}

/// Acts like server.slsknet.org: first sign-in with a free name creates the account.
class FakeServer {
  late ServerSocket _socket;
  final Map<String, String> accounts = {};
  final List<String> searches = [];
  int clientListenPort = 0;
  late FakePeer peer;

  int get port => _socket.port;

  Future<void> start() async {
    _socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _socket.listen((s) => _serve(ByteConn(s)));
  }

  Future<void> _serve(ByteConn c) async {
    try {
      while (true) {
        final r = Reader(await c.readMessage());
        switch (r.u32()) {
          case ServerCode.login:
            final user = r.str();
            final pass = r.str();
            final major = r.u32();
            final hash = r.str();
            r.u32();
            expect(major, 177);
            expect(hash, isNotEmpty);
            final existing = accounts.putIfAbsent(user, () => pass);
            if (existing != pass) {
              c.send((Msg()
                    ..boolean(false)
                    ..str('INVALIDPASS'))
                  .frame32(ServerCode.login));
            } else {
              c.send((Msg()
                    ..boolean(true)
                    ..str('Welcome to Soulseek')
                    ..u32(_ipToWire('127.0.0.1'))
                    ..str('')
                    ..boolean(false))
                  .frame32(ServerCode.login));
            }
          case ServerCode.setWaitPort:
            clientListenPort = r.u32();
          case ServerCode.fileSearch:
            final token = r.u32();
            final query = r.str();
            searches.add(query);
            // Someone sharing a match answers by connecting to us directly.
            peer.answerSearch(clientListenPort, token);
          case ServerCode.getPeerAddress:
            final user = r.str();
            c.send((Msg()
                  ..str(user)
                  ..u32(_ipToWire('127.0.0.1'))
                  ..u32(user == peer.name ? peer.port : 0))
                .frame32(ServerCode.getPeerAddress));
        }
      }
    } catch (_) {
      c.close();
    }
  }

  Future<void> stop() => _socket.close();
}

/// Someone on Soulseek sharing one song.
class FakePeer {
  FakePeer(this.data);
  final String name = 'sharer';
  final String path = '@@music\\Lemon Band\\Sour (2026)\\01 Zest.mp3';
  final Uint8List data;
  late ServerSocket _socket;
  int clientListenPort = 0;

  int get port => _socket.port;

  Future<void> start() async {
    _socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _socket.listen((s) => _serve(ByteConn(s)));
  }

  Uint8List _init(String type) => (Msg()
        ..str(name)
        ..str(type)
        ..u32(0))
      .frame8(1);

  Future<void> answerSearch(int listenPort, int token) async {
    clientListenPort = listenPort;
    final c = ByteConn(await Socket.connect(InternetAddress.loopbackIPv4, listenPort));
    c.send(_init('P'));
    c.send(buildSearchResponse(name, token, [SlskFile(path, data.length, bitrate: 320, duration: 200)],
        freeSlot: true, speed: 500000, queue: 0));
    await c.flush();
    // Like a real client, keep listening on this connection: the download
    // request usually comes back on it.
    _serve(c, incoming: false);
  }

  Future<void> _serve(ByteConn c, {bool incoming = true}) async {
    try {
      if (incoming) {
        final init = Reader(await c.readMessage());
        expect(init.u8(), 1); // PeerInit
        init.str();
        expect(init.str(), 'P');
      }
      while (true) {
        final r = Reader(await c.readMessage());
        switch (r.u32()) {
          case PeerCode.queueUpload:
            final wanted = r.str();
            expect(wanted, path);
            const token = 555;
            c.send((Msg()
                  ..u32(1)
                  ..u32(token)
                  ..str(wanted)
                  ..u64(data.length))
                .frame32(PeerCode.transferRequest));
          case PeerCode.transferResponse:
            final token = r.u32();
            if (!r.boolean()) return;
            await _sendFile(token);
        }
      }
    } catch (_) {
      c.close();
    }
  }

  Future<void> _sendFile(int token) async {
    final f = ByteConn(await Socket.connect(InternetAddress.loopbackIPv4, clientListenPort));
    f.send(_init('F'));
    f.send((Msg()..u32(token)).body);
    final offset = await f.readU64(timeout: const Duration(seconds: 5));
    f.send(data.sublist(offset));
    await f.flush();
    await f.done.future.timeout(const Duration(seconds: 5), onTimeout: () {});
    f.close();
  }

  Future<void> stop() => _socket.close();
}

/// Stands in for Lemon's download manager: accepts the file and keeps its bytes.
class Collector implements DownloadHooks {
  Collector(this.expected);
  final int expected;
  final received = Completer<Uint8List>();
  String? path;

  @override
  bool onTransferRequest(String user, int token, String p, int size) {
    path = p;
    return true;
  }

  @override
  Future<void> onFileConnection(String user, int token, ByteConn conn) async {
    conn.send((Msg()..u64(0)).body);
    final out = BytesBuilder();
    while (true) {
      final chunk = await conn.readSome(timeout: const Duration(seconds: 5));
      if (chunk == null) break;
      out.add(chunk);
      if (out.length >= expected) break;
    }
    conn.close();
    received.complete(out.toBytes());
  }

  @override
  void onPlaceInQueue(String user, String path, int place) {}
  @override
  void onUploadDenied(String user, String path, String reason) {}
  @override
  void onUploadFailed(String user, String path) {}
}

Future<void> _until(bool Function() ok) async {
  for (var i = 0; i < 100 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  expect(ok(), isTrue);
}

void main() {
  late FakeServer server;
  late FakePeer peer;
  late SoulseekClient client;
  final song = Uint8List.fromList(List.generate(64 * 1024 + 7, (i) => (i * 31) & 255));

  setUp(() async {
    peer = FakePeer(song);
    await peer.start();
    server = FakeServer()..peer = peer;
    await server.start();
    client = SoulseekClient(ShareIndex())
      ..host = '127.0.0.1'
      ..port = server.port
      ..preferredPort = 42000 + DateTime.now().millisecond * 10;
  });

  tearDown(() async {
    client.disconnect();
    await server.stop();
    await peer.stop();
  });

  test('first sign-in with a free username creates the account', () async {
    await client.connect('lemonhead', 'sour-secret', creating: true);
    expect(client.state, SlskState.connected, reason: client.status);
    expect(client.status, contains('lemonhead'));
    expect(client.motd, 'Welcome to Soulseek');
    expect(server.accounts, {'lemonhead': 'sour-secret'});

    // Signing in again later with the same details works.
    client.disconnect();
    await client.connect('lemonhead', 'sour-secret');
    expect(client.isConnected, isTrue);
  });

  test('a taken username is explained, not called a wrong password', () async {
    server.accounts['lemonhead'] = 'someone-elses';
    await client.connect('lemonhead', 'mine', creating: true);
    expect(client.state, SlskState.failed);
    expect(client.lastRejection, 'INVALIDPASS');
    expect(client.status, contains('already taken'));

    await client.connect('lemonhead', 'mine');
    expect(client.status, contains('Wrong password'));
  });

  test('usernames Soulseek would refuse are caught before signing in', () async {
    expect(SoulseekClient.usernameProblem('lemonhead'), isNull);
    expect(SoulseekClient.usernameProblem(''), isNotNull);
    expect(SoulseekClient.usernameProblem(' lemon'), isNotNull);
    expect(SoulseekClient.usernameProblem('a' * 31), isNotNull);
    expect(SoulseekClient.usernameProblem('café'), isNotNull);
    await client.connect('café', 'x');
    expect(client.state, SlskState.failed);
    expect(server.accounts, isEmpty);
  });

  test('search, then download a song from the person sharing it', () async {
    final hooks = Collector(song.length);
    client.downloads = hooks;
    await client.connect('lemonhead', 'sour-secret', creating: true);
    expect(client.isConnected, isTrue, reason: client.status);
    await _until(() => server.clientListenPort != 0);

    final s = client.search('lemon band sour');
    await _until(() => s.responses.isNotEmpty);
    expect(server.searches, ['lemon band sour']);
    final hit = s.responses.single;
    expect(hit.user, 'sharer');
    expect(hit.files.single.path, peer.path);
    expect(hit.files.single.bitrate, 320);

    await client.requestDownload(hit.user, hit.files.single.path);
    final bytes = await hooks.received.future.timeout(const Duration(seconds: 10));
    expect(hooks.path, peer.path);
    expect(bytes, song);
  });

  test('download from someone we have no connection to yet', () async {
    final hooks = Collector(song.length);
    client.downloads = hooks;
    await client.connect('lemonhead', 'sour-secret');
    await _until(() => server.clientListenPort != 0);
    peer.clientListenPort = server.clientListenPort;
    await client.requestDownload(peer.name, peer.path);
    expect(await hooks.received.future.timeout(const Duration(seconds: 10)), song);
  });
}
