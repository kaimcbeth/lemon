// Talks to Lemon's online service (a Supabase project): accounts, friends and
// the files friends send each other in Lemon Party.
//
// Plain HTTPS calls, no extra packages: Supabase Auth (sign up / sign in),
// its database API (friends, shared files) and its Storage (the files).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Lemon's online service. Empty until it's set up; Lemon Party then says it
/// isn't switched on yet.
const kPartyUrl = String.fromEnvironment('LEMON_PARTY_URL', defaultValue: '');

/// The service's public ("publishable") key. Safe to ship in the app: every
/// table and file is protected by row-level security on the server.
const kPartyKey = String.fromEnvironment('LEMON_PARTY_KEY', defaultValue: '');

/// The Storage bucket that holds shared files.
const kPartyBucket = 'lemon-party';

/// Largest file Lemon Party takes (Supabase's free plan allows 50 MB a file).
const kPartyMaxBytes = 50 * 1024 * 1024;

class PartyException implements Exception {
  PartyException(this.message, {this.status, this.code});
  final String message;
  final int? status;
  final String? code;
  @override
  String toString() => message;
}

/// A signed-in account's tokens.
class PartySession {
  PartySession({required this.accessToken, required this.refreshToken, required this.userId, required this.email, required this.expiresAt});

  final String accessToken;
  final String refreshToken;
  final String userId;
  final String email;

  /// Seconds since the epoch.
  final int expiresAt;

  bool get expiresSoon => DateTime.now().millisecondsSinceEpoch ~/ 1000 > expiresAt - 60;

