import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/widgets.dart';

void main() {

  test('no saved layout gives the default columns, all shown', () {
    final l = ColumnLayout.parse(TrackColumns.standard, null);
    expect(l.order, [SortKey.track, SortKey.title, SortKey.artist, SortKey.album, SortKey.genre, SortKey.year, SortKey.time,
        SortKey.rating, SortKey.albumAverage, SortKey.plays, SortKey.path]);
    expect(l.hidden, isEmpty);
    expect(ColumnLayout.standard(TrackColumns.albums).serialize(), 'track,title,artist,album,genre,year,time,plays,rating,added,path');
  });

  test('a saved layout is kept, junk dropped, and missing columns added at the end', () {
    final l = ColumnLayout.parse(TrackColumns.albums, 'rating,bogus,-title,added,genre,title');
    expect(l.order, [SortKey.rating, SortKey.title, SortKey.added, SortKey.genre, SortKey.year, SortKey.track, SortKey.artist,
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

  test('a layout saved before Year existed gets it next to Genre', () {
    final l = ColumnLayout.parse(TrackColumns.albums, 'track,title,artist,album,genre:90,time,plays,rating,added,path:400');
    expect(l.visible[l.visible.indexOf(SortKey.genre) + 1], SortKey.year);
    expect(l.visible.last, SortKey.path);
    // Hidden or moved afterwards, it stays that way.
    expect(ColumnLayout.parse(TrackColumns.albums, l.toggle(SortKey.year).serialize()).hidden, {SortKey.year});
  });

  test('sorts by year, songs without one last both ways', () {
    Track t(int id, String year) => Track(id: id, path: '/$id.mp3', title: 'T', artist: 'A', album: 'B', year: year);
    final songs = [t(1, ''), t(2, '2010'), t(3, '1997-03-14'), t(4, '03/2003')];
    expect(sortTracks(songs, SortKey.year, true).map((e) => e.id), [3, 4, 2, 1]);
    expect(sortTracks(songs, SortKey.year, false).map((e) => e.id), [2, 4, 3, 1]);
  });

  testWidgets('the Year column shows each song\'s year', (tester) async {
    Track t(int id, String year) => Track(id: id, path: '/$id.mp3', title: 'T', artist: 'A', album: 'B', year: year);
    for (final c in TrackColumns.values) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 780,
            height: 300,
            child: TrackTable(
              columns: c,
              tracks: [t(1, '2010'), t(2, '1997-03-14'), t(3, '')],
              current: null,
              playing: false,
              selected: const {},
              sortKey: SortKey.year,
              ascending: true,
              onSort: (_) {},
              onRowDown: (_, __) {},
              scroll: ScrollController(),
              onRate: (_, __) {},
            ),
          ),
        ),
      ));
      expect(find.text('Year'), findsOneWidget);
      expect(find.text('2010'), findsOneWidget);
      expect(find.text('1997'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  test('dragged widths are kept, clamped, and survive saving', () {
    final l = ColumnLayout.standard(TrackColumns.albums).resize(SortKey.path, 412.4).resize(SortKey.title, 3);
    expect(l.widths, {SortKey.path: 412, SortKey.title: ColumnLayout.minWidth});
    final back = ColumnLayout.parse(TrackColumns.albums, l.serialize());
    expect(back.widths, l.widths);
    expect(back.move(SortKey.path, SortKey.track).widths, l.widths);
    expect(back.toggle(SortKey.genre).widths, l.widths);
    expect(ColumnLayout.parse(TrackColumns.albums, '-genre:abc,path:99999').widths, {SortKey.path: ColumnLayout.maxWidth});
    expect(ColumnLayout.parse(TrackColumns.albums, '-genre:80').hidden, {SortKey.genre});
  });

  testWidgets('dragging a header edge resizes the column; too wide scrolls sideways', (tester) async {
    var layout = ColumnLayout.standard(TrackColumns.standard);
    Widget table() => MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SizedBox(
                width: 1200,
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
                  layout: layout,
                  onLayout: (l) => setState(() => layout = l),
                ),
              ),
            ),
          ),
        );
    await tester.pumpWidget(table());
    Finder cell(String label) => find.ancestor(of: find.text(label), matching: find.byType(Stack)).first;
    final before = tester.getSize(cell('Time')).width;
    final g = await tester.startGesture(tester.getTopRight(cell('Time')) + const Offset(-2, 10));
    await g.moveBy(const Offset(20, 0));
    await tester.pump();
    await g.moveBy(const Offset(40, 0));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(layout.widths[SortKey.time], greaterThan(before + 30));
    expect(tester.getSize(cell('Time')).width, layout.widths[SortKey.time]);
    expect(find.byType(SingleChildScrollView), findsNothing);

    layout = layout.resize(SortKey.path, 1100);
    await tester.pumpWidget(Container());
    await tester.pumpWidget(table());
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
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
    expect(got!.visible, [SortKey.track, SortKey.rating, SortKey.title, SortKey.artist, SortKey.album, SortKey.genre, SortKey.year, SortKey.time,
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
