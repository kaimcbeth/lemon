import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'player.dart';

/// The Mac's play/pause, next and previous keys (and the Now Playing controls in
/// Control Center, AirPods and the Touch Bar).
///
/// macOS sends those keys to whichever app last said it was playing, through its
/// Now Playing centre, never to the app's window as key presses. The Mac side of
/// this lives in MainFlutterWindow.swift (added by tool/patch_platforms.sh): it
/// passes each command here and shows what [nowPlaying] describes.
class MediaKeys {
  MediaKeys(this.player, {MethodChannel? channel}) : _channel = channel ?? const MethodChannel(channelName);

  static const channelName = 'lemon/media_keys';

  final PlayerController player;
  final MethodChannel _channel;
  Map<String, Object?>? _sent;

  /// Starts listening for the keys and keeping Now Playing up to date. Only the
  /// Mac has the other half of this; elsewhere it does nothing.
  void start({bool? enabled}) {
    // Windows sends the keys to the focused window as ordinary key presses.
    HardwareKeyboard.instance.addHandler(onKey);
    if (!(enabled ?? (!kIsWeb && Platform.isMacOS))) return;
    _channel.setMethodCallHandler(handle);
    player.addListener(_update);
    _update();
  }

  /// The media keys when they arrive as key presses (Windows, with Lemon in front).
  bool onKey(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final method = {
      LogicalKeyboardKey.mediaPlayPause: 'togglePlayPause',
      LogicalKeyboardKey.mediaPlay: 'play',
      LogicalKeyboardKey.mediaPause: 'pause',
      LogicalKeyboardKey.mediaTrackNext: 'next',
      LogicalKeyboardKey.mediaTrackPrevious: 'previous',
    }[e.logicalKey];
    if (method == null) return false;
    handle(MethodCall(method));
    return true;
  }

  /// Carries out one command from the Mac.
  Future<void> handle(MethodCall call) async {
    switch (call.method) {
      case 'togglePlayPause':
        player.toggle();
      case 'play':
        if (!player.playing) player.toggle();
      case 'pause':
        if (player.playing) player.toggle();
      case 'next':
        player.next();
      case 'previous':
        player.previous();
      case 'seek':
        final ms = (call.arguments as num?)?.round();
        if (ms != null && player.current != null) player.seek(Duration(milliseconds: ms));
    }
  }

  Future<void> _update() async {
    final info = nowPlaying(player);
    if (mapEquals(info, _sent)) return;
    _sent = info;
    try {
      await _channel.invokeMethod('update', info);
    } on MissingPluginException {
      // A build without the Mac half: the keys just won't reach Lemon.
    } on PlatformException {
      // Ignore: Now Playing is a nicety, playback goes on regardless.
    }
  }
}

/// What the Mac's Now Playing shows for the current song: empty when nothing is
/// loaded, so the keys go back to other apps.
Map<String, Object?> nowPlaying(PlayerController player) {
  final t = player.current;
  if (t == null) return const {};
  return {
    'title': t.title.isNotEmpty ? t.title : t.path.split(RegExp(r'[/\\]')).last,
    'artist': t.artist,
    'album': t.album,
    'durationMs': player.duration.inMilliseconds,
    'positionMs': player.position.inMilliseconds,
    'playing': player.playing,
  };
}
