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
import 'package:lemon/ui/home.dart';
import 'package:lemon/ui/widgets.dart';
import 'package:lemon/visualizer.dart';

/// Remembers what was rated instead of writing files.
class _Store extends LibraryStore {
  final rated = <(Set<int>, double?)>[];

  @override
  Future<int> setRating(List<Track> list, double? rating, {Object? group}) async {
    rated.add(({for (final t in list) t.id}, rating));
    return 0;
  }
}

void main() {
  late _Store lib;

  Future<void> open(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('lemon-shift-rating');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    lib = _Store();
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
  }

  TrackTable table(WidgetTester tester) => tester.widget<TrackTable>(find.byType(TrackTable));
  Finder rating(int row) =>
      find.descendant(of: find.byType(TrackTable), matching: find.byType(DragRating)).at(row);

  /// Clicks row [row] on its left edge, away from the names and the rating.
  Future<void> click(WidgetTester tester, int row, [LogicalKeyboardKey? held]) async {
    if (held != null) await tester.sendKeyDownEvent(held);
    final x = tester.getTopLeft(find.byType(TrackTable)).dx + 10;
    await tester.tapAt(Offset(x, tester.getCenter(rating(row)).dy), kind: PointerDeviceKind.mouse);
    if (held != null) await tester.sendKeyUpEvent(held);
    await tester.pump(const Duration(milliseconds: 500));
  }

  /// Drags the rating on row [row] up by [up] pixels.
  Future<void> drag(WidgetTester tester, int row, {double up = 14}) async {
    final start = tester.getCenter(rating(row));
    final g = await tester.startGesture(start, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 50));
    for (var d = 1.0; d <= up; d++) {
      await g.moveTo(start - Offset(0, d));
      await tester.pump();
    }
    await g.up();
    await tester.pumpAndSettle();
  }

  Set<int> ids(WidgetTester tester, Iterable<int> rows) => {for (final r in rows) table(tester).tracks[r].id};

  const shift = LogicalKeyboardKey.shiftLeft, cmd = LogicalKeyboardKey.metaLeft;

  /// Selects [rows] some way, then Shift-drags the rating on [on]: every one of them is rated and stays selected.
  void check(String how, Future<void> Function(WidgetTester) select, List<int> rows, List<int> on) {
    for (final row in on) {
      testWidgets('Shift-rating row $row rates every song selected by $how', (tester) async {
        await open(tester);
        await select(tester);
        final want = ids(tester, rows);
        expect(table(tester).selected, want);
        await tester.sendKeyDownEvent(shift);
        await drag(tester, row);
        await tester.sendKeyUpEvent(shift);
        expect(lib.rated, hasLength(1));
        expect(lib.rated.single.$1, want);
        expect(table(tester).selected, want);
      });
    }
  }

  check('Shift-click', (t) async {
    await click(t, 1);
    await click(t, 5, shift);
  }, [1, 2, 3, 4, 5], [1, 3, 5]);

  check('Cmd-click', (t) async {
    await click(t, 1);
    await click(t, 3, cmd);
    await click(t, 4, cmd);
  }, [1, 3, 4], [1, 3, 4]);

  testWidgets('Shift-rating works for every song after Cmd+A', (tester) async {
    await open(tester);
    await click(tester, 2);
    await tester.sendKeyDownEvent(cmd);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(cmd);
    await tester.pump();
    final all = {for (final t in table(tester).tracks) t.id};
    expect(table(tester).selected, all);
    await tester.sendKeyDownEvent(shift);
    await drag(tester, 4);
    await tester.sendKeyUpEvent(shift);
    expect(lib.rated.single.$1, all);
  });

  testWidgets('Shift-double-clicking a rating clears every selected song', (tester) async {
    await open(tester);
    await click(tester, 1);
    await click(tester, 5, shift);
    final want = ids(tester, [1, 2, 3, 4, 5]);
    await tester.sendKeyDownEvent(shift);
    await tester.tap(rating(3), kind: PointerDeviceKind.mouse);
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(rating(3), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(shift);
    expect(lib.rated.single.$1, want);
    expect(lib.rated.single.$2, isNull);
  });

  testWidgets('Shift-pressing the rating of a song outside the selection extends the selection to it', (tester) async {
    await open(tester);
    await click(tester, 1);
    await tester.sendKeyDownEvent(shift);
    await drag(tester, 4);
    await tester.sendKeyUpEvent(shift);
    expect(lib.rated.single.$1, ids(tester, [1, 2, 3, 4]));
  });

  testWidgets('without Shift only the dragged song is rated', (tester) async {
    await open(tester);
    await click(tester, 1);
    await click(tester, 5, shift);
    await drag(tester, 3);
    expect(lib.rated.single.$1, ids(tester, [3]));
  });

  for (final row in [2, 3]) {
    testWidgets('dragging the rating of unselected row $row rates it', (tester) async {
      await open(tester);
      await drag(tester, row);
      expect(lib.rated.single.$1, ids(tester, [row]));
    });
  }
}
