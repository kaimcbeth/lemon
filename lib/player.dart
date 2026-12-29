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

/// Plays a queue of tracks and counts plays.
class PlayerController extends ChangeNotifier {
  PlayerController(this.library, {Random? random, AudioPlayer? audio})
      : _random = random ?? Random(),
        _player = audio ?? AudioPlayer() {
    _shuffle = library.getSetting('shuffle') == 'on';
    _loopTrack = library.getSetting('loop_track') == 'on';
    _player.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed) _onCompleted();
      notifyListeners();
    });
  }

  final LibraryStore library;
  final AudioPlayer _player;
  final Random _random;
  List<Track> _queue = [];
  int _index = -1;

  /// The queue in its own order, kept so turning shuffle off puts it back.
  List<Track> _ordered = [];
  bool _shuffle = false;
  bool _loopTrack = false;
  bool _advancing = false;
  String? error;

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

  /// Loop track on: the current song starts again when it ends. Next and Previous still change song.
  bool get loopTrack => _loopTrack;

  void toggleLoopTrack() {
    _loopTrack = !_loopTrack;
    library.setSetting('loop_track', _loopTrack ? 'on' : 'off');
    notifyListeners();
  }

  /// Plays [tracks], starting with the song at [start]. With no [start], begins at
  /// the top, or with a random song when shuffle is on.
  Future<void> playList(List<Track> tracks, [int? start]) async {
    if (tracks.isEmpty) return;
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
      await _playIndex(_loopTrack ? _index : _index + 1);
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
    if (current != null) _playIndex(_index + 1);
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

  void seek(Duration d) => _player.seek(d);

  void playNext(List<Track> tracks) {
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
    if (current == null) {
      playList(tracks, 0);
      return;
    }
    _queue.addAll(tracks);
    _ordered.addAll(tracks);
    notifyListeners();
  }
}
