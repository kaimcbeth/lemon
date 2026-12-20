import 'dart:io';

import 'package:flutter/gestures.dart';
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
import 'package:lemon/ui/artist_page.dart';
import 'package:lemon/ui/home.dart';
import 'package:lemon/ui/widgets.dart';
import 'package:lemon/visualizer.dart';

void main() {
  Future<LibraryStore> openApp(WidgetTester tester, String view) async {
    await tester.binding.setSurfaceSize(const Size(1600, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('lemon-scroll');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final lib = LibraryStore();
    await tester.runAsync(lib.open);
    lib.loadDemo(demoTracks());
    lib.setSetting('onboarded', '1');
    lib.setSetting('library_view', view);
    lib.setSetting('album_cover_size', '320');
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

  ScrollPosition songsScroll(WidgetTester tester) => tester
      .state<ScrollableState>(find.descendant(of: find.byType(TrackTable), matching: find.byType(Scrollable)).first)
      .position;

  ScrollPosition gridScroll(WidgetTester tester) => tester
      .state<ScrollableState>(find.descendant(of: find.byType(GridView), matching: find.byType(Scrollable)).first)
      .position;

  /// A turn of the mouse wheel over [f].
  Future<void> wheel(WidgetTester tester, Finder f, double dy) async {
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    pointer.hover(tester.getCenter(f));
    await tester.sendEventToBinding(pointer.scroll(Offset(0, dy)));
    await tester.pumpAndSettle();
  }

  Future<void> doubleClick(WidgetTester tester, Finder f) async {
    await tester.tap(f);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  /// Double-clicks the first album name showing in the song list, then comes back with Escape.
  Future<void> visitAlbumPage(WidgetTester tester) async {
    final names = {for (final t in demoTracks()) t.album};
    final cell = find
        .descendant(of: find.byType(TrackTable), matching: find.byWidgetPredicate((w) => w is Text && names.contains(w.data)))
        .hitTestable()
        .first;
    await doubleClick(tester, cell);
    expect(find.byType(CollectionPage), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(CollectionPage), findsNothing);
  }

  testWidgets('the Tracks list stays where it was after visiting a page and switching views', (tester) async {
    await openApp(tester, 'tracks');
    await wheel(tester, find.byType(TrackTable), 400);
    final offset = songsScroll(tester).pixels;
    expect(offset, greaterThan(100));

    await visitAlbumPage(tester);
    expect(songsScroll(tester).pixels, offset);

    // Over to Albums and back again.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape); // nothing open: harmless
    await tester.tap(find.text('Albums').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tracks').first);
    await tester.pumpAndSettle();
    expect(songsScroll(tester).pixels, offset);
  });

  testWidgets('the Albums grid and its songs stay where they were after visiting a page', (tester) async {
    await openApp(tester, 'albums');
    await wheel(tester, find.byType(AlbumGrid), 150);
    await wheel(tester, find.byType(TrackTable), 300);
    final grid = gridScroll(tester).pixels, songs = songsScroll(tester).pixels;
    expect(grid, greaterThan(50));
    expect(songs, greaterThan(50));

    await visitAlbumPage(tester);
    expect(gridScroll(tester).pixels, grid);
    expect(songsScroll(tester).pixels, songs);
  });
}
