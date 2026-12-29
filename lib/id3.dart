// Reading and writing MP3 tags (ID3v1, ID3v2.2/2.3/2.4) in pure Dart.
//
// Lemon stores its rating inside each file, in a custom ID3v2 text field:
//   TXXX with description "RATING10" and a value such as "7.5".
// No other app reads that field, so nothing else will overwrite it.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const String kRatingField = 'RATING10';

/// The MusicBrainz release a song was matched to, as MusicBrainz Picard and
/// other taggers write it (TXXX "MusicBrainz Album Id"; FLAC MUSICBRAINZ_ALBUMID).
const String kMbAlbumIdField = 'MusicBrainz Album Id';

/// Rounds to the nearest half point between 0.5 and 10.
double normalizeRating(double r) => ((r * 2).round() / 2).clamp(0.5, 10.0);

/// 7.0 -> "7", 7.5 -> "7.5", 10 -> "10".
String formatRating(double? r) {
  if (r == null) return '';
  return r == r.truncateToDouble() ? r.toInt().toString() : r.toStringAsFixed(1);
}

class Id3Frame {
  Id3Frame(this.id, this.flags, this.data);
  final String id;
  final int flags;
  final Uint8List data;
}

class Id3Tag {
  Id3Tag(this.version, this.frames, this.totalSize);

  /// Major version: 2, 3 or 4.
  final int version;
  final List<Id3Frame> frames;

  /// Bytes the tag occupies at the start of the file (0 = no tag).
  final int totalSize;

