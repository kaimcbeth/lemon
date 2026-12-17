import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/demo.dart';
import 'package:lemon/library.dart';
import 'package:lemon/media_keys.dart';
import 'package:lemon/player.dart';

void main() {
  testWidgets('the Mac is told what is playing, and nothing once no song is loaded', (tester) async {
    final dir = Directory.systemTemp.createTempSync('lemon-keys');
    addTearDown(() => dir.deleteSync(recursive: true));
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final sent = <Object?>[];
    messenger.setMockMethodCallHandler(const MethodChannel(MediaKeys.channelName), (call) async {
      if (call.method == 'update') sent.add(call.arguments);
      return null;
    });
    final lib = LibraryStore();
    await tester.runAsync(lib.open);
    lib.loadDemo(demoTracks());
    final player = PlayerController(lib);

    final keys = MediaKeys(player)..start(enabled: true);
    await tester.pump();
    expect(sent, [<String, Object?>{}]);

    // Media keys pressed with Lemon in front (Windows) are taken; with nothing
    // loaded they change nothing.
    KeyDownEvent down(LogicalKeyboardKey k) =>
        KeyDownEvent(physicalKey: PhysicalKeyboardKey.mediaPlayPause, logicalKey: k, timeStamp: Duration.zero);
    expect(keys.onKey(down(LogicalKeyboardKey.mediaPlayPause)), isTrue);
    expect(keys.onKey(down(LogicalKeyboardKey.mediaTrackNext)), isTrue);
    expect(keys.onKey(down(LogicalKeyboardKey.space)), isFalse);
    HardwareKeyboard.instance.removeHandler(keys.onKey);

    player.showDemo(lib.tracks, 2);
    await tester.pump();
    final info = sent.last as Map;
    final song = lib.tracks[2];
    expect(info['title'], song.title);
    expect(info['artist'], song.artist);
    expect(info['album'], song.album);
    expect(info['playing'], false);
    expect(info['durationMs'], song.durationMs);

    // Nothing new to say: nothing is sent.
    player.showDemo(lib.tracks, 2);
    await tester.pump();
    expect(sent.length, 2);
  });
}
