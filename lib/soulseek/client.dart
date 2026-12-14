// Soulseek client: logs in, searches, downloads and shares.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../tags.dart';
import 'protocol.dart';
import 'shares.dart';

enum SlskState { disconnected, connecting, connected, failed }

class SearchResponse {
  SearchResponse(this.user, this.files, this.freeSlot, this.speed, this.queue);
  final String user;
  final List<SlskFile> files;
  final bool freeSlot;
  final int speed, queue;
}

class SearchSession extends ChangeNotifier {
  SearchSession(this.query, this.token);
  final String query;
  final int token;
  final DateTime started = DateTime.now();
  final List<SearchResponse> responses = [];
  int get fileCount => responses.fold(0, (a, r) => a + r.files.length);

  void add(SearchResponse r) {
    responses.add(r);
    notifyListeners();
  }
}

/// What the download manager handles on the client's behalf.
abstract class DownloadHooks {
  bool onTransferRequest(String user, int token, String path, int size);
  Future<void> onFileConnection(String user, int token, ByteConn conn);
  void onUploadDenied(String user, String path, String reason);
  void onUploadFailed(String user, String path);
  void onPlaceInQueue(String user, String path, int place);
}

class _Pending {
  _Pending(this.user, this.type, this.completer);
  final String user, type;
  final Completer<ByteConn> completer;
}

class _Upload {
  _Upload(this.user, this.path, this.file);
  final String user, path;
  final SharedFile file;
  bool active = false;
}

class SoulseekClient extends ChangeNotifier {
  SoulseekClient(this.shares);

  static const defaultHost = 'server.slsknet.org';
  static const defaultPort = 2242;
  static const maxUploads = 2;

  /// The Soulseek server. Only changed by tests.
  String host = defaultHost;
  int port = defaultPort;

  /// Why Soulseek doesn't allow [name] as a username, or null if it's fine.
  /// Mirrors the server's own rules so people find out before signing in.
  static String? usernameProblem(String name) {
    if (name.isEmpty) return 'Pick a username.';
    if (name != name.trim()) return 'No spaces at the start or end of the username.';
    if (name.length > 30) return 'Usernames can be at most 30 characters.';
    if (name.runes.any((c) => c < 0x20 || c > 0x7e)) {
      return 'Use plain letters, numbers and punctuation only (no accents or emoji).';
    }
    return null;
  }

  final ShareIndex shares;
  DownloadHooks? downloads;

  SlskState state = SlskState.disconnected;
  String status = 'Not connected';
  String? username;
  String? _password;

  /// The server's reason for refusing the last sign-in (e.g. INVALIDPASS), or null.
  String? lastRejection;

  /// The server's welcome message after signing in.
  String? motd;
  int preferredPort = 2234;
  int listenPort = 0;
  bool _stayConnected = false;
  Timer? _pingTimer, _reconnectTimer;

  ByteConn? _server;
  ServerSocket? _listener;
  ByteConn? _parent;
  int _tokenSeq = Random().nextInt(1 << 24) + 1000;
  final Map<String, ByteConn> _peers = {};
  final Set<ByteConn> _looping = {};
  final Map<String, Future<ByteConn>> _connecting = {};
  final Map<int, _Pending> _pendingIndirect = {};
  final Map<String, List<Completer<(String, int)>>> _addressWaiters = {};
  final Map<int, SearchSession> searches = {};
  final Map<int, Completer<(bool, String)>> _uploadReplies = {};
  final List<_Upload> _uploads = [];
  int _activeUploads = 0;
  int uploadsCompleted = 0;
  int _searchResponsesInFlight = 0;

  int get queuedUploads => _uploads.length;
  int get activeUploads => _activeUploads;
  bool get isConnected => state == SlskState.connected;

  int nextToken() => _tokenSeq++;

  void _setStatus(SlskState s, String text) {
    state = s;
    status = text;
    notifyListeners();
  }

  // ------------------------------------------------------------------ login

