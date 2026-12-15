import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/ui/confetti.dart';

void main() {
  Widget app(Stream<int> tens, {bool reduceMotion = false}) => MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: Confetti(perfectTens: tens, child: child!),
        ),
        home: const Scaffold(body: Text('library')),
      );

  testWidgets('a 10/10 throws confetti that clears itself away', (tester) async {
    final tens = StreamController<int>.broadcast();
    await tester.pumpWidget(app(tens.stream));
    expect(tester.hasRunningAnimations, isFalse);

    Confetti.noteOrigin(const Offset(300, 300));
    tens.add(1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.hasRunningAnimations, isTrue);

    // Gone again after a few seconds, and the screen underneath still works.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.hasRunningAnimations, isFalse);
    expect(find.text('library'), findsOneWidget);
    await tens.close();
  });

  testWidgets('no confetti when the system asks for less motion', (tester) async {
    final tens = StreamController<int>.broadcast();
    await tester.pumpWidget(app(tens.stream, reduceMotion: true));
    tens.add(1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.hasRunningAnimations, isFalse);
    await tens.close();
  });
}