  // ---- byte helpers ----
  static int synchsafe(List<int> b, int o) =>
      (b[o] & 0x7f) << 21 | (b[o + 1] & 0x7f) << 14 | (b[o + 2] & 0x7f) << 7 | (b[o + 3] & 0x7f);
  static int be32(List<int> b, int o) => (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
  static int be24(List<int> b, int o) => (b[o] << 16) | (b[o + 1] << 8) | b[o + 2];
  static List<int> toSynchsafe(int v) => [(v >> 21) & 0x7f, (v >> 14) & 0x7f, (v >> 7) & 0x7f, v & 0x7f];
  static List<int> toBe32(int v) => [(v >> 24) & 0xff, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff];

  static Uint8List removeUnsync(Uint8List d) {
    final out = BytesBuilder(copy: false);
    final buf = <int>[];
    for (var i = 0; i < d.length; i++) {
      buf.add(d[i]);
      if (d[i] == 0xff && i + 1 < d.length && d[i + 1] == 0x00) i++;
    }
    out.add(buf);
    return out.takeBytes();
  }

  /// Given the first 10 bytes of a file, the total size of its ID3v2 tag
  /// (header + body + footer), or 0 if there is none.
  static int headerSize(List<int> h) {
    if (h.length < 10 || h[0] != 0x49 || h[1] != 0x44 || h[2] != 0x33) return 0;
    if (h[3] < 2 || h[3] > 4) return 0;
    if ((h[6] | h[7] | h[8] | h[9]) & 0x80 != 0) return 0;
    final footer = (h[3] == 4 && (h[5] & 0x10) != 0) ? 10 : 0;
    return 10 + synchsafe(h, 6) + footer;
  }

  /// Parses a tag from bytes that start at the beginning of the file.
  static Id3Tag? parse(Uint8List b) {
    final total = headerSize(b);
    if (total == 0) return null;
    final version = b[3];
    final flags = b[5];
    final size = synchsafe(b, 6);
    if (b.length < 10 + size) return null;
    var body = Uint8List.fromList(b.sublist(10, 10 + size));
    if ((flags & 0x80) != 0 && version < 4) body = removeUnsync(body);
    var pos = 0;
    if ((flags & 0x40) != 0 && version >= 3 && body.length >= 4) {
      pos = version == 3 ? 4 + be32(body, 0) : synchsafe(body, 0);
    }
    final frames = <Id3Frame>[];
    final idLen = version == 2 ? 3 : 4;
    final hdr = version == 2 ? 6 : 10;
    final idPattern = RegExp(r'^[A-Z0-9]+$');
    while (pos >= 0 && pos + hdr <= body.length) {
      if (body[pos] == 0) break; // padding
      final id = String.fromCharCodes(body.sublist(pos, pos + idLen));
      if (!idPattern.hasMatch(id)) break;
      int fsize;
      var fflags = 0;
      if (version == 2) {
        fsize = be24(body, pos + 3);
      } else {
        fsize = version == 4 ? synchsafe(body, pos + 4) : be32(body, pos + 4);
        fflags = (body[pos + 8] << 8) | body[pos + 9];
      }
      pos += hdr;
      if (fsize < 0 || pos + fsize > body.length) break;
      frames.add(Id3Frame(id, fflags, Uint8List.fromList(body.sublist(pos, pos + fsize))));
      pos += fsize;
    }
    return Id3Tag(version, frames, total);
  }

  /// The usable content of a frame, undoing per-frame flags. Null if the
  /// frame is compressed or encrypted (Lemon leaves those untouched).
  Uint8List? content(Id3Frame f) {
    var d = f.data;
    if (version == 3) {
      if ((f.flags & 0x00c0) != 0) return null; // compressed / encrypted
      if ((f.flags & 0x0020) != 0) d = Uint8List.sublistView(d, 1); // group id
      return d;
    }
    if (version == 4) {
      if ((f.flags & 0x000c) != 0) return null; // compressed / encrypted
      var o = 0;
      if ((f.flags & 0x0040) != 0) o += 1; // group id
      if ((f.flags & 0x0001) != 0) o += 4; // data length indicator
      if (o > d.length) return null;
      d = Uint8List.sublistView(d, o);
      if ((f.flags & 0x0002) != 0) d = removeUnsync(d);
      return d;
    }
    return d;
  }

  // ---- text decoding ----
  static String _utf16(Uint8List d, bool? bigEndian) {
    var o = 0;
    var be = bigEndian ?? true;
    if (bigEndian == null && d.length >= 2) {
      if (d[0] == 0xff && d[1] == 0xfe) {
        be = false;
        o = 2;
      } else if (d[0] == 0xfe && d[1] == 0xff) {
        be = true;
        o = 2;
      }
    }
    final units = <int>[];
    for (var i = o; i + 1 < d.length; i += 2) {
      units.add(be ? (d[i] << 8) | d[i + 1] : (d[i + 1] << 8) | d[i]);
    }
    return String.fromCharCodes(units);
  }

  static String decodeString(int enc, Uint8List d) {
    String s;
    switch (enc) {
      case 1:
        s = _utf16(d, null);
      case 2:
        s = _utf16(d, true);
      case 3:
        s = utf8.decode(d, allowMalformed: true);
      default:
        s = latin1.decode(d);
    }
    return s.replaceAll('﻿', '').replaceAll('￾', '');
  }

  /// Index of the string terminator starting at [from], or -1.
  static int _terminator(int enc, Uint8List d, int from) {
    if (enc == 1 || enc == 2) {
      for (var i = from; i + 1 < d.length; i += 2) {
        if (d[i] == 0 && d[i + 1] == 0) return i;
      }
      return -1;
    }
    for (var i = from; i < d.length; i++) {
      if (d[i] == 0) return i;
    }
    return -1;
  }

  static String decodeTextFrame(Uint8List c) {
    if (c.isEmpty) return '';
    final s = decodeString(c[0], Uint8List.sublistView(c, 1));
    final parts = s.split('\u0000').where((p) => p.trim().isNotEmpty);
    return parts.isEmpty ? '' : parts.first.trim();
  }

  /// (description, value) of a TXXX frame.
  static (String, String)? decodeTxxx(Uint8List c) {
    if (c.isEmpty) return null;
    final enc = c[0];
    final t = _terminator(enc, c, 1);
    if (t < 0) return (decodeString(enc, Uint8List.sublistView(c, 1)), '');
    final width = (enc == 1 || enc == 2) ? 2 : 1;
    final desc = decodeString(enc, Uint8List.sublistView(c, 1, t));
    final value = decodeString(enc, Uint8List.sublistView(c, t + width));
    return (desc, value.split('\u0000').first);
  }

  // ---- reading fields ----
  String text(List<String> ids) {
    for (final id in ids) {
      for (final f in frames) {
        if (f.id != id) continue;
        final c = content(f);
        if (c == null) continue;
        final v = decodeTextFrame(c);
        if (v.isNotEmpty) return v;
      }
    }
    return '';
  }

  bool isRatingFrame(Id3Frame f) {
    if (f.id != 'TXXX' && f.id != 'TXX') return false;
    final c = content(f);
    if (c == null) return false;
    final t = decodeTxxx(c);
    return t != null && t.$1.trim().toUpperCase() == kRatingField;
  }

  double? get rating {
    for (final f in frames) {
      if (!isRatingFrame(f)) continue;
      final v = double.tryParse(decodeTxxx(content(f)!)!.$2.trim().replaceAll(',', '.'));
      if (v != null && v > 0) return normalizeRating(v);
    }
    return null;
  }

  /// Value of the first TXXX frame whose description is [desc] (any case).
  String txxx(String desc) {
    final want = desc.toUpperCase();
    for (final f in frames) {
      if (f.id != 'TXXX' && f.id != 'TXX') continue;
      final c = content(f);
      if (c == null) continue;
      final t = decodeTxxx(c);
      if (t != null && t.$1.trim().toUpperCase() == want) return t.$2.trim();
    }
    return '';
  }

  String get mbAlbumId => txxx(kMbAlbumIdField);

  String get title => text(['TIT2', 'TT2']);
  String get artist => text(['TPE1', 'TP1']);
  String get album => text(['TALB', 'TAL']);
  String get albumArtist => text(['TPE2', 'TP2']);
  String get genre => cleanGenre(text(['TCON', 'TCO']));
  String get year {
    final y = text(['TDRC', 'TYER', 'TYE', 'TDOR', 'TORY']);
    return y.length >= 4 ? y.substring(0, 4) : y;
  }

  int? get trackNo => _leadingInt(text(['TRCK', 'TRK']));
  int? get discNo => _leadingInt(text(['TPOS', 'TPA']));

  /// The embedded cover image bytes, if any.
  Uint8List? get picture {
    for (final f in frames) {
      if (f.id != 'APIC' && f.id != 'PIC') continue;
      final c = content(f);
      if (c == null || c.length < 4) continue;
      final enc = c[0];
      int o;
      if (f.id == 'PIC') {
        o = 1 + 3 + 1;
      } else {
        final m = _terminator(0, c, 1);
        if (m < 0) continue;
        o = m + 1 + 1;
      }
      final t = _terminator(enc, c, o);
      if (t < 0) continue;
      final start = t + ((enc == 1 || enc == 2) ? 2 : 1);
      if (start < c.length) return Uint8List.fromList(c.sublist(start));
    }
    return null;
  }

  // ---- writing ----

  /// Serialises frames into a complete tag (header + frames + padding).
  static Uint8List render(int version, List<Id3Frame> frames, int padding) {
    final bb = BytesBuilder(copy: false);
    for (final f in frames) {
      bb.add(ascii.encode(f.id));
      bb.add(version == 4 ? toSynchsafe(f.data.length) : toBe32(f.data.length));
      bb.add([(f.flags >> 8) & 0xff, f.flags & 0xff]);
      bb.add(f.data);
    }
    if (padding > 0) bb.add(Uint8List(padding));
    final body = bb.takeBytes();
    return Uint8List.fromList([0x49, 0x44, 0x33, version, 0, 0, ...toSynchsafe(body.length), ...body]);
  }

  static Uint8List txxxData(String desc, String value) =>
      Uint8List.fromList([0, ...latin1.encode(desc), 0, ...latin1.encode(value)]);

  /// Converts ID3v2.2 frames to their v2.3 equivalents (unknown ones dropped).
  static List<Id3Frame> convertV22(List<Id3Frame> frames) {
    const map = {
      'TT2': 'TIT2', 'TP1': 'TPE1', 'TP2': 'TPE2', 'TAL': 'TALB', 'TCO': 'TCON',
      'TRK': 'TRCK', 'TPA': 'TPOS', 'TYE': 'TYER', 'TLE': 'TLEN', 'TXX': 'TXXX',
      'COM': 'COMM', 'TCM': 'TCOM', 'TBP': 'TBPM', 'ULT': 'USLT',
    };
    final out = <Id3Frame>[];
    for (final f in frames) {
      if (f.id == 'PIC' && f.data.length > 5) {
        final fmt = latin1.decode(f.data.sublist(1, 4)).toLowerCase();
        final mime = fmt == 'jpg' ? 'image/jpeg' : 'image/$fmt';
        out.add(Id3Frame('APIC', 0,
            Uint8List.fromList([f.data[0], ...latin1.encode(mime), 0, ...f.data.sublist(4)])));
      } else if (map.containsKey(f.id)) {
        out.add(Id3Frame(map[f.id]!, 0, f.data));
      }
    }
    return out;
  }

  /// Writes (or with null, removes) the Lemon rating in [path].
  static bool writeRating(String path, double? rating) => rewrite(path, (tag, frames) {
        frames.removeWhere(tag.isRatingFrame);
        if (rating != null) {
          frames.add(Id3Frame('TXXX', 0, txxxData(kRatingField, formatRating(normalizeRating(rating)))));
        }
      });

  /// Text frame content: UTF-16 for v2.3, UTF-8 for v2.4.
  static Uint8List textData(int version, String value) {
    if (version == 4) return Uint8List.fromList([3, ...utf8.encode(value)]);
    final b = <int>[1, 0xff, 0xfe];
    for (final u in value.codeUnits) {
      b
        ..add(u & 0xff)
        ..add(u >> 8);
    }
    return Uint8List.fromList(b);
  }

  /// Tag field names Lemon can edit, mapped to frame ids (v2.3 / v2.4).
  static const editableFields = {
    'title': ['TIT2'],
    'artist': ['TPE1'],
    'album': ['TALB'],
    'album_artist': ['TPE2'],
    'genre': ['TCON'],
    'year': ['TYER', 'TDRC'],
    'track_no': ['TRCK'],
    'disc_no': ['TPOS'],
  };

  /// Whether [f] holds one of the fields [keys] (from [editableFields], or 'mb_album_id'), or with [picture], a picture.
  static bool holds(Id3Tag tag, Id3Frame f, Iterable<String> keys, {bool picture = false}) {
    if (picture && f.id == 'APIC') return true;
    if (keys.any((k) => editableFields[k]?.contains(f.id) ?? false)) return true;
    if (f.id != 'TXXX' || !keys.contains('mb_album_id')) return false;
    final c = tag.content(f);
    final t = c == null ? null : decodeTxxx(c);
    return t != null && t.$1.trim().toUpperCase() == kMbAlbumIdField.toUpperCase();
  }

  /// Sets text fields (keys from [editableFields]); an empty value removes
  /// the field. [picture] replaces the cover art; [removePicture] deletes it.
  static bool writeFields(String path, Map<String, String> fields,
      {Uint8List? picture, String pictureMime = 'image/jpeg', bool removePicture = false}) {
    return rewrite(path, (tag, frames) {
      final version = tag.version == 4 ? 4 : 3;
      frames.removeWhere((f) => holds(tag, f, fields.keys, picture: picture != null || removePicture));
      fields.forEach((key, value) {
        final ids = editableFields[key];
        if (ids == null || value.trim().isEmpty) return;
        final id = key == 'year' ? (version == 4 ? 'TDRC' : 'TYER') : ids.first;
        frames.add(Id3Frame(id, 0, textData(version, value.trim())));
      });
      final mb = fields['mb_album_id'];
      if (mb != null && mb.trim().isNotEmpty) frames.add(Id3Frame('TXXX', 0, txxxData(kMbAlbumIdField, mb.trim())));
      if (picture != null) {
        frames.add(Id3Frame('APIC', 0,
            Uint8List.fromList([0, ...latin1.encode(pictureMime), 0, 3, 0, ...picture])));
      }
    });
  }

  /// Rewrites the tag of [path] after [edit] changes its frame list.
  /// Rewrites only the tag area when it fits, otherwise the whole file
  /// (via a temporary file, so a failure never leaves a broken file).
  static bool rewrite(String path, void Function(Id3Tag tag, List<Id3Frame> frames) edit) {
    final file = File(path);
    RandomAccessFile? raf;
    final tmp = File('$path.lemon-tmp');
    try {
      raf = file.openSync(mode: FileMode.append); // read + write, no truncation
      final fileLen = raf.lengthSync();
      raf.setPositionSync(0);
      final head = raf.readSync(10);
      final total = headerSize(head);
      Id3Tag tag;
      if (total > 0) {
        if (total > fileLen) return false;
        raf.setPositionSync(0);
        final parsed = parse(raf.readSync(total));
        if (parsed == null) return false;
        tag = parsed;
      } else {
        tag = Id3Tag(3, const [], 0);
      }
      if (tag.version == 2) tag = Id3Tag(3, convertV22(tag.frames), tag.totalSize);
      final frames = List<Id3Frame>.of(tag.frames);
      edit(tag, frames);
      final version = tag.version;
      final bodyLen = render(version, frames, 0).length - 10;
      final spare = total - 10 - bodyLen;
      if (total > 0 && spare >= 0) {
        raf.setPositionSync(0);
        raf.writeFromSync(render(version, frames, spare));
        raf.flushSync();
        return true;
      }
      // Not enough room: write a new file with 2 KB of padding for next time.
      final w = tmp.openSync(mode: FileMode.write);
      try {
        w.writeFromSync(render(version, frames, 2048));
        raf.setPositionSync(total);
        while (true) {
          final data = raf.readSync(1 << 20);
          if (data.isEmpty) break;
          w.writeFromSync(data);
        }
        w.flushSync();
      } finally {
        w.closeSync();
      }
      raf.closeSync();
      raf = null;
      tmp.renameSync(path);
      return true;
    } catch (_) {
      try {
        if (tmp.existsSync()) tmp.deleteSync();
      } catch (_) {}
      return false;
    } finally {
      raf?.closeSync();
    }
  }
}

int? _leadingInt(String s) => int.tryParse(RegExp(r'^\s*(\d+)').firstMatch(s)?.group(1) ?? '');

String cleanGenre(String g) {
  final m = RegExp(r'^\((\d+)\)(.*)$').firstMatch(g.trim());
  if (m != null) {
    final rest = m.group(2)!.trim();
    if (rest.isNotEmpty) return rest;
    final i = int.parse(m.group(1)!);
    return i < kId3Genres.length ? kId3Genres[i] : '';
  }
  final n = int.tryParse(g.trim());
  if (n != null && n < kId3Genres.length) return kId3Genres[n];
  return g.trim();
}

const List<String> kId3Genres = [
  'Blues', 'Classic Rock', 'Country', 'Dance', 'Disco', 'Funk', 'Grunge', 'Hip-Hop', 'Jazz', 'Metal',
  'New Age', 'Oldies', 'Other', 'Pop', 'R&B', 'Rap', 'Reggae', 'Rock', 'Techno', 'Industrial',
  'Alternative', 'Ska', 'Death Metal', 'Pranks', 'Soundtrack', 'Euro-Techno', 'Ambient', 'Trip-Hop',
  'Vocal', 'Jazz+Funk', 'Fusion', 'Trance', 'Classical', 'Instrumental', 'Acid', 'House', 'Game',
  'Sound Clip', 'Gospel', 'Noise', 'Alternative Rock', 'Bass', 'Soul', 'Punk', 'Space', 'Meditative',
  'Instrumental Pop', 'Instrumental Rock', 'Ethnic', 'Gothic', 'Darkwave', 'Techno-Industrial',
  'Electronic', 'Pop-Folk', 'Eurodance', 'Dream', 'Southern Rock', 'Comedy', 'Cult', 'Gangsta',
  'Top 40', 'Christian Rap', 'Pop/Funk', 'Jungle', 'Native American', 'Cabaret', 'New Wave',
  'Psychedelic', 'Rave', 'Showtunes', 'Trailer', 'Lo-Fi', 'Tribal', 'Acid Punk', 'Acid Jazz', 'Polka',
  'Retro', 'Musical', 'Rock & Roll', 'Hard Rock',
];

/// Length and bitrate worked out from the MPEG audio frames.
class Mp3Info {
  const Mp3Info(this.durationMs, this.bitrateKbps);
  final int durationMs;
  final int bitrateKbps;