  /// Signs in to Soulseek. There is no separate sign-up: if nobody has the
  /// username yet, the server creates the account with this password on the
  /// spot. [creating] only changes the wording of errors (a "wrong password"
  /// for someone making a new account means the name is taken).
  Future<void> connect(String user, String password, {bool creating = false}) async {
    if (state == SlskState.connecting) return;
    disconnect(keepWanted: true);
    username = user.trim();
    _password = password;
    lastRejection = null;
    final problem = usernameProblem(username!) ?? (password.isEmpty ? 'Enter a password.' : null);
    if (problem != null) {
      _stayConnected = false;
      _setStatus(SlskState.failed, problem);
      return;
    }
    _stayConnected = true;
    _setStatus(SlskState.connecting, creating ? 'Creating your Soulseek account…' : 'Connecting to Soulseek…');
    try {
      await _startListener();
      final socket = await Socket.connect(host, port, timeout: const Duration(seconds: 15));
      final c = ByteConn(socket);
      _server = c;
      final checksum = md5.convert(utf8.encode('$username$password')).toString();
      c.send((Msg()
            ..str(username!)
            ..str(password)
            ..u32(177)
            ..str(checksum)
            ..u32(1))
          .frame32(ServerCode.login));
      final Reader reply;
      try {
        reply = Reader(await c.readMessage(timeout: const Duration(seconds: 20)));
      } on TimeoutException {
        // A banned account gets no answer at all.
        throw ProtocolError("the server didn't answer the sign-in");
      }
      if (reply.u32() != ServerCode.login) throw ProtocolError('Unexpected reply from server');
      if (!reply.boolean()) {
        final reason = reply.str();
        final detail = reply.done ? '' : reply.str();
        lastRejection = reason;
        _stayConnected = false;
        c.close();
        _server = null;
        _setStatus(SlskState.failed, loginError(reason, detail: detail, creating: creating));
        return;
      }
      motd = reply.done ? null : reply.str();
      c.send((Msg()..u32(listenPort)).frame32(ServerCode.setWaitPort));
      c.send((Msg()
            ..u32(shares.folderCount)
            ..u32(shares.fileCount))
          .frame32(ServerCode.sharedFoldersFiles));
      c.send((Msg()..boolean(true)).frame32(ServerCode.haveNoParent));
      c.send((Msg()..boolean(false)).frame32(ServerCode.acceptChildren));
      c.send((Msg()..i32(2)).frame32(ServerCode.setStatus));
      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(const Duration(minutes: 2), (_) => _server?.send(Msg().frame32(ServerCode.serverPing)));
      _setStatus(SlskState.connected, creating ? 'Account ready. Connected as $username' : 'Connected as $username');
      _serverLoop(c);
    } catch (e) {
      _server?.close();
      _server = null;
      _setStatus(SlskState.failed, "Couldn't connect to Soulseek: ${_friendly(e)}");
      _scheduleReconnect();
    }
  }

  /// Plain-language text for a refused sign-in.
  static String loginError(String reason, {String detail = '', bool creating = false}) => switch (reason) {
        'INVALIDPASS' => creating
            ? 'That username is already taken. Pick another one.'
            : 'Wrong password for that username. (If this is meant to be a new account, the name is already taken.)',
        'INVALIDUSERNAME' => switch (detail) {
            'Nick too long.' => 'Usernames can be at most 30 characters.',
            'Invalid characters in nick.' => 'Use plain letters, numbers and punctuation only (no accents or emoji).',
            'No leading and trailing spaces allowed in nick.' => 'No spaces at the start or end of the username.',
            'Nick empty.' => 'Pick a username.',
            _ => 'Soulseek doesn\'t allow that username. Try another.',
          },
        'EMPTYPASSWORD' => 'Enter a password.',
        'SVRFULL' => 'The Soulseek server is full. Try again later.',
        'SVRPRIVATE' => 'Soulseek isn\'t accepting new accounts right now. Try again later, or sign in to an existing one.',
        'INVALIDVERSION' => 'The server rejected this app version.',
        _ => 'Sign-in refused ($reason).',
      };

  String _friendly(Object e) {
    if (e is SocketException) return e.osError?.message ?? e.message;
    if (e is TimeoutException) return 'timed out';
    return '$e';
  }

  void disconnect({bool keepWanted = false}) {
    if (!keepWanted) _stayConnected = false;
    _pingTimer?.cancel();
    _reconnectTimer?.cancel();
    _server?.close();
    _server = null;
    _parent?.close();
    _parent = null;
    for (final c in _peers.values.toList()) {
      c.close();
    }
    _peers.clear();
    if (!keepWanted) _setStatus(SlskState.disconnected, 'Not connected');
  }

