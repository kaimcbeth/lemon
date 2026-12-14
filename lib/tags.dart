// One place to read and write tags for every format Lemon keeps (MP3, FLAC).

import 'dart:typed_data';

import 'flac.dart';
import 'id3.dart';

const kLibraryExtensions = {'mp3', 'flac'};

bool isFlac(String path) => path.toLowerCase().endsWith('.flac');
bool isMp3(String path) => path.toLowerCase().endsWith('.mp3');
bool isTaggable(String path) => isFlac(path) || isMp3(path);

Map<String, Object?>? readTrackInfo(String path) => isFlac(path) ? readFlacFile(path) : readTrackFile(path);

Uint8List? readArtwork(String path) => isFlac(path) ? readFlacPicture(path) : readPicture(path);

bool writeRatingAny(String path, double? rating) =>
    isFlac(path) ? FlacFile.writeRating(path, rating) : (isMp3(path) && Id3Tag.writeRating(path, rating));

bool writeFieldsAny(String path, Map<String, String> fields,
    {Uint8List? picture, String pictureMime = 'image/jpeg', bool removePicture = false}) {
  if (isFlac(path)) {
    return FlacFile.writeFields(path, fields, picture: picture, pictureMime: pictureMime, removePicture: removePicture);
  }
  if (isMp3(path)) {
    return Id3Tag.writeFields(path, fields, picture: picture, pictureMime: pictureMime, removePicture: removePicture);
  }
  return false;
}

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