  static const _br1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320];
  static const _br2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160];
  static const _sr = {
    3: [44100, 48000, 32000],
    2: [22050, 24000, 16000],
    0: [11025, 12000, 8000],
  };

  /// (bitrate kbps, sample rate, samples per frame, frame length, mono)
  static (int, int, int, int, bool)? _header(Uint8List a, int i) {
    if (i + 4 > a.length || a[i] != 0xff || (a[i + 1] & 0xe0) != 0xe0) return null;
    final ver = (a[i + 1] >> 3) & 3;
    if (ver == 1) return null;
    if (((a[i + 1] >> 1) & 3) != 1) return null; // Layer III only
    final bi = a[i + 2] >> 4;
    final si = (a[i + 2] >> 2) & 3;
    if (bi == 0 || bi == 15 || si == 3) return null;
    final pad = (a[i + 2] >> 1) & 1;
    final mpeg1 = ver == 3;
    final br = (mpeg1 ? _br1 : _br2)[bi];
    final sr = _sr[ver]![si];
    final spf = mpeg1 ? 1152 : 576;
    final len = (spf ~/ 8) * br * 1000 ~/ sr + pad;
    return (br, sr, spf, len, (a[i + 3] >> 6) == 3);
  }

  /// [a] = bytes starting where the audio begins; [audioBytes] = total audio size.
  static Mp3Info parse(Uint8List a, int audioBytes) {
    for (var i = 0; i + 4 <= a.length; i++) {
      final h = _header(a, i);
      if (h == null) continue;
      final (br, sr, spf, len, mono) = h;
      if (len < 24) continue;
      if (i + len + 4 <= a.length && _header(a, i + len) == null) continue;
      final mpeg1 = spf == 1152;
      final x = i + 4 + (mpeg1 ? (mono ? 17 : 32) : (mono ? 9 : 17));
      if (x + 16 <= a.length) {
        final tagName = String.fromCharCodes(a.sublist(x, x + 4));
        if (tagName == 'Xing' || tagName == 'Info') {
          final flags = Id3Tag.be32(a, x + 4);
          if ((flags & 1) != 0) {
            final frames = Id3Tag.be32(a, x + 8);
            final ms = frames * spf * 1000 ~/ sr;
            var kbps = br;
            if ((flags & 2) != 0 && ms > 0 && tagName == 'Xing') {
              kbps = (Id3Tag.be32(a, x + 12) * 8 / ms).round();
            }
            return Mp3Info(ms, kbps);
          }
        }
      }
      final v = i + 36;
      if (v + 18 <= a.length && String.fromCharCodes(a.sublist(v, v + 4)) == 'VBRI') {
        final bytes = Id3Tag.be32(a, v + 10);
        final frames = Id3Tag.be32(a, v + 14);
        final ms = frames * spf * 1000 ~/ sr;
        return Mp3Info(ms, ms > 0 ? (bytes * 8 / ms).round() : br);
      }
      final bytes = audioBytes - i;
      return Mp3Info(bytes > 0 ? bytes * 8 ~/ br : 0, br);
    }
    return const Mp3Info(0, 0);
  }
}

