import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/demo.dart';
import 'package:lemon/downloads.dart';
import 'package:lemon/library.dart';
import 'package:lemon/player.dart';
import 'package:lemon/soulseek/client.dart';
import 'package:lemon/soulseek/shares.dart';
import 'package:lemon/ui/home.dart';
import 'package:lemon/ui/widgets.dart';
import 'package:lemon/visualizer.dart';

void main() {
  testWidgets('Enter in the Move to Trash prompt moves the song', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('lemon-trash-dialog');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final lib = LibraryStore();
    await tester.runAsync(lib.open);
    lib.loadDemo(demoTracks());
    lib.setSetting('onboarded', '1');
    final client = SoulseekClient(ShareIndex());
    await tester.pumpWidget(MaterialApp(
      home: HomeScreen(
        library: lib,
        player: PlayerController(lib),
        client: client,
        downloads: DownloadManager(client, lib),
        onSharesChanged: () async {},
        analyzer: AudioAnalyzer(),
      ),
    ));
    await tester.pump();

    final before = lib.tracks.length;
    final first = tester.widget<TrackTable>(find.byType(TrackTable)).tracks.first;
    final title = first.title;
    await tester.tap(find.descendant(of: find.byType(TrackTable), matching: find.text(title)).first);
    await tester.pumpAndSettle();

    // Delete asks first; Escape leaves the song alone.
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(lib.tracks.length, before);

    // Enter confirms, like clicking Move to Trash.
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(lib.tracks.any((t) => t.id == first.id), isFalse);
  });
}