  void _scheduleReconnect() {
    if (!_stayConnected || username == null || _password == null) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 30), () {
      if (_stayConnected && state != SlskState.connected) connect(username!, _password!);
    });
  }

  /// Tells the server how much we share (after the share list changes).
  void announceShares() {
    _server?.send((Msg()
          ..u32(shares.folderCount)
          ..u32(shares.fileCount))
        .frame32(ServerCode.sharedFoldersFiles));
  }

  Future<void> _startListener() async {
    if (_listener != null) return;
    for (var port = preferredPort; port < preferredPort + 10; port++) {
      try {
        _listener = await ServerSocket.bind(InternetAddress.anyIPv4, port);
        listenPort = port;
        break;
      } catch (_) {}
    }
    _listener?.listen((s) => _handleIncoming(ByteConn(s)), onError: (_) {});
  }

  // ------------------------------------------------------------------ server messages

  Future<void> _serverLoop(ByteConn c) async {
    try {
      while (true) {
        final m = await c.readMessage();
        try {
          _handleServer(Reader(m));
        } catch (e) {
          debugPrint('slsk: bad server message: $e');
        }
      }
    } catch (_) {}
    if (identical(_server, c)) {
      _server = null;
      _pingTimer?.cancel();
      if (state == SlskState.connected) {
        _setStatus(SlskState.failed, 'Lost connection to Soulseek. Reconnecting…');
        _scheduleReconnect();
      }
    }
  }

  void _handleServer(Reader r) {
    final code = r.u32();
    switch (code) {
      case ServerCode.getPeerAddress:
        final user = r.str();
        final ip = r.ip();
        final port = r.u32();
        for (final w in _addressWaiters.remove(user) ?? const <Completer<(String, int)>>[]) {
          if (!w.isCompleted) w.complete((ip, port));
        }
      case ServerCode.connectToPeer:
        final user = r.str();
        final type = r.str();
        final ip = r.ip();
        final port = r.u32();
        final token = r.u32();
        _answerIndirect(user, type, ip, port, token);
      case ServerCode.fileSearch:
        final user = r.str();
        final token = r.u32();
        final term = r.str();
        _respondToSearch(user, token, term);
      case ServerCode.relogged:
        _stayConnected = false;
        _setStatus(SlskState.failed,
            'Signed out: your Soulseek account logged in somewhere else (is SoulseekQt open?).');
        _server?.close();
      case ServerCode.possibleParents:
        final n = r.u32();
        final list = <(String, String, int)>[for (var i = 0; i < n; i++) (r.str(), r.ip(), r.u32())];
        _tryParents(list);
      case ServerCode.embeddedMessage:
        final dcode = r.u8();
        if (dcode == 3) _handleDistribSearch(Reader(r.rest()));
      case ServerCode.resetDistributed:
        _parent?.close();
      case ServerCode.cantConnectToPeer:
        final token = r.u32();
        final pending = _pendingIndirect.remove(token);
        if (pending != null && !pending.completer.isCompleted) {
          pending.completer.completeError(ProtocolError('peer unreachable'));
        }
    }
  }

  Future<(String, int)> _peerAddress(String user) {
    final c = Completer<(String, int)>();
    final list = _addressWaiters[user] ??= [];
    list.add(c);
    if (list.length == 1) _server?.send((Msg()..str(user)).frame32(ServerCode.getPeerAddress));
    return c.future;
  }

  // ------------------------------------------------------------------ peer connections

  Future<void> _handleIncoming(ByteConn c) async {
    try {
      final r = Reader(await c.readMessage(timeout: const Duration(seconds: 30), maxLength: 4096));
      final code = r.u8();
      if (code == 1) {
        final user = r.str();
        final type = r.str();
        c.username = user;
        _attach(user, type, c);
      } else if (code == 0) {
        final token = r.u32();
        final pending = _pendingIndirect.remove(token);
        if (pending == null || pending.completer.isCompleted) {
          c.close();
          return;
        }
        c.username = pending.user;
        pending.completer.complete(c);
      } else {
        c.close();
      }
    } catch (_) {
      c.close();
    }
  }

  void _attach(String user, String type, ByteConn c) {
    switch (type) {
      case 'P':
        _registerPeer(user, c);
      case 'F':
        _handleFileConnection(user, c);
      default:
        c.close();
    }
  }

  Future<void> _answerIndirect(String user, String type, String ip, int port, int token) async {
    if (type == 'D') return;
    try {
      final s = await Socket.connect(ip, port, timeout: const Duration(seconds: 15));
      final c = ByteConn(s)..username = user;
      c.send((Msg()..u32(token)).frame8(0));
      _attach(user, type, c);
    } catch (_) {
      _server?.send((Msg()
            ..u32(token)
            ..str(user))
          .frame32(ServerCode.cantConnectToPeer));
    }
  }

  /// A connection of [type] ('P' or 'F') to [user], direct or via the server.
  Future<ByteConn> connectTo(String user, String type) {
    if (type == 'P') {
      final existing = _peers[user];
      if (existing != null && !existing.closed) return Future.value(existing);
    }
    final key = '$user|$type';
    if (type == 'P' && _connecting.containsKey(key)) return _connecting[key]!;
    final f = _doConnect(user, type);
    if (type == 'P') {
      _connecting[key] = f;
      f.whenComplete(() => _connecting.remove(key)).ignore();
    }
    return f;
  }

  Future<ByteConn> _doConnect(String user, String type) async {
    if (_server == null) throw ProtocolError('not connected to Soulseek');
    final token = nextToken();
    final indirect = Completer<ByteConn>();
    _pendingIndirect[token] = _Pending(user, type, indirect);
    _server?.send((Msg()
          ..u32(token)
          ..str(user)
          ..str(type))
        .frame32(ServerCode.connectToPeer));
    final result = Completer<ByteConn>();
    var failures = 0;
    void failed() {
      if (++failures >= 2 && !result.isCompleted) result.completeError(ProtocolError('$user is unreachable'));
    }

    indirect.future.then((c) {
      if (!result.isCompleted) {
        result.complete(c);
      } else {
        c.close();
      }
    }, onError: (_) => failed());

    () async {
      try {
        final (ip, port) = await _peerAddress(user).timeout(const Duration(seconds: 15));
        if (port == 0 || ip == '0.0.0.0') throw ProtocolError('no address');
        final s = await Socket.connect(ip, port, timeout: const Duration(seconds: 10));
        final c = ByteConn(s)..username = user;
        c.send((Msg()
              ..str(username ?? '')
              ..str(type)
              ..u32(0))
            .frame8(1));
        if (!result.isCompleted) {
          result.complete(c);
        } else {
          c.close();
        }
      } catch (_) {
        failed();
      }
    }();

    try {
      final c = await result.future.timeout(const Duration(seconds: 45));
      if (type == 'P') _registerPeer(user, c);
      return c;
    } finally {
      _pendingIndirect.remove(token);
    }
  }

  void _registerPeer(String user, ByteConn c) {
    _peers[user] = c;
    if (_looping.add(c)) _peerLoop(user, c);
  }

  Future<void> _peerLoop(String user, ByteConn c) async {
    try {
      while (true) {
        final m = await c.readMessage(timeout: const Duration(minutes: 10));
        try {
          await _handlePeer(user, c, Reader(m));
        } catch (e) {
          debugPrint('slsk: bad peer message from $user: $e');
        }
      }
    } catch (_) {
    } finally {
      _looping.remove(c);
      if (identical(_peers[user], c)) _peers.remove(user);
      c.close();
    }
  }

  Future<void> _handlePeer(String user, ByteConn c, Reader r) async {
    final code = r.u32();
    switch (code) {
      case PeerCode.fileSearchResponse:
        final res = parseSearchResponse(Uint8List.fromList(zlib.decode(r.rest())));
        searches[res.token]?.add(SearchResponse(res.user, res.files, res.freeSlot, res.speed, res.queue));
      case PeerCode.transferRequest:
        final direction = r.u32();
        final token = r.u32();
        final path = r.str();
        if (direction == 1) {
          final size = r.remaining >= 8 ? r.u64() : 0;
          final ok = downloads?.onTransferRequest(user, token, path, size) ?? false;
          final m = Msg()
            ..u32(token)
            ..boolean(ok);
          if (!ok) m.str('Cancelled');
          c.send(m.frame32(PeerCode.transferResponse));
        } else {
          // Legacy download request: queue it like QueueUpload.
          c.send((Msg()
                ..u32(token)
                ..boolean(false)
                ..str('Queued'))
              .frame32(PeerCode.transferResponse));
          _queueUpload(user, path, c);
        }
      case PeerCode.transferResponse:
        final token = r.u32();
        final allowed = r.boolean();
        final reason = (!allowed && !r.done) ? r.str() : '';
        _uploadReplies.remove(token)?.complete((allowed, reason));
      case PeerCode.queueUpload:
        _queueUpload(user, r.str(), c);
      case PeerCode.placeInQueueResponse:
        final path = r.str();
        downloads?.onPlaceInQueue(user, path, r.u32());
      case PeerCode.uploadFailed:
        downloads?.onUploadFailed(user, r.str());
      case PeerCode.uploadDenied:
        final path = r.str();
        downloads?.onUploadDenied(user, path, r.done ? '' : r.str());
      case PeerCode.placeInQueueRequest:
        final path = r.str();
        final i = _uploads.indexWhere((u) => u.user == user && u.path == path);
        c.send((Msg()
              ..str(path)
              ..u32(i < 0 ? 0 : i + 1))
            .frame32(PeerCode.placeInQueueResponse));
      case PeerCode.userInfoRequest:
        c.send((Msg()
              ..str('Lemon music player')
              ..boolean(false)
              ..u32(maxUploads)
              ..u32(_uploads.length)
              ..boolean(_activeUploads < maxUploads))
            .frame32(PeerCode.userInfoResponse));
      case PeerCode.sharedFileListRequest:
        c.send(await _shareListMessage());
      case PeerCode.folderContentsRequest:
        final token = r.u32();
        final folder = r.str();
        final m = Msg()
          ..u32(token)
          ..str(folder);
        final folders = shares.byFolder(under: folder);
        final own = shares.byFolder()[folder];
        if (own != null) folders[folder] = own;
        m.u32(folders.length);
        folders.forEach((dir, files) {
          m
            ..str(dir)
            ..u32(files.length);
          for (final f in files) {
            f.toSlsk().write(m, asName: f.virtualPath.split('\\').last);
          }
        });
        c.send((Msg()..raw(zlib.encode(m.body))).frame32(PeerCode.folderContentsResponse));
    }
  }

  Future<Uint8List> _shareListMessage() async {
    final folders = shares.byFolder();
    final m = Msg()..u32(folders.length);
    folders.forEach((dir, files) {
      m
        ..str(dir)
        ..u32(files.length);
      for (final f in files) {
        f.toSlsk().write(m, asName: f.virtualPath.split('\\').last);
      }
    });
    m
      ..u32(0)
      ..u32(0);
    return (Msg()..raw(zlib.encode(m.body))).frame32(PeerCode.sharedFileListResponse);
  }

  // ------------------------------------------------------------------ searching

  /// The most recent search, so the search screen can come back to it.
  SearchSession? lastSearch;

  /// Screenshot mode: pretend to be connected with a finished search.
  void showDemo(SearchSession s) {
    username = 'lemonfan';
    lastSearch = s;
    searches[s.token] = s;
    _setStatus(SlskState.connected, 'Connected as lemonfan');
  }

  SearchSession search(String query) {
    final token = nextToken();
    final s = SearchSession(query, token);
    searches[token] = s;
    lastSearch = s;
    _server?.send((Msg()
          ..u32(token)
          ..str(query))
        .frame32(ServerCode.fileSearch));
    return s;
  }

  void forgetSearch(SearchSession s) => searches.remove(s.token);

  Future<void> _respondToSearch(String user, int token, String term) async {
    if (user == username || shares.fileCount == 0 || _searchResponsesInFlight > 8) return;
    final results = shares.search(term);
    if (results.isEmpty) return;
    _searchResponsesInFlight++;
    try {
      final c = await connectTo(user, 'P');
      c.send(buildSearchResponse(username ?? '', token, [for (final f in results) f.toSlsk()],
          freeSlot: _activeUploads < maxUploads, speed: 1000000, queue: _uploads.length));
    } catch (_) {
    } finally {
      _searchResponsesInFlight--;
    }
  }

  // Distributed network: lets other people's searches reach our shares.
  Future<void> _tryParents(List<(String, String, int)> candidates) async {
    if (_parent != null) return;
    for (final (user, ip, port) in candidates) {
      try {
        final s = await Socket.connect(ip, port, timeout: const Duration(seconds: 8));
        final c = ByteConn(s)..username = user;
        c.send((Msg()
              ..str(username ?? '')
              ..str('D')
              ..u32(0))
            .frame8(1));
        _parent = c;
        _server?.send((Msg()..boolean(false)).frame32(ServerCode.haveNoParent));
        _distribLoop(c);
        return;
      } catch (_) {}
    }
  }

  Future<void> _distribLoop(ByteConn c) async {
    try {
      while (true) {
        final r = Reader(await c.readMessage(timeout: const Duration(minutes: 5)));
        final code = r.u8();
        switch (code) {
          case 3:
            _handleDistribSearch(r);
          case 4:
            _server?.send((Msg()..i32(r.i32() + 1)).frame32(ServerCode.branchLevel));
          case 5:
            _server?.send((Msg()..str(r.str())).frame32(ServerCode.branchRoot));
          case 93:
            if (r.u8() == 3) _handleDistribSearch(Reader(r.rest()));
        }
      }
    } catch (_) {}
    c.close();
    if (identical(_parent, c)) {
      _parent = null;
      _server?.send((Msg()..boolean(true)).frame32(ServerCode.haveNoParent));
    }
  }

  void _handleDistribSearch(Reader r) {
    try {
      r.u32();
      final user = r.str();
      final token = r.u32();
      final term = r.str();
      _respondToSearch(user, token, term);
    } catch (_) {}
  }

  // ------------------------------------------------------------------ downloading

  Future<void> requestDownload(String user, String path) async {
    final c = await connectTo(user, 'P');
    c.send((Msg()..str(path)).frame32(PeerCode.queueUpload));
  }

  Future<void> askPlaceInQueue(String user, String path) async {
    final c = await connectTo(user, 'P');
    c.send((Msg()..str(path)).frame32(PeerCode.placeInQueueRequest));
  }

  Future<void> _handleFileConnection(String user, ByteConn c) async {
    try {
      final token = await c.readU32(timeout: const Duration(seconds: 30));
      final h = downloads;
      if (h == null) {
        c.close();
        return;
      }
      await h.onFileConnection(user, token, c);
    } catch (_) {
      c.close();
    }
  }

  // ------------------------------------------------------------------ uploading (sharing)

  void _queueUpload(String user, String path, ByteConn c) {
    final f = shares.lookup(path);
    if (f == null) {
      c.send((Msg()
            ..str(path)
            ..str('File not shared.'))
          .frame32(PeerCode.uploadDenied));
      return;
    }
    if (_uploads.any((u) => u.user == user && u.path == path)) return;
    if (_uploads.where((u) => u.user == user).length >= 100) {
      c.send((Msg()
            ..str(path)
            ..str('Too many files'))
          .frame32(PeerCode.uploadDenied));
      return;
    }
    _uploads.add(_Upload(user, path, f));
    notifyListeners();
    _pumpUploads();
  }

  void _pumpUploads() {
    while (_activeUploads < maxUploads) {
      final next = _uploads.where((u) => !u.active).firstOrNull;
      if (next == null) return;
      next.active = true;
      _activeUploads++;
      _runUpload(next);
    }
  }

  Future<void> _runUpload(_Upload u) async {
    File? temp;
    try {
      var local = u.file.localPath;
      if (isTaggable(local)) {
        final path = local;
        final hasRating = await Isolate.run(() => readTrackInfo(path)?['rating'] != null);
        if (hasRating) {
          // Your ratings stay private: send a copy without them.
          temp = File(p.join(Directory.systemTemp.path, 'lemon-upload-${nextToken()}${p.extension(local)}'));
          await File(local).copy(temp.path);
          final tp = temp.path;
          await Isolate.run(() => writeRatingAny(tp, null));
          local = temp.path;
        }
      }
      final size = await File(local).length();
      final token = nextToken();
      final reply = Completer<(bool, String)>();
      _uploadReplies[token] = reply;
      final pc = await connectTo(u.user, 'P');
      pc.send((Msg()
            ..u32(1)
            ..u32(token)
            ..str(u.path)
            ..u64(size))
          .frame32(PeerCode.transferRequest));
      final (allowed, _) = await reply.future.timeout(const Duration(minutes: 2));
      if (!allowed) return;
      final fc = await connectTo(u.user, 'F');
      fc.send((Msg()..u32(token)).body);
      final offset = await fc.readU64(timeout: const Duration(minutes: 1));
      final raf = await File(local).open();
      try {
        await raf.setPosition(offset.clamp(0, size));
        while (!fc.closed) {
          final chunk = await raf.read(64 * 1024);
          if (chunk.isEmpty) break;
          fc.send(chunk);
          await fc.flush();
        }
      } finally {
        await raf.close();
      }
      // The downloader closes the connection when it has everything.
      await fc.done.future.timeout(const Duration(minutes: 2), onTimeout: () {});
      fc.close();
      uploadsCompleted++;
    } catch (_) {
      try {
        final pc = await connectTo(u.user, 'P');
        pc.send((Msg()..str(u.path)).frame32(PeerCode.uploadFailed));
      } catch (_) {}
    } finally {
      try {
        if (temp != null && await temp.exists()) await temp.delete();
      } catch (_) {}
      _uploads.remove(u);
      _activeUploads--;
      notifyListeners();
      _pumpUploads();
    }
  }
}
