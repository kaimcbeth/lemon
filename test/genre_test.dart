import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/genre_dialog.dart';

void main() {
  Track t(int id, String genre) => Track(id: id, path: '/$id.mp3', title: 'T$id', genre: genre);

  test('library genres are listed A to Z once each, without blanks', () {
    final g = libraryGenres([t(1, 'Rock'), t(2, 'jazz'), t(3, ''), t(4, 'rock'), t(5, ' Ambient '), t(6, 'Rock')]);
    expect(g, ['Ambient', 'jazz', 'Rock']);
  });

  test('suggestions: everything when empty, starts-with first, exact match left out', () {
    const genres = ['Hard Rock', 'Jazz', 'Rock', 'Rock & Roll', 'Rocksteady'];
    expect(genreSuggestions(genres, ''), genres);
    expect(genreSuggestions(genres, 'rock'), ['Rock & Roll', 'Rocksteady', 'Hard Rock']);
    expect(genreSuggestions(genres, 'JA'), ['Jazz']);
    expect(genreSuggestions(genres, 'polka'), isEmpty);
  });

  testWidgets('the genre field suggests library genres and fills in the one clicked', (tester) async {
    final c = TextEditingController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: GenreField(controller: c, genres: const ['Jazz', 'Rock', 'Rocksteady'])),
    ));
    await tester.enterText(find.byType(TextField), 'roc');
    await tester.pumpAndSettle();
    expect(find.text('Rock'), findsOneWidget);
    expect(find.text('Rocksteady'), findsOneWidget);
    expect(find.text('Jazz'), findsNothing);
    await tester.tap(find.text('Rocksteady'));
    await tester.pumpAndSettle();
    expect(c.text, 'Rocksteady');
  });
}
