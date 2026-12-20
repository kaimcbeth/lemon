import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/playlists.dart';
import 'package:lemon/ui/playlists_ui.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late LibraryStore lib;
  Playlist byName(String n) => lib.playlists.firstWhere((p) => p.name == n);
  List<String> inside(String n) => [for (final p in childPlaylists(byName(n).id, lib.playlists)) p.name];

  setUp(() {
    lib = LibraryStore()..openDatabase(sqlite3.openInMemory());
    lib.loadDemo([]);
    final life = lib.createPlaylist('Soundtrack to Life');
    for (final v in ['Volume 21', 'Volume 26', 'Volume 24', 'Volume 17']) {
      lib.createPlaylist(v, parent: life);
    }
    lib.createPlaylist('Other');
  });

  test('a sub-playlist can be put before or after another', () {
    expect(lib.placePlaylist(byName('Volume 17'), byName('Volume 21')), isTrue);
    expect(inside('Soundtrack to Life'), ['Volume 17', 'Volume 21', 'Volume 26', 'Volume 24']);
    expect(lib.placePlaylist(byName('Volume 17'), byName('Volume 24'), after: true), isTrue);
    expect(inside('Soundtrack to Life'), ['Volume 21', 'Volume 26', 'Volume 24', 'Volume 17']);
    // A top-level playlist can be dropped in among them too.
    expect(lib.placePlaylist(byName('Other'), byName('Volume 26')), isTrue);
    expect(inside('Soundtrack to Life'), ['Volume 21', 'Other', 'Volume 26', 'Volume 24', 'Volume 17']);
    // Not beside a top-level playlist, and never inside itself.
    expect(lib.placePlaylist(byName('Volume 21'), byName('Soundtrack to Life')), isFalse);
    expect(lib.placePlaylist(byName('Soundtrack to Life'), byName('Volume 21')), isFalse);
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 600));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: SizedBox(
          width: 260,
          child: ListenableBuilder(
            listenable: lib,
            builder: (context, _) =>
                PlaylistSidebar(library: lib, selectedId: byName('Volume 21').id, onSelect: (_) {}),
          ),
        ),
      ),
    ));
  }

  Future<void> drag(WidgetTester tester, String from, String to, double dy) async {
    final g = await tester.startGesture(tester.getCenter(find.text(from)), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(0, -12));
    await tester.pump();
    final rect = tester.getRect(find.ancestor(of: find.text(to), matching: find.byType(Container)).first);
    await g.moveTo(Offset(rect.center.dx, rect.center.dy + rect.height * dy));
    await tester.pump();
    await g.moveBy(const Offset(1, 0));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
  }

  testWidgets('dragging a sub-playlist onto the top edge of another puts it above', (tester) async {
    await pump(tester);
    await drag(tester, 'Volume 17', 'Volume 21', -0.4);
    expect(inside('Soundtrack to Life'), ['Volume 17', 'Volume 21', 'Volume 26', 'Volume 24']);
  });

  testWidgets('dragging onto the bottom edge puts it below', (tester) async {
    await pump(tester);
    await drag(tester, 'Volume 21', 'Volume 24', 0.4);
    expect(inside('Soundtrack to Life'), ['Volume 26', 'Volume 24', 'Volume 21', 'Volume 17']);
  });

  testWidgets('dropping on the middle of a sub-playlist still puts it inside', (tester) async {
    await pump(tester);
    await drag(tester, 'Volume 17', 'Volume 26', 0);
    expect(inside('Volume 26'), ['Volume 17']);
  });
}
