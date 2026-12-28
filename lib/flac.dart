// Reading and writing FLAC tags (Vorbis comments + pictures) in pure Dart.
// Lemon stores its rating as the Vorbis comment RATING10=7.5.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'id3.dart' show kRatingField, formatRating, normalizeRating, cleanGenre;

class FlacBlock {
  FlacBlock(this.type, this.data);
  final int type; // 0 STREAMINFO, 1 PADDING, 4 VORBIS_COMMENT, 6 PICTURE
  Uint8List data;
}

class FlacFile {
  FlacFile(this.blocks, this.audioOffset);
  final List<FlacBlock> blocks;
  final int audioOffset;

  static int _be24(List<int> b, int o) => (b[o] << 16) | (b[o + 1] << 8) | b[o + 2];
  static int _be32(List<int> b, int o) => (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

  /// Reads just the metadata blocks from an open file.
  static FlacFile? read(RandomAccessFile raf) {
    raf.setPositionSync(0);
    final magic = raf.readSync(4);
    if (magic.length < 4 || latin1.decode(magic) != 'fLaC') return null;
    final blocks = <FlacBlock>[];
    var pos = 4;
    final len = raf.lengthSync();
    while (pos + 4 <= len) {
      raf.setPositionSync(pos);
      final h = raf.readSync(4);
      final last = (h[0] & 0x80) != 0;
      final type = h[0] & 0x7f;
      final size = _be24(h, 1);
      if (pos + 4 + size > len) return null;
      blocks.add(FlacBlock(type, raf.readSync(size)));
      pos += 4 + size;
      if (last) break;
    }
    return FlacFile(blocks, pos);
  }

  FlacBlock? _first(int type) {
    for (final b in blocks) {
      if (b.type == type) return b;
    }
    return null;
  }

  int get durationMs {
    final si = _first(0);
    if (si == null || si.data.length < 18) return 0;
    final d = si.data;
    final sampleRate = (d[10] << 12) | (d[11] << 4) | (d[12] >> 4);
    final totalSamples = ((d[13] & 0x0f) << 32) | _be32(d, 14);
    if (sampleRate == 0) return 0;
    return totalSamples * 1000 ~/ sampleRate;
  }

  /// Vorbis comments as (KEY, value) pairs, keys upper-cased.
  List<(String, String)> get comments {
    final b = _first(4);
    if (b == null) return [];
    final d = ByteData.sublistView(b.data);
    final out = <(String, String)>[];
    try {
      var o = 0;
      final vendorLen = d.getUint32(o, Endian.little);
      o += 4 + vendorLen;
      final n = d.getUint32(o, Endian.little);
      o += 4;
      for (var i = 0; i < n; i++) {
        final l = d.getUint32(o, Endian.little);
        o += 4;
        final s = utf8.decode(b.data.sublist(o, o + l), allowMalformed: true);
        o += l;
        final eq = s.indexOf('=');
        if (eq > 0) out.add((s.substring(0, eq).toUpperCase(), s.substring(eq + 1)));
      }
    } catch (_) {}
    return out;
  }

  String _vendor() {
    final b = _first(4);
    if (b == null || b.data.length < 4) return 'Lemon';
    final l = ByteData.sublistView(b.data).getUint32(0, Endian.little);
    if (4 + l > b.data.length) return 'Lemon';
    return utf8.decode(b.data.sublist(4, 4 + l), allowMalformed: true);
  }

  String tag(String key) {
    for (final (k, v) in comments) {
      if (k == key && v.trim().isNotEmpty) return v.trim();
    }
    return '';
  }

  double? get rating {
    final v = double.tryParse(tag(kRatingField).replaceAll(',', '.'));
    return v == null || v <= 0 ? null : normalizeRating(v);
  }

  void setComments(List<(String, String)> list) {
    final bb = BytesBuilder();
    void u32(int v) => bb.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
    final vendor = utf8.encode(_vendor());
    u32(vendor.length);
    bb.add(vendor);
    u32(list.length);
    for (final (k, v) in list) {
      final s = utf8.encode('$k=$v');
      u32(s.length);
      bb.add(s);
    }
    final data = bb.takeBytes();
    final existing = _first(4);
    if (existing != null) {
      existing.data = data;
    } else {
      // Vorbis comments go right after STREAMINFO.
      blocks.insert(blocks.isEmpty ? 0 : 1, FlacBlock(4, data));
    }
  }

  Uint8List? get picture {
    for (final b in blocks) {
      if (b.type != 6 || b.data.length < 32) continue;
      try {
        final d = b.data;
        var o = 4;
        final mimeLen = _be32(d, o);
        o += 4 + mimeLen;
        final descLen = _be32(d, o);
        o += 4 + descLen + 16;
        final len = _be32(d, o);
        o += 4;
        if (o + len <= d.length) return Uint8List.fromList(d.sublist(o, o + len));
      } catch (_) {}
    }
    return null;
  }

  static Uint8List pictureBlock(Uint8List image, String mime) {
    final bb = BytesBuilder();
    void u32(int v) => bb.add([(v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255]);
    u32(3); // front cover
    final m = latin1.encode(mime);
    u32(m.length);
    bb.add(m);
    u32(0); // description
    u32(0); // width
    u32(0); // height
    u32(0); // depth
    u32(0); // colours
    u32(image.length);
    bb.add(image);
    return bb.takeBytes();
  }

  Uint8List _renderMetadata(int padding) {
    final list = blocks.where((b) => b.type != 1).toList();
    final bb = BytesBuilder()..add(latin1.encode('fLaC'));
    for (var i = 0; i < list.length; i++) {
      final last = i == list.length - 1 && padding <= 0;
      final b = list[i];
      bb.add([(last ? 0x80 : 0) | b.type, (b.data.length >> 16) & 255, (b.data.length >> 8) & 255, b.data.length & 255]);
      bb.add(b.data);
    }
    if (padding > 0) {
      final p = padding - 4;
      bb.add([0x80 | 1, (p >> 16) & 255, (p >> 8) & 255, p & 255]);
      bb.add(Uint8List(p));
    }
    return bb.takeBytes();
  }

  /// Rewrites [path]'s metadata after [edit]; in place when it fits.
  static bool rewrite(String path, void Function(FlacFile f) edit) {
    RandomAccessFile? raf;
    final tmp = File('$path.lemon-tmp');
    try {
      raf = File(path).openSync(mode: FileMode.append);
      final f = read(raf);
      if (f == null) return false;
      edit(f);
      final bare = f._renderMetadata(0).length;
      final room = f.audioOffset - bare;
      if (room == 0 || room >= 4) {
        raf.setPositionSync(0);
        raf.writeFromSync(f._renderMetadata(room));
        raf.flushSync();
        return true;
      }
      final w = tmp.openSync(mode: FileMode.write);
      try {
        w.writeFromSync(f._renderMetadata(4096));
        raf.setPositionSync(f.audioOffset);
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

  static const fieldKeys = {
    'title': 'TITLE',
    'artist': 'ARTIST',
    'album': 'ALBUM',
    'album_artist': 'ALBUMARTIST',
    'genre': 'GENRE',
    'year': 'DATE',
    'track_no': 'TRACKNUMBER',
    'disc_no': 'DISCNUMBER',
    'mb_album_id': 'MUSICBRAINZ_ALBUMID',
  };

  /// Whether the comment [name] holds one of the fields [keys] (from [fieldKeys]).
  static bool holds(String name, Iterable<String> keys) =>
      keys.any((k) => fieldKeys[k] == name || (k == 'year' && name == 'YEAR'));

  static bool writeRating(String path, double? rating) => rewrite(path, (f) {
        final c = f.comments.where((e) => e.$1 != kRatingField).toList();
        if (rating != null) c.add((kRatingField, formatRating(normalizeRating(rating))));
        f.setComments(c);
      });

  static bool writeFields(String path, Map<String, String> fields,
      {Uint8List? picture, String pictureMime = 'image/jpeg', bool removePicture = false}) {
    return rewrite(path, (f) {
      var c = f.comments;
      fields.forEach((key, value) {
        final k = fieldKeys[key];
        if (k == null) return;
        c = c.where((e) => !holds(e.$1, [key])).toList();
        if (value.trim().isNotEmpty) c.add((k, value.trim()));
      });
      f.setComments(c);
      if (picture != null || removePicture) f.blocks.removeWhere((b) => b.type == 6);
      if (picture != null) f.blocks.add(FlacBlock(6, pictureBlock(picture, pictureMime)));
    });
  }
}

int? _leadingInt(String s) => int.tryParse(RegExp(r'^\s*(\d+)').firstMatch(s)?.group(1) ?? '');

Map<String, Object?>? readFlacFile(String path) {
  RandomAccessFile? raf;
  try {
    raf = File(path).openSync();
    final f = FlacFile.read(raf);
    if (f == null) return null;
    final len = raf.lengthSync();
    final ms = f.durationMs;
    final year = f.tag('DATE').isNotEmpty ? f.tag('DATE') : f.tag('YEAR');
    final fileTitle = path.split(Platform.pathSeparator).last.replaceAll(RegExp(r'\.flac$', caseSensitive: false), '');
    return {
      'path': path,
      'title': f.tag('TITLE').isNotEmpty ? f.tag('TITLE') : fileTitle,
      'artist': f.tag('ARTIST'),
      'album': f.tag('ALBUM'),
      'album_artist': f.tag('ALBUMARTIST').isNotEmpty ? f.tag('ALBUMARTIST') : f.tag('ALBUM ARTIST'),
      'genre': cleanGenre(f.tag('GENRE')),
      'track_no': _leadingInt(f.tag('TRACKNUMBER')),
      'disc_no': _leadingInt(f.tag('DISCNUMBER')),
      'year': year.length >= 4 ? year.substring(0, 4) : year,
      'duration_ms': ms,
      'bitrate': ms > 0 ? ((len - f.audioOffset) * 8 / ms).round() : 0,
      'rating': f.rating,
      'mb_album_id': f.tag('MUSICBRAINZ_ALBUMID'),
    };
  } catch (_) {
    return null;
  } finally {
    raf?.closeSync();
  }
}

Uint8List? readFlacPicture(String path) {
  RandomAccessFile? raf;
  try {
    raf = File(path).openSync();
    return FlacFile.read(raf)?.picture;
  } catch (_) {
    return null;
  } finally {
    raf?.closeSync();
  }
}
