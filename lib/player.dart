import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import 'library.dart';

/// [tracks] in a random order that starts with the song at [first].
List<T> shuffledFrom<T>(List<T> tracks, int first, Random random) {
  final rest = [
    for (var i = 0; i < tracks.length; i++)
      if (i != first) tracks[i]
  ]..shuffle(random);
  return [tracks[first], ...rest];
}

/// [queue] with everything after [index] mixed up; what's played and the current song stay put.
List<T> shuffleAfter<T>(List<T> queue, int index, Random random) =>
    [...queue.sublist(0, index + 1), ...queue.sublist(index + 1)..shuffle(random)];

/// The songs in [tracks] that have no rating yet, in a random order, leaving out [skip].
List<Track> unratedRadioOrder(Iterable<Track> tracks, Random random, {Track? skip}) =>
    [for (final t in tracks) if (t.rating == null && t.id != skip?.id) t]..shuffle(random);

/// The first place after [from] in [queue] holding a song that still has no rating, or -1.
int nextUnratedIndex(List<Track> queue, int from) {
  for (var i = from + 1; i < queue.length; i++) {
    if (queue[i].rating == null) return i;
  }
  return -1;
}

/// Plays a queue of tracks and counts plays.
class PlayerController extends ChangeNotifier {
  PlayerController(this.library, {Random? random}) : _random = random ?? Random() {
    _shuffle = library.getSetting('shuffle') == 'on';
    _player.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed) _onCompleted();
      notifyListeners();
    });
  }

  final LibraryStore library;
  final AudioPlayer _player = AudioPlayer();
  final Random _random;
  List<Track> _queue = [];
  int _index = -1;

  /// The queue in its own order, kept so turning shuffle off puts it back.
  List<Track> _ordered = [];
  bool _shuffle = false;
  bool _advancing = false;
  bool _radio = false;
  String? error;

  /// Unrated radio: plays only songs with no rating yet, in a random order. Songs that get
  /// rated before their turn are passed over, and when the list runs out it starts again
  /// with whatever is still unrated.
  bool get radio => _radio;

  Track? get current => (_index >= 0 && _index < _queue.length) ? _queue[_index] : null;
  bool get playing => _player.playing && _player.processingState != ProcessingState.completed;
  Stream<Duration> get positionStream => _player.positionStream;
  Duration get position => _player.position;
  Duration get duration => _player.duration ?? Duration(milliseconds: current?.durationMs ?? 0);
  List<Track> get queue => List.unmodifiable(_queue);
  int get index => _index;

  /// Shuffle on: songs play in a random order (each once) until the list runs out.
  bool get shuffle => _shuffle;

  set shuffle(bool on) {
    if (on == _shuffle) return;
    _shuffle = on;
    library.setSetting('shuffle', on ? 'on' : 'off');
    final c = current;
    if (on) {
      // Keep what has played and the current song; mix up what's still to come.
      _queue = shuffleAfter(_queue, _index, _random);
    } else {
      // Back to the list's own order, carrying on after the current song.
      final at = c == null ? -1 : _ordered.indexOf(c);
      if (at >= 0) {
        _queue = List.of(_ordered);
        _index = at;
      }
    }
    notifyListeners();
  }

  void toggleShuffle() => shuffle = !shuffle;

  /// Plays [tracks], starting with the song at [start]. With no [start], begins at
  /// the top, or with a random song when shuffle is on.
  Future<void> playList(List<Track> tracks, [int? start]) async {
    if (tracks.isEmpty) return;
    _radio = false;
    _ordered = List.of(tracks);
    if (!_shuffle) {
      _queue = List.of(tracks);
      await _playIndex(start ?? 0);
      return;
    }
    _queue = shuffledFrom(tracks, start ?? _random.nextInt(tracks.length), _random);
    await _playIndex(0);
  }

  /// Plays [tracks] in a random order, turning shuffle on.
  Future<void> playShuffled(List<Track> tracks) {
    if (!_shuffle) {
      _shuffle = true;
      library.setSetting('shuffle', 'on');
    }
    return playList(tracks);
  }

  /// Starts unrated radio. Returns false when every song already has a rating.
  Future<bool> playUnratedRadio() async {
    final order = unratedRadioOrder(library.tracks, _random);
    if (order.isEmpty) return false;
    _radio = true;
    _queue = order;
    _ordered = List.of(order);
    await _playIndex(0);
    return true;
  }

  /// Leaves unrated radio; the current song keeps playing.
  void stopRadio() {
    if (!_radio) return;
    _radio = false;
    notifyListeners();
  }

  /// Where to go after the current song: the next song, or in radio the next one still unrated.
  Future<void> _advance() async {
    if (!_radio) return _playIndex(_index + 1);
    var i = nextUnratedIndex(_queue, _index);
    if (i < 0) {
      // Round again with what's still unrated (songs skipped earlier come back).
      final more = unratedRadioOrder(library.tracks, _random, skip: current);
      if (more.isEmpty) {
        _radio = false;
        return _playIndex(-1);
      }
      _queue = [..._queue.sublist(0, _index + 1), ...more];
      _ordered = List.of(_queue);
      i = _index + 1;
    }
    return _playIndex(i);
  }

  Future<void> _playIndex(int i) async {
    if (i < 0 || i >= _queue.length) {
      _index = -1;
      await _player.stop();
      notifyListeners();
      return;
    }
    _index = i;
    error = null;
    notifyListeners();
    try {
      await _player.setFilePath(_queue[i].path);
      unawaited(_player.play());
    } catch (e) {
      error = 'Could not play ${_queue[i].title}: $e';
      notifyListeners();
    }
  }

  Future<void> _onCompleted() async {
    if (_advancing) return;
    _advancing = true;
    try {
      final t = current;
      if (t != null) library.recordPlay(t);
      await _advance();
    } finally {
      _advancing = false;
    }
  }

  void toggle() {
    if (current == null) return;
    if (_player.playing) {
      _player.pause();
    } else {
      unawaited(_player.play());
    }
  }

  void next() {
    if (current != null) _advance();
  }

  void previous() {
    if (current == null) return;
    if (_player.position > const Duration(seconds: 3) || _index == 0) {
      _player.seek(Duration.zero);
    } else {
      _playIndex(_index - 1);
    }
  }

  /// Shows a song as current without loading audio (for screenshots).
  void showDemo(List<Track> tracks, int index) {
    _queue = List.of(tracks);
    _ordered = List.of(tracks);
    _index = index;
    notifyListeners();
  }

  /// Shows unrated radio as on without loading audio (for screenshots and tests).
  void showRadioDemo(List<Track> tracks, int index) {
    showDemo(tracks, index);
    _radio = true;
    notifyListeners();
  }

  void seek(Duration d) => _player.seek(d);

  void playNext(List<Track> tracks) {
    _radio = false; // picking songs by hand ends the radio
    if (current == null) {
      playList(tracks, 0);
      return;
    }
    _queue.insertAll(_index + 1, tracks);
    final at = _ordered.indexOf(current!);
    _ordered.insertAll(at < 0 ? _ordered.length : at + 1, tracks);
    notifyListeners();
  }

  void addToQueue(List<Track> tracks) {
    _radio = false; // picking songs by hand ends the radio
    if (current == null) {
      playList(tracks, 0);
      return;
    }
    _queue.addAll(tracks);
    _ordered.addAll(tracks);
    notifyListeners();
  }
}