  factory PartySession.fromAuth(Map<String, dynamic> j) {
    final user = (j['user'] as Map?)?.cast<String, dynamic>() ?? const {};
    final expiresAt = (j['expires_at'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch ~/ 1000 + ((j['expires_in'] as num?)?.toInt() ?? 3600);
    return PartySession(
      accessToken: j['access_token'] as String,
      refreshToken: j['refresh_token'] as String,
      userId: user['id'] as String? ?? '',
      email: user['email'] as String? ?? '',
      expiresAt: expiresAt,
    );
  }

  Map<String, dynamic> toJson() =>
      {'access_token': accessToken, 'refresh_token': refreshToken, 'user': {'id': userId, 'email': email}, 'expires_at': expiresAt};
}

enum FriendStatus { friends, incoming, outgoing }

class PartyFriend {
  PartyFriend(this.id, this.username, this.status);
  final String id;
  final String username;
  final FriendStatus status;
}

/// One file sent from one person to another.
class PartyFile {
  PartyFile({
    required this.id,
    required this.senderId,
    required this.recipientId,
    required this.senderName,
    required this.recipientName,
    required this.name,
    required this.size,
    required this.path,
    required this.message,
    required this.sentAt,
    required this.saved,
  });

  final String id;
  final String senderId, recipientId;
  final String senderName, recipientName;
  final String name;
  final int size;
  final String path;
  final String message;
  final DateTime sentAt;

  /// The friend has saved it.
  final bool saved;

  factory PartyFile.fromJson(Map<String, dynamic> j) => PartyFile(
        id: j['id'] as String,
        senderId: j['sender'] as String,
        recipientId: j['recipient'] as String,
        senderName: (j['from'] as Map?)?['username'] as String? ?? 'someone',
        recipientName: (j['to'] as Map?)?['username'] as String? ?? 'someone',
        name: j['name'] as String,
        size: (j['size'] as num).toInt(),
        path: j['path'] as String,
        message: j['message'] as String? ?? '',
        sentAt: DateTime.parse(j['created_at'] as String).toLocal(),
        saved: j['saved_at'] != null,
      );
}

/// A storage key for [name]: Supabase Storage only takes plain characters.
String storageSafeName(String name) {
  final cleaned = name.replaceAll(RegExp(r'[^A-Za-z0-9._ ()-]'), '_').trim();
  final s = cleaned.replaceAll(RegExp(r'_+'), '_');
  if (s.isEmpty || s == '.' || s == '..') return 'file';
  return s.length > 120 ? s.substring(s.length - 120) : s;
}

/// A username as stored: 3–20 letters, numbers, dots, dashes or underscores.
String? usernameProblem(String u) {
  if (u.length < 3) return 'Usernames need at least 3 characters.';
  if (u.length > 20) return 'Usernames can be at most 20 characters.';
  if (!RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(u)) return 'Use only letters, numbers, dots, dashes and underscores.';
  return null;
}

class PartyApi {
  PartyApi({String url = kPartyUrl, String key = kPartyKey, HttpClient? http})
      : _url = url.endsWith('/') ? url.substring(0, url.length - 1) : url,
        _key = key,
        _http = http ?? HttpClient();

  final String _url;
  final String _key;
  final HttpClient _http;

  bool get configured => _url.isNotEmpty && _key.isNotEmpty;

  PartySession? session;

  /// Called whenever the tokens change (to keep the account signed in).
  void Function(PartySession? s)? onSession;

  // ------------------------------------------------------------------ http

  Future<(int, dynamic)> _send(String method, String path,
      {Object? body, Map<String, String>? headers, bool auth = true}) async {
    if (!configured) throw PartyException("Lemon Party isn't switched on yet.");
    if (auth) await _freshen();
    HttpClientRequest req;
    try {
      req = await _http.openUrl(method, Uri.parse('$_url$path')).timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw PartyException("Couldn't reach Lemon Party. Check your internet connection.");
    } on SocketException {
      throw PartyException("Couldn't reach Lemon Party. Check your internet connection.");
    }
    req.headers.set('apikey', _key);
    req.headers.set('Authorization', 'Bearer ${auth && session != null ? session!.accessToken : _key}');
    headers?.forEach(req.headers.set);
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
    }
    final res = await req.close().timeout(const Duration(seconds: 30));
    final text = await res.transform(utf8.decoder).join();
    dynamic json;
    try {
      json = text.isEmpty ? null : jsonDecode(text);
    } catch (_) {
      json = text;
    }
    if (res.statusCode >= 400) throw _error(res.statusCode, json);
    return (res.statusCode, json);
  }

  PartyException _error(int status, dynamic j) {
    String? code, msg;
    if (j is Map) {
      code = (j['error_code'] ?? j['code'] ?? j['error'])?.toString();
      msg = (j['msg'] ?? j['message'] ?? j['error_description'])?.toString();
    }
    final friendly = switch (code) {
      'invalid_credentials' || 'invalid_grant' => "That email and password don't match an account.",
      'email_not_confirmed' => 'Check your email and tap the link to confirm your account first.',
      'user_already_exists' || 'email_exists' => 'There is already an account with that email. Sign in instead.',
      'weak_password' => 'Pick a longer password (at least 6 characters).',
      'over_email_send_rate_limit' || 'over_request_rate_limit' => 'Too many tries just now. Wait a minute and try again.',
      '23505' => 'That username is taken. Try another.',
      _ => null,
    };
    if (status == 401 && friendly == null && code != null && code.startsWith('PGRST3')) {
      session = null;
      onSession?.call(null);
      return PartyException('You were signed out. Sign in again.', status: status, code: code);
    }
    return PartyException(friendly ?? msg ?? 'Lemon Party had a problem ($status).', status: status, code: code);
  }

  Future<void> _freshen() async {
    final s = session;
    if (s == null || !s.expiresSoon) return;
    try {
      final (_, j) = await _send('POST', '/auth/v1/token?grant_type=refresh_token',
          body: {'refresh_token': s.refreshToken}, auth: false);
      _setSession(PartySession.fromAuth((j as Map).cast<String, dynamic>()));
    } on PartyException catch (e) {
      if (e.status != null && e.status! >= 400 && e.status! < 500) {
        _setSession(null);
        throw PartyException('You were signed out. Sign in again.');
      }
      rethrow;
    }
  }

  void _setSession(PartySession? s) {
    session = s;
    onSession?.call(s);
  }

  // ------------------------------------------------------------------ accounts

  /// Makes an account. Returns true when it's ready to use, false when the
  /// server wants the email confirmed first.
  Future<bool> signUp(String email, String password, String username) async {
    final (_, j) = await _send('POST', '/auth/v1/signup',
        body: {'email': email, 'password': password, 'data': {'lemon_username': username}}, auth: false);
    final m = (j as Map).cast<String, dynamic>();
    if (m['access_token'] != null) {
      _setSession(PartySession.fromAuth(m));
      return true;
    }
    return false;
  }

  Future<void> signIn(String email, String password) async {
    final (_, j) = await _send('POST', '/auth/v1/token?grant_type=password',
        body: {'email': email, 'password': password}, auth: false);
    _setSession(PartySession.fromAuth((j as Map).cast<String, dynamic>()));
  }

  Future<void> signOut() async {
    try {
      if (session != null) await _send('POST', '/auth/v1/logout');
    } catch (_) {
      // Signing out here works even when the server can't be reached.
    }
    _setSession(null);
  }

  Future<void> resetPassword(String email) => _send('POST', '/auth/v1/recover', body: {'email': email}, auth: false);

  /// This account's Lemon username, or null if it hasn't picked one yet.
  Future<String?> myUsername() async {
    final (_, j) = await _send('GET', '/rest/v1/lemon_profiles?select=username&id=eq.${session!.userId}');
    final rows = j as List;
    return rows.isEmpty ? null : rows.first['username'] as String;
  }

  Future<void> setUsername(String username) async {
    await _send('POST', '/rest/v1/lemon_profiles',
        body: {'id': session!.userId, 'username': username},
        headers: {'Prefer': 'resolution=merge-duplicates,return=minimal'});
  }

  // ------------------------------------------------------------------ friends

  Future<List<PartyFriend>> friends() async {
    final (_, j) = await _send('POST', '/rest/v1/rpc/lemon_my_friends', body: const {});
    return [
      for (final r in j as List)
        PartyFriend(r['friend_id'] as String, r['username'] as String,
            FriendStatus.values.firstWhere((s) => s.name == r['status'], orElse: () => FriendStatus.outgoing)),
    ];
  }

  /// Asks [username] to be friends (or says yes, if they already asked).
  /// Returns 'requested', 'friends' or 'already'.
  Future<String> addFriend(String username) async {
    final (_, j) = await _send('POST', '/rest/v1/rpc/lemon_add_friend', body: {'friend_username': username});
    return j as String;
  }

  Future<void> removeFriend(String friendId) =>
      _send('POST', '/rest/v1/rpc/lemon_remove_friend', body: {'friend': friendId});

  // ------------------------------------------------------------------ files

  static const _fileSelect =
      'id,sender,recipient,name,size,path,message,created_at,saved_at,from:lemon_profiles!lemon_party_files_sender_fkey(username),to:lemon_profiles!lemon_party_files_recipient_fkey(username)';

  Future<List<PartyFile>> inbox() async {
    final (_, j) = await _send('GET',
        '/rest/v1/lemon_party_files?select=$_fileSelect&recipient=eq.${session!.userId}&order=created_at.desc&limit=500');
    return [for (final r in j as List) PartyFile.fromJson((r as Map).cast<String, dynamic>())];
  }

  Future<List<PartyFile>> sent() async {
    final (_, j) = await _send('GET',
        '/rest/v1/lemon_party_files?select=$_fileSelect&sender=eq.${session!.userId}&order=created_at.desc&limit=500');
    return [for (final r in j as List) PartyFile.fromJson((r as Map).cast<String, dynamic>())];
  }

  String _objectUrl(String path) => '$_url/storage/v1/object/$kPartyBucket/${path.split('/').map(Uri.encodeComponent).join('/')}';

  /// Uploads [file] once and shares it with every friend in [to].
  Future<void> send(File file, List<String> to, {String message = '', void Function(int sent, int total)? onProgress}) async {
    if (!configured) throw PartyException("Lemon Party isn't switched on yet.");
    final size = await file.length();
    if (size > kPartyMaxBytes) {
      throw PartyException('${p.basename(file.path)} is too big to send (the limit is ${kPartyMaxBytes ~/ (1024 * 1024)} MB).');
    }
    await _freshen();
    final name = p.basename(file.path);
    final path = '${session!.userId}/${DateTime.now().microsecondsSinceEpoch}/${storageSafeName(name)}';
    final req = await _http.postUrl(Uri.parse(_objectUrl(path)));
    req.headers.set('apikey', _key);
    req.headers.set('Authorization', 'Bearer ${session!.accessToken}');
    req.headers.set('x-upsert', 'false');
    req.headers.contentType = ContentType.binary;
    req.contentLength = size;
    var done = 0;
    await req.addStream(file.openRead().map((chunk) {
      done += chunk.length;
      onProgress?.call(done, size);
      return chunk;
    }));
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    if (res.statusCode >= 400) {
      dynamic j;
      try {
        j = jsonDecode(text);
      } catch (_) {}
      if (j is Map && '${j['statusCode']}' == '413') {
        throw PartyException('$name is too big to send.');
      }
      throw _error(res.statusCode, j);
    }
    await _send('POST', '/rest/v1/lemon_party_files',
        body: [
          for (final r in to) {'sender': session!.userId, 'recipient': r, 'name': name, 'size': size, 'path': path, 'message': message},
        ],
        headers: {'Prefer': 'return=minimal'});
  }

  /// Downloads a shared file to [dest].
  Future<void> download(PartyFile f, File dest, {void Function(int got, int total)? onProgress}) async {
    await _freshen();
    final req = await _http.getUrl(Uri.parse(_objectUrl(f.path).replaceFirst('/object/', '/object/authenticated/')));
    req.headers.set('apikey', _key);
    req.headers.set('Authorization', 'Bearer ${session!.accessToken}');
    final res = await req.close();
    if (res.statusCode >= 400) {
      await res.drain<void>();
      throw PartyException(res.statusCode == 400 || res.statusCode == 404
          ? '${f.name} is no longer there. ${f.senderName} may have taken it back.'
          : "Couldn't download ${f.name} (${res.statusCode}).");
    }
    await dest.parent.create(recursive: true);
    final part = File('${dest.path}.part');
    final sink = part.openWrite();
    var got = 0;
    try {
      await for (final chunk in res) {
        got += chunk.length;
        sink.add(chunk);
        onProgress?.call(got, f.size);
      }
      await sink.close();
      await part.rename(dest.path);
    } catch (_) {
      await sink.close();
      if (await part.exists()) await part.delete();
      rethrow;
    }
    await _send('PATCH', '/rest/v1/lemon_party_files?id=eq.${f.id}',
        body: {'saved_at': DateTime.now().toUtc().toIso8601String()}, headers: {'Prefer': 'return=minimal'});
  }

  /// Takes the file out of your list. When the sender does this, the friend
  /// can't download it any more; when nobody has it left, the file is deleted.
  Future<void> remove(PartyFile f) async {
    await _send('DELETE', '/rest/v1/lemon_party_files?id=eq.${f.id}', headers: {'Prefer': 'return=minimal'});
    // The sender deletes the file itself once no friend has it in their list.
    if (f.senderId == session!.userId) {
      final (_, j) = await _send('GET', '/rest/v1/lemon_party_files?select=id&path=eq.${Uri.encodeQueryComponent(f.path)}&limit=1');
      if ((j as List).isEmpty) {
        await _send('DELETE', '/storage/v1/object/$kPartyBucket', body: {'prefixes': [f.path]});
      }
    }
  }
}
