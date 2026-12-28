import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'library.dart';

/// Songs dragged out of the window, into Finder or any other app that takes files.
///
/// A drag starts as Lemon's own (onto playlists). When the pointer leaves the window, or goes over
/// another window in front of it, the Mac side (tool/macos/FileDrag.swift) turns it into a real file
/// drag. It keeps passing the pointer on, so the drag inside Lemon carries on too, and coming back to
/// drop on a playlist works as before.
class FileDrag {
  FileDrag({bool? enabled, MethodChannel? channel})
      : _enabled = enabled ?? (!kIsWeb && Platform.isMacOS),
        _channel = channel ?? const MethodChannel(channelName) {
    if (_enabled) _channel.setMethodCallHandler(_handle);
  }

  static const channelName = 'lemon/file_drag';
  static FileDrag instance = FileDrag();

  final bool _enabled;
  final MethodChannel _channel;

  List<Track> Function()? _songs;

  /// True while the songs are out as files. The Mac shows their icons then, so Lemon's label hides.
  final ValueNotifier<bool> active = ValueNotifier(false);
  DateTime _ended = DateTime(0);

  /// Whether files over (or just dropped on) the window are Lemon's own coming back, not music to
  /// add. The drop itself can arrive just after the drag has ended.
  bool get isOwnDrop => active.value || DateTime.now().difference(_ended) < const Duration(seconds: 1);

  /// A drag of [songs] started inside the window. The Mac says when it goes over anything else.
  Future<void> begin(List<Track> Function() songs) async {
    if (!_enabled) return;
    _songs = songs;
    active.value = false;
    await _ask('watch');
  }

  /// The pointer left the window (or went over another one in front of it): the songs go on as files.
  Future<void> _left() async {
    final songs = _songs;
    _songs = null;
    if (songs == null) return;
    final paths = {
      for (final t in songs())
        if (File(t.path).existsSync()) t.path
    }.toList();
    if (paths.isEmpty) return;
    active.value = true;
    if (!await _ask('start', paths)) active.value = false;
  }

  Future<bool> _ask(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<bool>(method, arguments) ?? false;
    } on MissingPluginException {
      return false; // A build without the Mac half: songs can still go on playlists.
    } on PlatformException {
      return false;
    }
  }

  Future<void> _handle(MethodCall call) async {
    switch (call.method) {
      case 'left':
        await _left();
      case 'ended':
        _ended = DateTime.now();
        active.value = false;
    }
  }
}
