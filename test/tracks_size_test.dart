import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/widgets.dart';

void main() {
  testWidgets('the Tracks view Size slider makes rows and covers bigger', (tester) async {
    final tracks = [for (var i = 1; i <= 3; i++) Track(id: i, path: '/$i.mp3', title: 'Song $i', artist: 'A', album: 'B')];
    Widget table(double? rowHeight) => MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1400,
              height: 600,
              child: TrackTable(
                tracks: tracks,
                current: null,
                playing: false,
                selected: const {},
                sortKey: null,
                ascending: true,
                onSort: (_) {},
                onRowDown: (_, __) {},
                scroll: ScrollController(),
                onRate: (_, __) {},
                columns: TrackColumns.tracks,
                rowHeight: rowHeight,
              ),
            ),
          ),
        );
    await tester.binding.setSurfaceSize(const Size(1400, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(table(null));
    expect(tester.widget<ListView>(find.byType(ListView)).itemExtent, kBigRowHeight);
    expect(tester.widget<ArtworkThumb>(find.byType(ArtworkThumb).first).size, kBigRowHeight - 8);

    await tester.pumpWidget(table(100));
    expect(tester.widget<ListView>(find.byType(ListView)).itemExtent, 100);
    expect(tester.widget<ArtworkThumb>(find.byType(ArtworkThumb).first).size, 92);
  });
}
