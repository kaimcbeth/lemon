// One place to read and write tags for every format Lemon keeps (MP3, FLAC).

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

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
        {Uint8List? picture, String pictureMime = 'image/jpeg', bool removePicture = false}) async =>
    (await writeFieldsKeepingOld(jobs, picture: picture, pictureMime: pictureMime, removePicture: removePicture)).failed;

/// [writeFieldsInBackground], also returning what the written files had before, for [restoreFieldsInBackground].
Future<({int failed, List<OldFields> old})> writeFieldsKeepingOld(List<(String, Map<String, String>)> jobs,
    {Uint8List? picture, String pictureMime = 'image/jpeg', bool removePicture = false}) {
  return Isolate.run(() {
    var failed = 0;
    final old = <OldFields>[];
    final pictures = <String, Uint8List>{};
    for (final (path, fields) in jobs) {
      try {
        final before = OldFields._read(path, fields.keys.toList(), picture != null || removePicture, pictures);
        if (writeFieldsAny(path, fields, picture: picture, pictureMime: pictureMime, removePicture: removePicture)) {
          if (before != null) old.add(before);
        } else {
          failed++;
        }
      } catch (_) {
        failed++;
      }
    }
    return (failed: failed, old: old);
  });
}

/// Puts back what each file (by its path now) had before. Returns how many files could not be written.
Future<int> restoreFieldsInBackground(List<(String, OldFields)> jobs) =>
    Isolate.run(() => jobs.where((j) => !j.$2._write(j.$1)).length);

/// What some fields (and the pictures) of one file were before they were changed, exactly as the file had them:
/// a missing field stays missing, and every picture keeps its kind and description.
class OldFields {
  OldFields._(this.path, this._keys, this._picture, this._version, this._frames, this._comments, this._pictures);

  final String path;
  final List<String> _keys;
  final bool _picture;
  final int _version; // MP3: the ID3 version the frames are written for
  final List<Id3Frame> _frames; // MP3
  final List<(String, String)> _comments; // FLAC
  final List<Uint8List> _pictures; // FLAC

  /// The pictures it holds, to add up their size (songs on one album share the same one).
  Iterable<Uint8List> get pictures => _picture ? [..._pictures, for (final f in _frames) if (f.id == 'APIC') f.data] : const [];

  /// [seen] holds the pictures read so far, so an album's songs keep one copy of their cover between them.
  static OldFields? _read(String path, List<String> keys, bool picture, Map<String, Uint8List> seen) {
    Uint8List share(Uint8List d) => seen[sha1.convert(d).toString()] ??= d;
    final raf = File(path).openSync();
    try {
      if (isFlac(path)) {
        final f = FlacFile.read(raf);
        if (f == null) return null;
        return OldFields._(path, keys, picture, 0, const [], f.comments.where((c) => FlacFile.holds(c.$1, keys)).toList(), [
          if (picture)
            for (final b in f.blocks)
              if (b.type == 6) share(b.data),
        ]);
      }
      final total = Id3Tag.headerSize(raf.readSync(10));
      raf.setPositionSync(0);
      var tag = total == 0 ? Id3Tag(3, const [], 0) : Id3Tag.parse(raf.readSync(total));
      if (tag == null) return null;
      // Writing turns the oldest kind of tag into the next one up, so keep the frames as they'll be written.
      if (tag.version == 2) tag = Id3Tag(3, Id3Tag.convertV22(tag.frames), total);
      return OldFields._(path, keys, picture, tag.version, [
        for (final f in tag.frames)
          if (Id3Tag.holds(tag, f, keys, picture: picture)) f.id == 'APIC' ? Id3Frame(f.id, f.flags, share(f.data)) : f,
      ], const [], const []);
    } finally {
      raf.closeSync();
    }
  }

  bool _write(String path) {
    if (!File(path).existsSync()) return false;
    if (isFlac(path)) {
      return FlacFile.rewrite(path, (f) {
        f.setComments([...f.comments.where((c) => !FlacFile.holds(c.$1, _keys)), ..._comments]);
        if (!_picture) return;
        f.blocks.removeWhere((b) => b.type == 6);
        f.blocks.addAll(_pictures.map((d) => FlacBlock(6, d)));
      });
    }
    var sameVersion = true;
    final ok = Id3Tag.rewrite(path, (tag, frames) {
      // Another app has since changed the kind of tag: these frames wouldn't fit it, so leave the file alone.
      if (tag.version != _version) {
        sameVersion = false;
        return;
      }
      frames.removeWhere((f) => Id3Tag.holds(tag, f, _keys, picture: _picture));
      frames.addAll(_frames);
    });
    return ok && sameVersion;
  }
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
