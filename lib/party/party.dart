// Lemon Party: a Lemon account, friends, and files you send each other.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../library.dart';
import '../tags.dart';
import 'party_api.dart';

/// A file on its way to friends.
class PartySend {
  PartySend(this.name, this.size, this.to);
  final String name;
  final int size;
  final List<String> to;
  int sent = 0;
  String? error;
  bool done = false;
  double get progress => size == 0 ? 1 : sent / size;
}

class LemonParty extends ChangeNotifier {
  LemonParty(this.library, {PartyApi? api}) : api = api ?? PartyApi() {
    this.api.onSession = _saveSession;
  }

  final LibraryStore library;
  final PartyApi api;

  bool get available => api.configured;
  bool get signedIn => api.session != null;
  String? get email => api.session?.email;

  /// Signed in but no username yet (asked for once, then kept).
  bool get needsUsername => signedIn && username == null && !loading;

  String? username;
  bool loading = false;
  String? error;

  List<PartyFriend> friends = const [];
  List<PartyFile> inbox = const [];
  List<PartyFile> sent = const [];
  final List<PartySend> sending = [];

  /// Files being saved right now, by id, with how far along they are (0–1).
  final Map<String, double> saving = {};

  /// Received files not saved yet.
  int get newCount => inbox.where((f) => !f.saved).length;

  List<PartyFriend> get realFriends => friends.where((f) => f.status == FriendStatus.friends).toList();
  int get requestCount => friends.where((f) => f.status == FriendStatus.incoming).length;

  Timer? _poll;

  static const _sessionKey = 'party_session';
  static const _pendingNameKey = 'party_pending_username';

  /// Picks up the saved account, if any. Called once at launch.
  Future<void> start() async {
    if (!available) return;
    final saved = library.getSetting(_sessionKey);
    if (saved == null || saved.isEmpty) return;
    try {
      api.session = PartySession.fromAuth((jsonDecode(saved) as Map).cast<String, dynamic>());
    } catch (_) {
      return;
    }
    notifyListeners();
    await refresh();
  }

  void _saveSession(PartySession? s) {
    library.setSetting(_sessionKey, s == null ? '' : jsonEncode(s.toJson()));
    if (s == null) _signedOut();
  }

  void _signedOut() {
    _poll?.cancel();
    _poll = null;
    username = null;
    friends = const [];
    inbox = sent = const [];
    notifyListeners();
  }

  void _startPolling() {
    _poll ??= Timer.periodic(const Duration(seconds: 45), (_) => refresh(quiet: true));
  }

