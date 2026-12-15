import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/ui/widgets.dart';

void main() {
  testWidgets('double-clicking a rating clears it, and the row knows the press was on the rating', (tester) async {
    final commits = <double?>[];
    final rowPresses = <bool>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Listener(
          onPointerDown: (e) => rowPresses.add(DragRating.pressedOnRating(e)),
          child: Row(children: [
            const SizedBox(width: 200, height: 24, child: Text('Song title')),
            SizedBox(width: 60, height: 24, child: DragRating(rating: 7.5, onCommit: commits.add)),
          ]),
        ),
      ),
    ));

    await tester.tap(find.text('7.5'));
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(find.text('7.5'));
    await tester.pumpAndSettle();
    expect(commits, [null]);
    expect(rowPresses, [true, true]);

    // Presses elsewhere on the row are ordinary (so double-click there still plays).
    await tester.tap(find.text('Song title'));
    expect(rowPresses.last, isFalse);
  });

  testWidgets('double-clicking an unrated song does nothing', (tester) async {
    final commits = <double?>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SizedBox(width: 60, height: 24, child: DragRating(rating: null, onCommit: commits.add))),
    ));
    await tester.tap(find.byType(DragRating));
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(find.byType(DragRating));
    await tester.pumpAndSettle();
    expect(commits, isEmpty);
  });
}
