// The folders Lemon shares on Soulseek: an index of files that can be
// listed, searched and uploaded.

import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../tags.dart';
import 'protocol.dart';

const kShareExtensions = {'mp3', 'flac', 'm4a', 'ogg', 'opus', 'wav', 'aiff', 'aif', 'wma', 'ape', 'wv', 'alac'};

class SharedFile {
  SharedFile(this.virtualPath, this.localPath, this.size, this.bitrate, this.duration);
  final String virtualPath; // e.g. "Lemon\\Album\\01 Song.mp3"
  final String localPath;
  final int size;
  final int? bitrate, duration;
  late final String lower = virtualPath.toLowerCase();

  SlskFile toSlsk() => SlskFile(virtualPath, size, bitrate: bitrate, duration: duration);
}

/// Walks the shared folders (on a background isolate).
List<List<Object?>> _indexShares(List<String> folders) {
  final out = <List<Object?>>[];
  for (final root in folders) {
    final rootName = p.basename(root);
    void walk(Directory d) {
      List<FileSystemEntity> entries;
      try {
        entries = d.listSync(followLinks: false);
      } catch (_) {
        return;
      }
      for (final e in entries) {
        final name = p.basename(e.path);
        if (name.startsWith('.')) continue;
        if (e is Directory) {
          walk(e);
        } else if (e is File) {
          final ext = p.extension(name).replaceFirst('.', '').toLowerCase();
          if (!kShareExtensions.contains(ext)) continue;
          try {
            final size = e.lengthSync();
            int? br, dur;
            if (ext == 'mp3' || ext == 'flac') {
              final info = readTrackInfo(e.path);
              br = info?['bitrate'] as int?;
              final ms = info?['duration_ms'] as int?;
              dur = ms == null ? null : ms ~/ 1000;
            }
            final rel = p.relative(e.path, from: root).split(p.separator).join('\\');
            out.add(['$rootName\\$rel', e.path, size, br, dur]);
          } catch (_) {}
        }
      }
    }

    walk(Directory(root));
  }
  return out;
}

class ShareIndex {
  List<SharedFile> files = [];
  Map<String, SharedFile> _byPath = {};

  int get fileCount => files.length;
  int get folderCount => files.map((f) => f.virtualPath.substring(0, f.virtualPath.lastIndexOf('\\'))).toSet().length;

  Future<void> rebuild(List<String> folders) async {
    final rows = await Isolate.run(() => _indexShares(folders));
    files = [
      for (final r in rows) SharedFile(r[0] as String, r[1] as String, r[2] as int, r[3] as int?, r[4] as int?),
    ];
    _byPath = {for (final f in files) f.virtualPath: f};
  }

  SharedFile? lookup(String virtualPath) => _byPath[virtualPath];

  /// Soulseek-style matching: every word must appear; "-word" excludes.
  List<SharedFile> search(String term, {int limit = 50}) {
    final words = term.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final include = words.where((w) => !w.startsWith('-')).toList();
    final exclude = words.where((w) => w.startsWith('-') && w.length > 1).map((w) => w.substring(1)).toList();
    if (include.isEmpty || include.every((w) => w.length < 2)) return const [];
    final out = <SharedFile>[];
    for (final f in files) {
      if (include.every(f.lower.contains) && !exclude.any(f.lower.contains)) {
        out.add(f);
        if (out.length >= limit) break;
      }
    }
    return out;
  }

  /// Folder listing grouped by folder (for share browsing).
  Map<String, List<SharedFile>> byFolder({String? under}) {
    final m = <String, List<SharedFile>>{};
    for (final f in files) {
      if (under != null && !f.virtualPath.startsWith('$under\\')) continue;
      final dir = f.virtualPath.substring(0, f.virtualPath.lastIndexOf('\\'));
      (m[dir] ??= []).add(f);
    }
    return m;
  }
}
