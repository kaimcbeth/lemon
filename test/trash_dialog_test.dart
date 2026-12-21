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
import 'package:lemon/ui/album_grid.dart';
import 'package:lemon/ui/home.dart';
import 'package:lemon/ui/widgets.dart';
import 'package:lemon/visualizer.dart';

void main() {
  Future<LibraryStore> openApp(WidgetTester tester) async {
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
    return lib;
  }

  testWidgets('Enter in the Move to Trash prompt moves the song', (tester) async {
    final lib = await openApp(tester);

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

  testWidgets('Delete with a cover picked moves that album to the Trash', (tester) async {
    final lib = await openApp(tester);
    await tester.tap(find.byKey(const ValueKey('view-albums')));
    await tester.pumpAndSettle();
    final album = tester.widget<AlbumGrid>(find.byType(AlbumGrid)).albums.first;
    final ids = album.tracks.map((t) => t.id).toSet();
    final before = lib.tracks.length;
    await tester.tap(find.byKey(ValueKey(album.key)));
    await tester.pumpAndSettle();
    // The songs below are that album's, and no song is picked: those are what go.
    expect(tester.widget<TrackTable>(find.byType(TrackTable)).tracks.map((t) => t.id).toSet(), ids);

    // Delete asks, naming the album; Escape leaves it alone.
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(find.textContaining('“${album.title}”'), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(lib.tracks.length, before);

    // Ctrl+Delete works the same way off a Mac (where it goes without asking).
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    if (find.byType(AlertDialog).evaluate().isNotEmpty) await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    for (var i = 0; i < 20 && lib.tracks.any((t) => ids.contains(t.id)); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
    }
    expect(find.byType(AlertDialog), findsNothing);
    expect(lib.tracks.where((t) => ids.contains(t.id)), isEmpty);
  });
}
