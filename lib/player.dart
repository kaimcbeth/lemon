import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import 'library.dart';

/// Plays a queue of tracks and counts plays.
class PlayerController extends ChangeNotifier {
  PlayerController(this.library) {
    _player.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed) _onCompleted();
      notifyListeners();
    });
  }

  final LibraryStore library;
  final AudioPlayer _player = AudioPlayer();
  List<Track> _queue = [];
  int _index = -1;
  bool _advancing = false;
  String? error;

  Track? get current => (_index >= 0 && _index < _queue.length) ? _queue[_index] : null;
  bool get playing => _player.playing && _player.processingState != ProcessingState.completed;
  Stream<Duration> get positionStream => _player.positionStream;
  Duration get position => _player.position;
  Duration get duration =>
      _player.duration ?? Duration(milliseconds: current?.durationMs ?? 0);
  List<Track> get queue => List.unmodifiable(_queue);
  int get index => _index;

  Future<void> playList(List<Track> tracks, int start) async {
    _queue = List.of(tracks);
    await _playIndex(start);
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
      await _playIndex(_index + 1);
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
    notifyListeners();
  }

  void addToQueue(List<Track> tracks) {
    if (current == null) {
      playList(tracks, 0);
      return;
    }
    _queue.addAll(tracks);
    notifyListeners();
  }
}
