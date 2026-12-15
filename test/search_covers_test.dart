import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/soulseek/search_covers.dart';

void main() {
  test('folder names are cleaned down to the album title', () {
    expect(cleanReleaseName('Confusion Is Sex (1983) [1987, US, SST CD 096] [CD FLAC]'), 'Confusion Is Sex');
    expect(cleanReleaseName('Progress Way (2023)'), 'Progress Way');
    expect(cleanReleaseName('2025 - under your skin'), 'under your skin');
    expect(cleanReleaseName('Saturdays = Youth - 2015'), 'Saturdays = Youth');
    expect(cleanReleaseName('Rarities 2 (2020)'), 'Rarities 2');
    expect(cleanReleaseName('Wolf Boy'), 'Wolf Boy');
  });

  test('artist and album are guessed from the folder path', () {
    expect(guessRelease(r'@@abcde\Music\Sonic Youth - Confusion Is Sex (1983) [CD FLAC]'),
        (artist: 'Sonic Youth', album: 'Confusion Is Sex'));
    expect(guessRelease(r'@@x\Music\Silent Planet\2025 - under your skin'),
        (artist: 'Silent Planet', album: 'under your skin'));
    expect(guessRelease(r'@@x\Music\Progress Way (2023)'), (artist: null, album: 'Progress Way'));
    expect(guessRelease(r'shares\M83\Saturdays = Youth - 2015\CD1'), (artist: 'M83', album: 'Saturdays = Youth'));
    expect(guessRelease(r'@@x\Music'), isNull);
    expect(guessRelease(r'@@x\Downloads\2024'), isNull);
  });

  Map<String, dynamic> album(String title, String artist) => {
        'title': title,
        'cover_medium': 'https://cdn.example/$title.jpg',
        'artist': {'name': artist},
      };

  test('a cover is only used when title and artist both match', () {
    final results = [
      album('Wolf Boy', 'Someone Else'),
      album('Wolf Boy (Deluxe)', 'Zach Gonser'),
      album('Other', 'Zach Gonser')
    ];
    // Artist from the search text when the folder doesn't say.
    expect(
        pickDeezerAlbum((artist: null, album: 'Wolf Boy'), r'Music\Wolf Boy zach gonser wolf boy', results)?['artist'],
        {'name': 'Zach Gonser'});
    // No artist anywhere: no guessing.
    expect(pickDeezerAlbum((artist: null, album: 'Wolf Boy'), r'Music\Wolf Boy wolf boy', results), isNull);
    // Artist named in the folder must match.
    expect(pickDeezerAlbum((artist: 'Sonic Youth', album: 'Wolf Boy'), 'Sonic Youth - Wolf Boy', results), isNull);
    expect(
        pickDeezerAlbum((artist: 'Someone Else', album: 'Wolf Boy'), '', results)?['artist'], {'name': 'Someone Else'});
  });
}
