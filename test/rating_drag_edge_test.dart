import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/ui/widgets.dart';

void main() {
  Future<List<double?>> dragFromTopTo(WidgetTester tester, {required double top, required double toY}) async {
    final commits = <double?>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: EdgeInsets.only(top: top),
            child: SizedBox(width: 60, height: 24, child: DragRating(rating: 7.5, onCommit: commits.add)),
          ),
        ),
      ),
    ));
    final start = tester.getCenter(find.byType(DragRating));
    final g = await tester.startGesture(start, kind: PointerDeviceKind.mouse);
    for (var y = start.dy - 2; y >= toY; y -= 2) {
      await g.moveTo(Offset(start.dx, y));
      await tester.pump();
    }
    await g.moveTo(Offset(start.dx, toY));
    await g.up();
    await tester.pumpAndSettle();
    return commits;
  }

  testWidgets('a rating near the top of the window can still be pulled up to 10', (tester) async {
    // Starts about 20px below the top: at 7px a step, 7.5 would stop near 9.
    expect(await dragFromTopTo(tester, top: 8, toY: 0), [10]);
  });

  testWidgets('with room to spare, a rating keeps its usual pace', (tester) async {
    // 21px up at 7px a step is three half-points.
    final commits = await dragFromTopTo(tester, top: 300, toY: 312 - 21);
    expect(commits, [9]);
  });

  test('the pace only ever tightens the pace, down to a floor', () {
    expect(DragRatingStep.fit(7, 1000, 10), 7);
    expect(DragRatingStep.fit(7, 30, 10), 3);
    expect(DragRatingStep.fit(7, 5, 10), 2);
    expect(DragRatingStep.fit(7, 100, 0), 7);
  });
}
