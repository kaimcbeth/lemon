import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/musicbrainz.dart';

void main() {
  test('matches messy local titles to the right MusicBrainz tracks', () {
    Track local(int id, String title, {int? no, int ms = 0}) =>
        Track(id: id, path: '/$id.mp3', title: title, trackNo: no, durationMs: ms);
    final mine = [
      local(1, '03 - glasshouse', ms: 241000),
      local(2, 'Ocean Floor (Remastered)', ms: 200000),
      local(3, 'Half_Light', no: 2, ms: 188000),
      local(4, 'Something Else Entirely', ms: 60000),
    ];
    final mb = [
      MbTrack(disc: 1, number: 1, title: 'Ocean Floor', artist: 'A', lengthMs: 199500),
      MbTrack(disc: 1, number: 2, title: 'Half Light', artist: 'A', lengthMs: 188200),
      MbTrack(disc: 1, number: 3, title: 'Glasshouse', artist: 'A', lengthMs: 241300),
    ];
    final m = matchTracks(mine, mb);
    expect(m, [2, 0, 1, null]);
  });

  test('title normalising ignores track numbers and punctuation', () {
    expect(normTitle('07. Run the Tape!'), 'run the tape');
    expect(titleSimilarity('Run_the_Tape', 'Run the Tape'), 1.0);
  });
}
