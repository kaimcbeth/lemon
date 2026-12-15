import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/widgets.dart';

void main() {

  test('no saved order gives the default order', () {
    expect(parseColumnOrder(TrackColumns.standard, null),
        [SortKey.track, SortKey.title, SortKey.artist, SortKey.album, SortKey.genre, SortKey.time, SortKey.rating, SortKey.plays]);
    expect(defaultColumnOrder(TrackColumns.albums), 'track,title,artist,album,time,plays,rating,added');
  });

  test('a saved order is kept, junk dropped, and missing columns added at the end', () {
    final order = parseColumnOrder(TrackColumns.albums, 'rating,bogus,title,added,genre,title');
    expect(order, [SortKey.rating, SortKey.title, SortKey.added, SortKey.track, SortKey.artist, SortKey.album, SortKey.time, SortKey.plays]);
  });

  test('moving a column right lands after the target, left lands before', () {
    final order = [SortKey.track, SortKey.title, SortKey.artist, SortKey.album];
    expect(moveColumn(order, SortKey.track, SortKey.artist), [SortKey.title, SortKey.artist, SortKey.track, SortKey.album]);
    expect(moveColumn(order, SortKey.album, SortKey.title), [SortKey.track, SortKey.album, SortKey.title, SortKey.artist]);
    expect(moveColumn(order, SortKey.title, SortKey.title), order);
  });

  testWidgets('dragging a header onto another reorders the columns', (tester) async {
    List<SortKey>? got;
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
            onReorder: (o) => got = o,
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
    expect(got, [SortKey.track, SortKey.rating, SortKey.title, SortKey.artist, SortKey.album, SortKey.genre, SortKey.time, SortKey.plays]);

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
            order: got,
            onReorder: (_) {},
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Artist'));
    await tester.pump();
    expect(sorted, SortKey.artist);
    // And the table shows the new order: Rating now sits left of Title.
    expect(tester.getCenter(find.text('Rating')).dx, lessThan(tester.getCenter(find.text('Title')).dx));
  });
}
