import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/widgets.dart';

void main() {

  test('no saved layout gives the default columns, all shown', () {
    final l = ColumnLayout.parse(TrackColumns.standard, null);
    expect(l.order, [SortKey.track, SortKey.title, SortKey.artist, SortKey.album, SortKey.genre, SortKey.time,
        SortKey.rating, SortKey.albumAverage, SortKey.plays, SortKey.path]);
    expect(l.hidden, isEmpty);
    expect(ColumnLayout.standard(TrackColumns.albums).serialize(), 'track,title,artist,album,genre,time,plays,rating,added,path');
  });

  test('a saved layout is kept, junk dropped, and missing columns added at the end', () {
    final l = ColumnLayout.parse(TrackColumns.albums, 'rating,bogus,-title,added,genre,title');
    expect(l.order, [SortKey.rating, SortKey.title, SortKey.added, SortKey.genre, SortKey.track, SortKey.artist,
        SortKey.album, SortKey.time, SortKey.plays, SortKey.path]);
    expect(l.hidden, {SortKey.title});
    expect(ColumnLayout.parse(TrackColumns.albums, l.serialize()).serialize(), l.serialize());
  });

  test('moving a column right lands after the target, left lands before', () {
    const l = ColumnLayout([SortKey.track, SortKey.title, SortKey.artist, SortKey.album]);
    expect(l.move(SortKey.track, SortKey.artist).order, [SortKey.title, SortKey.artist, SortKey.track, SortKey.album]);
    expect(l.move(SortKey.album, SortKey.title).order, [SortKey.track, SortKey.album, SortKey.title, SortKey.artist]);
    expect(l.move(SortKey.title, SortKey.title).order, l.order);
  });

  test('hiding and showing columns, never hiding the last one', () {
    const l = ColumnLayout([SortKey.title, SortKey.path]);
    final h = l.toggle(SortKey.path);
    expect(h.visible, [SortKey.title]);
    expect(h.toggle(SortKey.title).visible, [SortKey.title]);
    expect(h.toggle(SortKey.path).visible, [SortKey.title, SortKey.path]);
  });

  test('sorts by file path', () {
    Track t(int id, String path) => Track(id: id, path: path, title: 'T', artist: 'A', album: 'B');
    final sorted = sortTracks([t(1, '/m/b.mp3'), t(2, '/m/A.mp3'), t(3, '/m/c.mp3')], SortKey.path, true);
    expect(sorted.map((e) => e.id), [2, 1, 3]);
  });

  testWidgets('dragging a header onto another reorders the columns', (tester) async {
    ColumnLayout? got;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 900,
          height: 300,
          child: TrackTable(
            tracks: const [],
            current: null,
            playing: false,
            selected: const {},
            sortKey: null,
            ascending: true,
            onSort: (_) {},
            onRowDown: (_, __) {},
            scroll: ScrollController(),
            onRate: (_, __) {},
            onLayout: (o) => got = o,
          ),
        ),
      ),
    ));
    final from = tester.getCenter(find.text('Rating'));
    final to = tester.getCenter(find.text('Title'));
    final g = await tester.startGesture(from);
    await g.moveBy(const Offset(-20, 0));
    await tester.pump();
    await g.moveTo(to);
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(got!.visible, [SortKey.track, SortKey.rating, SortKey.title, SortKey.artist, SortKey.album, SortKey.genre, SortKey.time,
        SortKey.albumAverage, SortKey.plays, SortKey.path]);

    // Tapping a header still sorts.
    SortKey? sorted;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 900,
          height: 300,
          child: TrackTable(
            tracks: const [],
            current: null,
            playing: false,
            selected: const {},
            sortKey: null,
            ascending: true,
            onSort: (k) => sorted = k,
            onRowDown: (_, __) {},
            scroll: ScrollController(),
            onRate: (_, __) {},
            layout: got,
            onLayout: (_) {},
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Artist'));
    await tester.pump();
    expect(sorted, SortKey.artist);
    // And the table shows the new order: Rating now sits left of Title.
    expect(tester.getCenter(find.text('Rating')).dx, lessThan(tester.getCenter(find.text('Title')).dx));
    expect(find.text('File Path'), findsOneWidget);
  });
}
