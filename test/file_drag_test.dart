import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/file_drag.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/track_drag.dart';

void main() {
  const channel = MethodChannel(FileDrag.channelName);
  late Directory dir;
  late List<Track> tracks;
  late List<MethodCall> calls;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('lemon-drag-');
    tracks = [
      for (var i = 1; i <= 3; i++) Track(id: i, path: '${dir.path}/$i.mp3', title: 'Song $i', artist: 'A', album: 'B'),
    ];
    // Song 3's file is missing.
    for (final t in tracks.take(2)) {
      File(t.path).writeAsStringSync('x');
    }
    calls = [];
  });
  tearDown(() {
    dir.deleteSync(recursive: true);
    FileDrag.instance = FileDrag(enabled: false);
  });

  Future<List<Track>> pump(WidgetTester tester, {bool enabled = true, bool starts = true}) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return starts;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    FileDrag.instance = FileDrag(enabled: enabled);
    final dropped = <Track>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Row(children: [
          DragTarget<TrackDrag>(
            onAcceptWithDetails: (d) => dropped.addAll(d.data.tracks),
            builder: (_, __, ___) => const SizedBox(width: 200, height: 200, child: Text('Playlist')),
          ),
          TrackDraggable(tracks: () => tracks, child: const SizedBox(width: 200, height: 200, child: Text('Album'))),
        ]),
      ),
    ));
    return dropped;
  }

  Future<void> say(WidgetTester tester, String method) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name, channel.codec.encodeMethodCall(MethodCall(method)), (_) {});

  Future<TestGesture> dragOut(WidgetTester tester, {bool enabled = true}) async {
    final g = await tester.startGesture(tester.getCenter(find.text('Album')), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(0, 20));
    await tester.pump();
    expect(calls.map((c) => c.method), enabled ? ['watch'] : isEmpty, reason: 'still inside the window');
    expect(find.byIcon(Icons.music_note), findsOneWidget);
    await g.moveTo(const Offset(-50, 100));
    if (enabled) await say(tester, 'left');
    await tester.pump();
    calls.removeWhere((c) => c.method == 'watch');
    return g;
  }

  testWidgets('leaving the window hands over the files that exist, once', (tester) async {
    final dropped = await pump(tester);
    final g = await dragOut(tester);
    expect(calls, hasLength(1));
    expect(calls.single.method, 'start');
    expect(calls.single.arguments, [tracks[0].path, tracks[1].path]);
    expect(find.byIcon(Icons.music_note), findsNothing, reason: 'the Mac shows the files instead');
    expect(FileDrag.instance.isOwnDrop, isTrue);
    await g.up();
    await say(tester, 'ended');
    await tester.pump();
    expect(FileDrag.instance.active.value, isFalse);
    expect(FileDrag.instance.isOwnDrop, isTrue, reason: 'the drop can arrive a moment later');
    expect(dropped, isEmpty);

    // And again for the next drag.
    calls.clear();
    await (await dragOut(tester)).up();
    expect(calls, hasLength(1));
  });

  testWidgets('coming back to drop on a playlist still works', (tester) async {
    final dropped = await pump(tester);
    final g = await dragOut(tester);
    await g.moveTo(tester.getCenter(find.text('Playlist')));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(dropped, tracks);
  });

  testWidgets('the label comes back when the Mac does not take the drag', (tester) async {
    await pump(tester, starts: false);
    final g = await dragOut(tester);
    expect(find.byIcon(Icons.music_note), findsOneWidget);
    expect(FileDrag.instance.isOwnDrop, isFalse);
    await g.up();
  });

  testWidgets('nothing is handed over elsewhere than on the Mac', (tester) async {
    await pump(tester, enabled: false);
    final g = await dragOut(tester, enabled: false);
    expect(calls, isEmpty);
    await g.up();
  });
}
