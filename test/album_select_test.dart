import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/album_grid.dart';

void main() {
  Track t(int id, String album) =>
      Track(id: id, path: '/$id.mp3', title: 'T$id', artist: 'Artist', album: album, trackNo: 1);
  final albums = groupAlbums([t(1, 'Apple'), t(2, 'Moon'), t(3, 'Zebra')], AlbumSort.title, true);

  testWidgets('Cmd-click picks more than one cover, Shift-click a range', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 600));
    var selected = <String>{};
    await tester.pumpWidget(StatefulBuilder(
      builder: (context, setState) => MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: AlbumGrid(
            albums: albums,
            selected: selected,
            onSelect: (s) => setState(() => selected = s),
            onPlay: (_) {},
            onContextMenu: (_, __) {},
            sort: AlbumSort.title,
            ascending: true,
            onSort: (_, __) {},
            group: GridGroup.albums,
            coverSize: 120,
            onCoverSize: (_) {},
          ),
        ),
      ),
    ));
    final apple = albums[0].key, moon = albums[1].key, zebra = albums[2].key;

    await tester.tap(find.text('Apple'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(selected, {apple});

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.text('Zebra'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(selected, {apple, zebra});
    // Cmd-clicking a picked cover lets it go.
    await tester.tap(find.text('Apple'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(selected, {zebra});
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);

    // Shift-click picks every cover from the last one clicked.
    await tester.tap(find.text('Zebra'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(find.text('Moon'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(selected, {moon, zebra});
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);

    // A plain click goes back to one.
    await tester.tap(find.text('Apple'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(selected, {apple});
  });
}
