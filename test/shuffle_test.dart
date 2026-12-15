import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/player.dart';

void main() {
  final songs = List.generate(20, (i) => i);

  test('shuffled play starts with the chosen song and plays every song once', () {
    final order = shuffledFrom(songs, 7, Random(1));
    expect(order.first, 7);
    expect(order.toSet(), songs.toSet());
    expect(order.length, songs.length);
    expect(order, isNot(songs));
  });

  test('turning shuffle on mid-list keeps what already played and the current song', () {
    final order = shuffleAfter(songs, 4, Random(2));
    expect(order.sublist(0, 5), [0, 1, 2, 3, 4]);
    expect(order.toSet(), songs.toSet());
    expect(order.sublist(5), isNot(songs.sublist(5)));
  });

  test('turning shuffle on at the last song changes nothing', () {
    expect(shuffleAfter(songs, 19, Random(3)), songs);
  });
}