  Future<T?> _run<T>(Future<T> Function() f, {bool quiet = false}) async {
    if (!quiet) {
      loading = true;
      error = null;
      notifyListeners();
    }
    try {
      return await f();
    } on PartyException catch (e) {
      if (!quiet) error = e.message;
      return null;
    } catch (e) {
      if (!quiet) error = "Couldn't reach Lemon Party. Check your internet connection.";
      return null;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  // ------------------------------------------------------------------ accounts

  /// Returns a message to show when the account needs its email confirmed.
  Future<String?> signUp(String email, String password, String name) async {
    final problem = usernameProblem(name);
    if (problem != null) {
      error = problem;
      notifyListeners();
      return null;
    }
    final ready = await _run(() => api.signUp(email.trim(), password, name));
    if (ready == null) return null;
    library.setSetting(_pendingNameKey, name);
    if (!ready) return 'Almost there. We sent a link to ${email.trim()}. Tap it, then come back and sign in.';
    await _afterSignIn();
    return null;
  }

  Future<void> signIn(String email, String password) async {
    final ok = await _run(() async {
      await api.signIn(email.trim(), password);
      return true;
    });
    if (ok == true) await _afterSignIn();
  }

  Future<void> _afterSignIn() async {
    await _run(() async {
      username = await api.myUsername();
      final pending = library.getSetting(_pendingNameKey);
      if (username == null && pending != null && pending.isNotEmpty) {
        try {
          await api.setUsername(pending);
          username = pending;
        } on PartyException {
          // Taken in the meantime: they'll be asked to pick another.
        }
      }
      library.setSetting(_pendingNameKey, '');
    });
    await refresh();
  }

  Future<void> chooseUsername(String name) async {
    final problem = usernameProblem(name);
    if (problem != null) {
      error = problem;
      notifyListeners();
      return;
    }
    await _run(() async {
      await api.setUsername(name);
      username = name;
    });
    await refresh();
  }

  Future<void> resetPassword(String email) async {
    await _run(() => api.resetPassword(email.trim()));
  }

  Future<void> signOut() async {
    await api.signOut();
  }

  // ------------------------------------------------------------------ friends & files

  Future<void> refresh({bool quiet = false}) async {
    if (!signedIn) return;
    await _run(() async {
      username ??= await api.myUsername();
      if (username == null) return;
      final r = await Future.wait([api.friends(), api.inbox(), api.sent()]);
      friends = r[0] as List<PartyFriend>;
      inbox = r[1] as List<PartyFile>;
      sent = r[2] as List<PartyFile>;
      _startPolling();
    }, quiet: quiet);
  }

  /// Returns what happened, to show the person.
  Future<String?> addFriend(String name) async {
    name = name.trim().replaceFirst(RegExp('^@'), '');
    if (name.isEmpty) return null;
    if (name.toLowerCase() == username?.toLowerCase()) return "That's you!";
    final r = await _run(() => api.addFriend(name));
    if (r == null) return null;
    await refresh(quiet: true);
    return switch (r) {
      'friends' => "You and $name are now friends.",
      'already' => "You and $name are already friends.",
      'not_found' => "There's nobody called $name on Lemon Party.",
      _ => 'Asked $name to be friends.',
    };
  }

  Future<void> acceptFriend(PartyFriend f) async {
    await _run(() => api.addFriend(f.username));
    await refresh(quiet: true);
  }

  Future<void> removeFriend(PartyFriend f) async {
    await _run(() => api.removeFriend(f.id));
    await refresh(quiet: true);
  }

  /// Sends [files] to the friends in [to] (their ids). Returns the problems,
  /// if any, in plain words.
  Future<List<String>> send(List<File> files, List<String> to, {String message = ''}) async {
    final problems = <String>[];
    final jobs = [for (final f in files) PartySend(p.basename(f.path), f.existsSync() ? f.lengthSync() : 0, to)];
    sending.addAll(jobs);
    notifyListeners();
    for (var i = 0; i < files.length; i++) {
      final job = jobs[i];
      try {
        await api.send(files[i], to, message: message, onProgress: (n, _) {
          job.sent = n;
          notifyListeners();
        });
        job.done = true;
      } on PartyException catch (e) {
        job.error = e.message;
        problems.add(e.message);
      } catch (e) {
        job.error = "Couldn't send ${job.name}.";
        problems.add(job.error!);
      }
      notifyListeners();
    }
    sending.removeWhere((j) => j.done);
    await refresh(quiet: true);
    return problems;
  }

  void clearFailedSends() {
    sending.removeWhere((j) => j.error != null);
    notifyListeners();
  }

  bool isMusic(PartyFile f) => kLibraryExtensions.contains(p.extension(f.name).replaceFirst('.', '').toLowerCase());

  /// Saves a received file. Songs go into the music folder ("Lemon Party/<friend>")
  /// and the library; anything else goes to Downloads. Returns where it went.
  Future<String?> save(PartyFile f) async {
    if (saving.containsKey(f.id)) return null;
    final music = library.musicFolder;
    final Directory dir;
    if (isMusic(f) && music != null) {
      dir = Directory(p.join(music, 'Lemon Party', storageSafeName(f.senderName)));
    } else {
      final dl = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
      dir = Directory(p.join(dl.path, 'Lemon Party'));
    }
    final dest = File(freeFileName(p.join(dir.path, p.basename(f.name))));
    saving[f.id] = 0;
    notifyListeners();
    final ok = await _run(() async {
      await api.download(f, dest, onProgress: (got, total) {
        saving[f.id] = total == 0 ? 0 : got / total;
        notifyListeners();
      });
      return true;
    });
    saving.remove(f.id);
    notifyListeners();
    if (ok != true) return null;
    if (isMusic(f) && music != null) await library.importPaths([dest.path]);
    await refresh(quiet: true);
    return dest.path;
  }

  Future<void> remove(PartyFile f) async {
    await _run(() => api.remove(f));
    await refresh(quiet: true);
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }
}

/// A free name next to [path]: "Song.mp3", then "Song 2.mp3", "Song 3.mp3"...
String freeFileName(String path) {
  if (!File(path).existsSync()) return path;
  final dir = p.dirname(path), base = p.basenameWithoutExtension(path), ext = p.extension(path);
  for (var n = 2;; n++) {
    final c = p.join(dir, '$base $n$ext');
    if (!File(c).existsSync()) return c;
  }
}
