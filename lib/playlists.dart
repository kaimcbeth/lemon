// Playlists: normal ones (a list of songs) and smart ones (rules).

import 'dart:convert';

import 'library.dart';

/// What a smart-playlist rule can look at.
enum RuleField {
  rating('Rating', RuleKind.number),
  plays('Play count', RuleKind.number),
  added('Date added', RuleKind.date),
  played('Last played', RuleKind.date),
  title('Title', RuleKind.text),
  artist('Artist', RuleKind.text),
  album('Album', RuleKind.text),
  genre('Genre', RuleKind.text),
  year('Year', RuleKind.number),
  bitrate('Bitrate', RuleKind.number);

  const RuleField(this.label, this.kind);
  final String label;
  final RuleKind kind;
}

enum RuleKind { number, text, date }

const Map<RuleKind, List<(String, String)>> kRuleOps = {
  RuleKind.number: [('>=', 'is at least'), ('<=', 'is at most'), ('=', 'is'), ('empty', 'is not set')],
  RuleKind.text: [('contains', 'contains'), ('is', 'is'), ('!contains', 'does not contain')],
  RuleKind.date: [('within', 'is in the last (days)'), ('!within', 'is not in the last (days)'), ('never', 'never')],
};

class Rule {
  Rule(this.field, this.op, this.value);
  RuleField field;
  String op;
  String value;

  Map<String, String> toJson() => {'field': field.name, 'op': op, 'value': value};
  static Rule fromJson(Map<String, dynamic> j) => Rule(
        RuleField.values.firstWhere((f) => f.name == j['field'], orElse: () => RuleField.rating),
        j['op'] as String? ?? '>=',
        j['value'] as String? ?? '',
      );

  bool matches(Track t, int nowMs) {
    final v = value.trim();
    switch (field.kind) {
      case RuleKind.number:
        final num? x = switch (field) {
          RuleField.rating => t.rating,
          RuleField.plays => t.playCount,
          RuleField.year => int.tryParse(t.year),
          RuleField.bitrate => t.bitrate == 0 ? null : t.bitrate,
          _ => null,
        };
        if (op == 'empty') return x == null || (field == RuleField.plays && x == 0);
        final n = double.tryParse(v.replaceAll(',', '.'));
        if (x == null || n == null) return false;
        return switch (op) { '>=' => x >= n, '<=' => x <= n, _ => (x - n).abs() < 0.001 };
      case RuleKind.text:
        final s = switch (field) {
          RuleField.title => t.title,
          RuleField.artist => '${t.artist} ${t.albumArtist}',
          RuleField.album => t.album,
          _ => t.genre,
        }
            .toLowerCase();
        final needle = v.toLowerCase();
        return switch (op) {
          'is' => field == RuleField.artist
              ? (t.artist.toLowerCase() == needle || t.albumArtist.toLowerCase() == needle)
              : s == needle,
          '!contains' => !s.contains(needle),
          _ => s.contains(needle),
        };
      case RuleKind.date:
        final when = field == RuleField.added ? t.dateAdded : t.lastPlayed;
        if (op == 'never') return when == null || when == 0;
        final days = double.tryParse(v) ?? 0;
        final within = when != null && when > 0 && nowMs - when <= days * 86400000;
        return op == 'within' ? within : !within;
    }
  }
}

class SmartRules {
  SmartRules({this.matchAll = true, List<Rule>? rules, this.limit}) : rules = rules ?? [];
  bool matchAll;
  final List<Rule> rules;
  int? limit;

  String encode() => jsonEncode({'all': matchAll, 'rules': rules.map((r) => r.toJson()).toList(), 'limit': limit});

  static SmartRules decode(String? s) {
    if (s == null || s.isEmpty) return SmartRules();
    try {
      final j = jsonDecode(s) as Map<String, dynamic>;
      return SmartRules(
        matchAll: j['all'] as bool? ?? true,
        rules: [for (final r in (j['rules'] as List? ?? [])) Rule.fromJson(r as Map<String, dynamic>)],
        limit: j['limit'] as int?,
      );
    } catch (_) {
      return SmartRules();
    }
  }

  List<Track> apply(List<Track> all) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (rules.isEmpty) return const [];
    var out = all
        .where((t) => matchAll ? rules.every((r) => r.matches(t, now)) : rules.any((r) => r.matches(t, now)))
        .toList();
    if (limit != null && limit! > 0 && out.length > limit!) out = out.sublist(0, limit!);
    return out;
  }
}

class Playlist {
  Playlist(
    this.id,
    this.name, {
    this.smart,
    List<int>? trackIds,
    this.parentId,
    this.position = 0,
    this.description = '',
    this.dates = '',
    this.photo,
    Map<int, String>? notes,
  })  : trackIds = trackIds ?? [],
        notes = notes ?? {};
  final int id;
  String name;
  SmartRules? smart;
  final List<int> trackIds;
  bool get isSmart => smart != null;

  /// The playlist this one sits inside (a sub-playlist, like a chapter), or null at the top level.
  int? parentId;

  /// Where it sits among its parent's sub-playlists.
  int position;

  /// A line or two about it, shown under its name on its page.
  String description;

  /// When it was, in your own words: "Feb 2017 – Nov 2017", "Summer 2019".
  String dates;

  /// A picture for it (a file Lemon keeps a copy of), or null to use its album covers.
  String? photo;

  /// Why a song is here, by song id: shown under the song and while it plays.
  final Map<int, String> notes;
}

/// [pl] and every playlist inside it, at any depth, parents before their sub-playlists.
List<Playlist> playlistTree(Playlist pl, List<Playlist> all) => [
      pl,
      for (final c in childPlaylists(pl.id, all)) ...playlistTree(c, all),
    ];

/// The sub-playlists directly inside [parentId] (null: the top level), in order.
List<Playlist> childPlaylists(int? parentId, List<Playlist> all) {
  final out = all.where((p) => p.parentId == parentId).toList();
  if (parentId == null) {
    out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  } else {
    out.sort((a, b) => a.position != b.position ? a.position.compareTo(b.position) : a.id.compareTo(b.id));
  }
  return out;
}

/// The playlists [pl] sits inside, outermost first.
List<Playlist> playlistAncestors(Playlist pl, List<Playlist> all) {
  final out = <Playlist>[];
  var at = pl;
  final seen = {pl.id};
  while (at.parentId != null) {
    final up = all.where((p) => p.id == at.parentId).firstOrNull;
    if (up == null || !seen.add(up.id)) break;
    out.insert(0, up);
    at = up;
  }
  return out;
}

/// Whether [pl] could move inside [target] (not into itself or one of its own sub-playlists).
bool canNest(Playlist pl, Playlist target, List<Playlist> all) =>
    !playlistTree(pl, all).any((p) => p.id == target.id);

/// Every playlist in sidebar order (top level by name, each followed by its sub-playlists), with how deep it sits.
List<(Playlist, int)> playlistOutline(List<Playlist> all) {
  final out = <(Playlist, int)>[];
  void walk(int? parent, int depth, Set<int> seen) {
    for (final pl in childPlaylists(parent, all)) {
      if (!seen.add(pl.id)) continue;
      out.add((pl, depth));
      walk(pl.id, depth + 1, seen);
    }
  }

  walk(null, 0, {});
  return out;
}
