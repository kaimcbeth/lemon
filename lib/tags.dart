// One place to read and write tags for every format Lemon keeps (MP3, FLAC).

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'flac.dart';
import 'id3.dart';

const kLibraryExtensions = {'mp3', 'flac'};

bool isFlac(String path) => path.toLowerCase().endsWith('.flac');
bool isMp3(String path) => path.toLowerCase().endsWith('.mp3');
bool isTaggable(String path) => isFlac(path) || isMp3(path);

Map<String, Object?>? readTrackInfo(String path) => isFlac(path) ? readFlacFile(path) : readTrackFile(path);

Uint8List? readArtwork(String path) => isFlac(path) ? readFlacPicture(path) : readPicture(path);

// Never write to a file that isn't there: the MP3 writer opens files in a mode
// that would otherwise create an empty one holding only a tag.
bool writeRatingAny(String path, double? rating) =>
    File(path).existsSync() &&
    (isFlac(path) ? FlacFile.writeRating(path, rating) : (isMp3(path) && Id3Tag.writeRating(path, rating)));

bool writeFieldsAny(String path, Map<String, String> fields,
    {Uint8List? picture, String pictureMime = 'image/jpeg', bool removePicture = false}) {
  if (!File(path).existsSync()) return false;
  if (isFlac(path)) {
    return FlacFile.writeFields(path, fields, picture: picture, pictureMime: pictureMime, removePicture: removePicture);
  }
  if (isMp3(path)) {
    return Id3Tag.writeFields(path, fields, picture: picture, pictureMime: pictureMime, removePicture: removePicture);
  }
  return false;
}

// Background helpers. Isolate.run copies everything its closure can reach.
// A closure written inside a widget's or service's method can reach `this`
// (the whole dialog, its network client and the widget tree), which can't be
// copied, so the work fails before it starts. These live at the top level so
// their closures only reach their own arguments. Call these from classes
// instead of writing Isolate.run(() { ... }) inline.

/// Writes [jobs] (path, fields) off the main thread. Returns how many files
/// could not be written; one bad file doesn't stop the rest.
Future<int> writeFieldsInBackground(List<(String, Map<String, String>)> jobs,
    {Uint8List? picture, String pictureMime = 'image/jpeg', bool removePicture = false}) {
  return Isolate.run(() {
    var failed = 0;
    for (final (path, fields) in jobs) {
      try {
        if (!writeFieldsAny(path, fields, picture: picture, pictureMime: pictureMime, removePicture: removePicture)) {
          failed++;
        }
      } catch (_) {
        failed++;
      }
    }
    return failed;
  });
}

Future<bool> hasRatingInBackground(String path) => Isolate.run(() => readTrackInfo(path)?['rating'] != null);

Future<bool> clearRatingInBackground(String path) => Isolate.run(() => writeRatingAny(path, null));

/// What "Add to Library" does with downloads.
enum Quality {
  original('Original quality (no compression)', 0),
  k320('MP3 320 kbps', 320),
  k256('MP3 256 kbps', 256),
  k192('MP3 192 kbps', 192),
  k128('MP3 128 kbps (default)', 128),
  k96('MP3 96 kbps (smallest files)', 96);

  const Quality(this.label, this.kbps);
  final String label;
  final int kbps;

  static Quality parse(String? s) => Quality.values.firstWhere((q) => q.name == s, orElse: () => Quality.k128);
}

const _losslessIn = {'wav', 'aiff', 'aif', 'ape', 'wv', 'alac'};

/// The extension a downloaded file will end up with.
String targetExtension(String sourceExt, Quality q) {
  final e = sourceExt.toLowerCase();
  if (q != Quality.original) return 'mp3';
  if (e == 'mp3' || e == 'flac') return e;
  if (_losslessIn.contains(e)) return 'flac';
  return 'mp3';
}
