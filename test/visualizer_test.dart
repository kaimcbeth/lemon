import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/visualizer.dart';

void main() {
  test('a low tone lights up low bands, a high tone high bands', () {
    Int16List tone(double hz) => Int16List.fromList([
          for (var i = 0; i < 11025 * 2; i++) (math.sin(2 * math.pi * hz * i / 11025) * 20000).round(),
        ]);
    final low = analyzeSamples(tone(80));
    final high = analyzeSamples(tone(3000));
    expect(low.frames, greaterThan(50));
    const pos = Duration(seconds: 1);
    double lowHalf(Spectrum s) => [for (var b = 0; b < kBands ~/ 2; b++) s.band(pos, b)].reduce((a, b) => a + b);
    double highHalf(Spectrum s) => [for (var b = kBands ~/ 2; b < kBands; b++) s.band(pos, b)].reduce((a, b) => a + b);
    expect(lowHalf(low), greaterThan(highHalf(low)));
    expect(highHalf(high), greaterThan(lowHalf(high)));
    expect(low.level(pos), greaterThan(0.3));
  });
}