/// Everything Lemon needs to know about one MP3, as a plain map (so it can be
/// produced on a background isolate). Null if the file can't be read.
Map<String, Object?>? readTrackFile(String path) {
  RandomAccessFile? raf;
  try {
    raf = File(path).openSync();
    final len = raf.lengthSync();
    final head = raf.readSync(10);
    final total = Id3Tag.headerSize(head);
    Id3Tag? tag;
    if (total > 0 && total <= len) {
      raf.setPositionSync(0);
      tag = Id3Tag.parse(raf.readSync(total));
    }
    final audioStart = tag == null ? 0 : total;
    // ID3v1 at the end of the file.
    String v1Title = '', v1Artist = '', v1Album = '', v1Year = '', v1Genre = '';
    var v1 = false;
    if (len >= 128) {
      raf.setPositionSync(len - 128);
      final t = raf.readSync(128);
      if (t[0] == 0x54 && t[1] == 0x41 && t[2] == 0x47) {
        v1 = true;
        String field(int a, int b) => latin1.decode(t.sublist(a, b)).split('\u0000').first.trim();
        v1Title = field(3, 33);
        v1Artist = field(33, 63);
        v1Album = field(63, 93);
        v1Year = field(93, 97);
        v1Genre = t[127] < kId3Genres.length ? kId3Genres[t[127]] : '';
      }
    }
    raf.setPositionSync(audioStart);
    final audio = raf.readSync(64 * 1024);
    final info = Mp3Info.parse(audio, len - audioStart - (v1 ? 128 : 0));
    String pick(String a, String b) => a.isNotEmpty ? a : b;
    final fileTitle = path.split(Platform.pathSeparator).last.replaceAll(RegExp(r'\.mp3$', caseSensitive: false), '');
    return {
      'path': path,
      'title': pick(pick(tag?.title ?? '', v1Title), fileTitle),
      'artist': pick(tag?.artist ?? '', v1Artist),
      'album': pick(tag?.album ?? '', v1Album),
      'album_artist': tag?.albumArtist ?? '',
      'genre': pick(tag?.genre ?? '', v1Genre),
      'track_no': tag?.trackNo,
      'disc_no': tag?.discNo,
      'year': pick(tag?.year ?? '', v1Year),
      'duration_ms': info.durationMs,
      'bitrate': info.bitrateKbps,
      'rating': tag?.rating,
      'mb_album_id': tag?.mbAlbumId ?? '',
    };
  } catch (_) {
    return null;
  } finally {
    raf?.closeSync();
  }
}

/// Embedded cover art for [path], or null.
Uint8List? readPicture(String path) {
  RandomAccessFile? raf;
  try {
    raf = File(path).openSync();
    final total = Id3Tag.headerSize(raf.readSync(10));
    if (total == 0 || total > raf.lengthSync()) return null;
    raf.setPositionSync(0);
    return Id3Tag.parse(raf.readSync(total))?.picture;
  } catch (_) {
    return null;
  } finally {
    raf?.closeSync();
  }
}
